#!/usr/bin/env python3
"""Check one fixed request with conservative abstract interpretation and product oracles."""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import resource
import shutil
import signal
import subprocess
import sys
import tempfile
import time

from btor import Machine, check

HERE = Path(__file__).resolve().parent
MODES = ('real','mant','mant_cexp','guarded','free_zero','windows_lower','windows_upper')
LAST = 2668


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def yosys(wd, stem, script, slang=False):
    (wd/(stem+'.ys')).write_text(script)
    with (wd/(stem+'.log')).open('w') as log:
        proc = subprocess.run(['yosys', *(['-m','slang'] if slang else []), stem+'.ys'],
                              cwd=wd, stdout=log, stderr=subprocess.STDOUT)
    log = (wd/(stem+'.log')).read_text()
    if proc.returncode:
        raise ValueError(log[-1400:])
    check('Warning:' not in log, 'Review synthesis warnings before proceeding\n'+log[-1200:])


def elaborate(zeta, bp, wd):
    import state_regs as st
    # Retain the pilot monitor and the complete uncut data path. Expose
    # observations only. No golden-word assumptions, snapshots or stopats.
    fields = {
        'age': (12, 'age'), 'accepted': (1, 'e2e.accepted'), 'z_re': (87, 'e2e.z_re'),
        'z_im': (87, 'e2e.z_im'), 'valid': (1, 'e2e.out_valid'),
        'req': (1, 'e2e.offline_certificate.result_for_request'),
        'ovf': (1, 'e2e.ovf'), 'unf':(1, 'e2e.unf'), 'certified':(1, 'certified'),
        'sigma': (32, 'e2e.sigma_input'), 't':(32,'e2e.t_input'), 'n':(14,'e2e.n_input'),
        'entry_count': (14,'e2e.entry_count'), 'bern_count': (6,'e2e.bern_count'),
    }
    for s in bp.SITES:
        name, port = s.name, bp.H + s.p[:-1]
        fields[name+'_used'] = (1, '('+bp.H+s.event+' == '+str(s.code)+')')
        fields[name+'_x'] = (s.wa, bp.H+s.a + ('[63:0]' if s.delay else ''))
        fields[name+'_y'] = (s.wb, bp.H+s.b + ('[63:0]' if s.delay else ''))
        fields[name+'_p'] = (s.wp, bp.H+s.p)
        if s.delay:
            fields[name+'_launch'] = (1, port+'in_valid')
        if name in bp.STEPS:
            fields[name+'_cnt'] = (5 if name=='horner' else 4,
                                  bp.H+(bp.E if name=='horner' else bp.C)+'cnt')
    top = bp.TOP
    check(bp.OUTPUT.read_text().startswith(top), 'wrong pilot header')
    ports = ',\n'.join(f'output wire [{w-1}:0] obs_{key}' for key,(w,_) in fields.items())
    outputs = '\n'.join(f'assign obs_{key} = {expr};' for key,(_,expr) in fields.items())
    top = top.replace('input logic rst_n);',f'input logic rst_n,\n{ports});')
    top += outputs + '\nendmodule\n'
    (wd/'observe.sv').write_text(st.boolean_implications(top))
    for path in st.SOURCES+st.ROMS:
        (wd/path).parent.mkdir(parents=True,exist_ok=True)
        if path == st.HARNESS:
            (wd/path).write_text(st.boolean_implications((zeta/path).read_text()))
        else:
            shutil.copyfile(zeta/path,wd/path)
    yosys(wd, 'build',
          'read_slang --top mul_pilot -DZETA_EM_M=2 ' + ' '.join(st.SOURCES) +
          ' observe.sv\n'
          'hierarchy -top mul_pilot\nproc\nflatten\nchformal -remove\n'
          'opt_clean\nmemory_collect\nopt_clean\ncheck -assert\nstat\n'
          'write_json model.json\nopt_clean -purge\nwrite_btor model.btor\n', slang=True)
    return fields


def cut(bp, wd, sites):
    net = json.loads((wd/'model.json').read_text())
    m = net['modules']['mul_pilot']
    for s in sites:
        key = s.name
        port = 'cut_'+key
        bits = m['ports']['obs_'+key+'_p']['bits']
        check(bits == m['netnames'][bp.H+s.p]['bits'], f'{key}: alias changed')
        check(len(bits) == len(set(bits)) == s.wp, f'{key}: wrong width')
        cell_type, wire = ('$dff', 'Q') if s.delay else ('$mul', 'Y')
        found = [cid for cid, c in m['cells'].items() if c['type']==cell_type and c['connections'][wire] == bits]
        check(len(found)==1, f'{key}: missing single driver')
        del m['cells'][found[0]]
        m['ports'][port] = dict(direction='input', bits=bits)
        m['netnames'][port] = dict(hide_name=0, attributes={}, bits=bits)
    (wd/'cut.json').write_text(json.dumps(net))
    yosys(wd,'cut','read_json cut.json\nhierarchy -top mul_pilot\nopt_clean -purge\n'
                    'check -assert\nstat\nwrite_btor cut.btor\n')


def load_roms(zeta):
    fn = zeta / 'rtl/common/fn/tables'
    tables = zeta / 'sim_build/zeta_formal'
    def read(base,name,n):
        data = [int(x,16) for x in (base/name).read_text().splitlines()]
        check(len(data)==n, name)
        return data[:n]
    return {
        'e2e.dut.u_npow.u_exp.consts': read(fn,'expln_w64_exp.mem',24),
        'e2e.dut.u_npow.u_cexp.econsts': read(fn,'expln_w64_exp.mem',24),
        'e2e.dut.u_npow.u_cexp.tbl': read(fn,'cexp_w64.mem',2049),
        'e2e.entries': read(tables,'entries_released.mem',9119),
        'e2e.inv_np2_table': read(tables,'inv_np2.mem',9081),
        'e2e.bern_table': read(tables,'bern.mem',50),
    }


def signed(v,w):
    return v - (1<<w) if v >= (1<<(w-1)) else v


def exact_product(site, a, b):
    # Independent of the stored products. The inputs are raw two's-complement
    # bit patterns when the corresponding port is signed.
    x = signed(a, site.wa) if site.signed[0]=='s' else a
    y = signed(b, site.wb) if site.signed[1]=='s' else b
    return (x*y) & ((1<<site.wp)-1)


def required(word, label):
    value, unknown = word
    check(unknown==0, f'OPEN {label} has unknown mask {unknown:x}')
    return value


def window_word(mode, a, b, step, shifts):
    x, y = signed(a,120), signed(b,120)
    check(step in shifts, 'unexpected Horner counter')
    da, db = shifts[step]
    ha, hb = abs(x) >> da, abs(y) >> db
    # A range miss leaves the product free in the pilot. Use its actual
    # product in this case and record the miss.
    if ha >= 2**32 or hb >= 2**32:
        return (x*y) % (1<<240), False
    if not x or not y:
        return 0, True
    lower = max(1, (ha*hb) << (da+db))
    upper = ((ha*hb+ha+hb+1) << (da+db)) - 1
    val = lower if mode.endswith('lower') else upper
    p = -val if (x<0) != (y<0) else val
    check(-(1<<239) <= p < 1<<239 and p!=0, 'bad signed endpoint')
    q = abs(p) >> (da+db)
    check(ha*hb <= q <= ha*hb+ha+hb, 'endpoint outside permitted window')
    return p % (1<<240), True


def sites_for(mode,bp):
    if mode=='real':
        return []
    if mode=='mant':
        return [s for s in bp.SITES if s.delay]
    if mode=='mant_cexp':
        return [s for s in bp.SITES if s.delay or s.p.startswith(bp.C)]
    if mode.startswith('windows'):
        return [s for s in bp.SITES if s.name in bp.STEPS]
    return bp.SITES


def verify(machine, bp, mode, sites):
    m = machine
    rows = bp.load()
    shifts = {n:bp.slices(s,rows[n],32) for s in sites for n in (s.name,) if n in bp.STEPS}
    table = {n:{t:(x,y) for t,x,y in r} for n,r in rows.items()}
    counters = {s.name:0 for s in bp.SITES}
    history = {s.name:[] for s in bp.SITES if s.delay}
    windows = mode.startswith('windows')
    deterministic = mode=='free_zero' or windows
    misses, switches = 0, 0
    trace = hashlib.sha256()
    outputs = []
    timeline = True
    for age in range(-1,LAST+1):
        for s in sites:
            # At first, every cut is completely unconstrained this cycle.
            m.vals[m.pins['cut_'+s.name]] = (0, (1<<s.wp)-1)
        if age==-1:
            m.step(False)
            after_reset = sum(bin(m.vals[i][1]).count('1') for i in m.flops)
            continue
        if mode=='free_zero':
            for s in sites:
                m.vals[m.pins['cut_'+s.name]] = (0,0)
            obs = m.step(True)
        elif windows:
            probe = m.step(True,commit=False)
            check(probe['age']==(age,0), f'unknown window age {age}')
            for s in sites:
                n = s.name
                if required(probe[n+'_used'], n):
                    x = required(probe[n+'_x'],n+'_x')
                    y = required(probe[n+'_y'],n+'_y')
                    step = required(probe[n+'_cnt'],n+'_cnt')
                    val, fit = window_word(mode, x, y, step, shifts[n])
                    misses += int(not fit)
                    switches += int(val != exact_product(s,x,y))
                    counters[n] += 1
                    m.vals[m.pins['cut_'+n]] = val,0
            obs = m.step(True)
        else:
            # For the uncut mode the pilot operands are pure observations.
            # For cuts, establish guards independently before granting a value.
            probe = m.step(True,commit=not sites)
            check(probe['age']==(age,0), f'unknown guard age {age}')
            expected = {}
            for s in bp.SITES:
                n = s.name
                row = table[n].get(age)
                a, b = probe[n+'_x'],probe[n+'_y']
                used = probe[n+'_used']
                if s.delay:
                    hist = history[n]
                    hist.append((probe[n+'_launch'],a,b))
                    v,a,b = hist[age-s.delay] if age>=s.delay else ((0,0),None,None)
                    check(used[1]==0 and used==v, f'OPEN {n} valid alignment at {age}')
                check(used==(int(row is not None),0), f'OPEN {n} use at {age}')
                if row is not None:
                    check((a,b)==((row[0],0),(row[1],0)), f'OPEN {n} operand guard at {age}')
                    value = exact_product(s,*row)
                    check(bp.product(s,*row)==value, f'pilot product mismatch {n} at {age}')
                    expected[n] = value
                    if s in sites:
                        m.vals[m.pins['cut_'+n]] = value,0
            obs = m.step(True) if sites else probe
            for n,value in expected.items():
                check(obs[n+'_p']==(value,0), f'OPEN {n} product at {age}')
                counters[n] += 1
                trace.update(f'{age} {n} {value:x}\n'.encode('ascii'))
        check(obs['age']==(age,0), f'age mismatch at {age}')
        check(obs['accepted']==(int(age==0),0), f'unexpected launch at {age}')
        if age==0:
            check((obs['sigma'],obs['t'],obs['n'])==((0x8001,0),(0xe227d,0),(42,0)),
                  'unexpected fixed request')
        valid = required(obs['valid'], f'valid at {age}')
        if valid != int(age==LAST):
            timeline = False
        if valid:
            row = {n:required(obs[n],n) for n in
                   ('z_re','z_im','req','certified','ovf','unf','entry_count','bern_count')}
            outputs.append(dict(age=age,**row))
    verdict = required(obs['certified'],'certificate at deadline')
    if not deterministic:
        check(timeline and verdict==1 and len(outputs)==1, 'deadline or timing not certified')
        check(outputs[0]['entry_count']==44 and outputs[0]['bern_count']==2,'wrong stream counts')
        check(sum(counters.values())==2289, 'wrong number of products')
    return dict(result='holds' if verdict else 'fails', timing=timeline, outputs=outputs,
                unknown_ff_bits_after_reset=after_reset, product_checks=sum(counters.values()),
                counts={n:c for n,c in counters.items() if c},
                product_trace_sha256=None if deterministic else trace.hexdigest(),
                window_range_misses=misses, nonexact_window_products=switches)


def check_clocks(wd):
    net=json.loads((wd/'model.json').read_text())['modules']['mul_pilot']
    for cell in net['cells'].values():
        if cell['type']=='$dff':
            check(cell['connections']['CLK']==net['ports']['clk']['bits'] and
                  int(cell['parameters']['CLK_POLARITY'],2)==1, 'unexpected DFF clock')
        if cell['type']=='$mem_v2':
            p=cell['parameters']
            check(not int(p['RD_CLK_ENABLE'],2),'unexpected synchronous read')
            count=int(p['WR_PORTS'],2)
            if count:
                check(int(p['WR_CLK_ENABLE'],2)==int(p['WR_CLK_POLARITY'],2)==(1<<count)-1 and
                      cell['connections']['WR_CLK']==net['ports']['clk']['bits']*count,
                      'unexpected memory clock')


def one(zeta, pilot, mode):
    start=time.monotonic()
    sys.path[:0] = [str(zeta / 'formal/em_compositional/sim'), str(pilot)]
    import build_pilot as bp
    for script in ('source_id.py','build_pilot.py'):
        subprocess.run([sys.executable,'-B',pilot/script,'--check'],cwd=zeta,check=True,
                       stdout=subprocess.DEVNULL)
    sites=sites_for(mode,bp)
    with tempfile.TemporaryDirectory(prefix='zeta-oracle-') as name:
        wd=Path(name)
        fields=elaborate(zeta,bp,wd)
        check_clocks(wd)
        model = wd/'model.btor'
        if sites:
            cut(bp,wd,sites)
            model=wd/'cut.btor'
        machine = Machine(model, load_roms(zeta), ['cut_'+s.name for s in sites])
        check(set(machine.outs)==set(fields),'missing observation port')
        for n,(w,_) in fields.items():
            check(machine.widths[machine.outs[n]]==w, f'bad output width {n}')
        for s in sites:
            pin = machine.pins['cut_'+s.name]
            check(machine.widths[pin]==s.wp and machine.outs[s.name+'_p']==pin,
                  f'{s.name}: cut did not propagate')
        evaluation=time.monotonic()
        result=verify(machine,bp,mode,sites)
        done=time.monotonic()
        scale=1024**2 if sys.platform=='darwin' else 1024
        rss=max(resource.getrusage(which).ru_maxrss for which in
                (resource.RUSAGE_SELF,resource.RUSAGE_CHILDREN))/scale
        return dict(mode=mode, cut_count=len(sites), clocked_ff_bits=sum(machine.flops.values()),
                    live_ops=len(machine.order), rom_rows=sum(machine.roms.values()),
                    elaboration_and_checks_s=round(evaluation-start,3), evaluation_s=round(done-evaluation,3),
                    elapsed_s=round(done-start,3), largest_process_mib=round(rss,1), **result)


def arb_check(zeta, row):
    import flint
    from flint import acb, arb, ctx
    ctx.prec=256
    def mpf(word):
        check((word>>85)==0 and (word>>63)&1, 'not a finite normal MPF word')
        mantissa = word % (1<<64)
        exponent = signed((word>>64)&0xfffff,20)
        sign = -1 if word & (1<<84) else 1
        return arb(sign*mantissa) * arb(2)**(exponent-64)

    certificate=json.loads((zeta/'first-zero-neighbor/certificates.json').read_text())
    tile, = certificate['tiles']
    check(tile['bounds_raw']==dict(sigma_lo=0x8001,sigma_hi=0x8001,t_lo=0xe227d,t_hi=0xe227d),
          'certificate point mismatch')
    c=tile['candidate']
    check(c['component']=='real' and c['negative'] is False, 'certificate must be positive real')
    lo,hi,err=[mpf(int(c[key].split("'h")[1],16))
               for key in ('rtl_lo_word','rtl_hi_word','error_word')]
    z = acb(arb(0x8001)/65536, arb(0xe227d)/65536).zeta()
    re,im=mpf(row['z_re']),mpf(row['z_im'])
    check(0 < err and err < lo and lo <= re and re <= hi, 'invalid RTL enclosure')
    check(abs(lo-z.real) <= err and abs(hi-z.real) <= err, 'error does not cover window')
    check(abs(re-z.real) <= err and z.real>0, 'nonzero check failed')
    return dict(python_flint=flint.__version__,arb_bits=ctx.prec,
                zeta_re=str(z.real),zeta_im=str(z.imag),rtl_re=str(re),rtl_im=str(im),
                real_abs_error=str(abs(re-z.real)),real_error_limit=str(err),
                real_interval_lower=str(lo),real_interval_upper=str(hi))


def attempt(args,mode):
    command=[sys.executable,'-B',str(HERE/'oracle.py'),'--root',str(args.root),
             '--pilot',str(args.pilot),'--mode',mode,'--child']
    start=time.monotonic()
    p=subprocess.Popen(command,stdout=subprocess.PIPE,text=True,start_new_session=True)
    try:
        out,_=p.communicate(timeout=args.timeout)
    except subprocess.TimeoutExpired:
        # Only the new process group belonging to this trial.
        try:
            os.killpg(p.pid,signal.SIGKILL)
        except ProcessLookupError:
            pass
        p.wait()
        return dict(mode=mode,result='timeout',wall_s=round(time.monotonic()-start,3))
    if p.returncode:
        return dict(mode=mode,result='open/error',exit=p.returncode,
                    wall_s=round(time.monotonic()-start,3))
    trial=json.loads(out)
    trial['wall_s']=round(time.monotonic()-start,3)
    return trial


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--root',type=Path,default=Path.cwd(),help='inner zeta/ checkout')
    parser.add_argument('--pilot',type=Path,help='directory containing build_pilot.py')
    parser.add_argument('--mode',choices=(*MODES,'all'),default='all')
    parser.add_argument('--timeout',type=int,default=3600,help='hard limit in seconds per mode')
    parser.add_argument('--out',type=Path,help='write a new JSON result file')
    parser.add_argument('--arb',action='store_true',help='check the uncut output using python-flint')
    parser.add_argument('--child',action='store_true',help=argparse.SUPPRESS)
    args=parser.parse_args()
    args.root=args.root.resolve()
    args.pilot=(args.pilot or args.root/'zeta-mul-pilot').resolve()
    if args.timeout<=0 or (args.arb and args.mode not in ('real','all')):
        parser.error('use positive timeout and --arb only for real or all')
    if not (args.pilot/'build_pilot.py').is_file():
        parser.error('provide --pilot pointing to the multiplication pilot')
    if args.out and args.out.exists():
        parser.error('choose a new path for --out')
    if args.child:
        print(json.dumps(one(args.root,args.pilot,args.mode)))
        return 0
    import platform
    data = dict(timeout_s=args.timeout,python=platform.python_version(),system=platform.system(),
                arch=platform.machine(),yosys=subprocess.check_output(['yosys','-V'],text=True).strip(),
                reset_edges=1,ages=[0,LAST],sigma_raw='0x00008001',t_raw='0x000e227d',N=42,M=2,
                hashes={p.name:digest(p) for p in (HERE/'btor.py',HERE/'oracle.py',
                        args.pilot/'mul_pilot.sv',args.pilot/'operands.tsv',
                        args.pilot/'evidence/source.sha256',args.root/'first-zero-neighbor/certificates.json',
                        args.root/'formal/em_compositional/sim/state_regs.py')},
                trials=[])
    print('Elapsed wall time includes cold elaboration and the product checks.')
    for mode in MODES if args.mode=='all' else [args.mode]:
        trial=attempt(args,mode)
        data['trials'].append(trial)
        print(f"{mode:15} {trial['result']:12} {trial['wall_s']:9.3f}s",end='')
        for output in trial.get('outputs',[]):
            print(f"  age {output['age']} re={output['z_re']:022x} im={output['z_im']:022x}",end='')
        print(flush=True)
        if mode=='real' and args.arb and trial['result']=='holds':
            data['arb']=arb_check(args.root,trial['outputs'][0])
            print('Arb recheck passed for both enclosure endpoints and RTL output.',flush=True)
    if args.out:
        args.out.write_text(json.dumps(data,indent=2)+'\n')
    return int(any(t['result'] not in ('holds','fails') for t in data['trials']))


if __name__=='__main__':
    sys.exit(main())
