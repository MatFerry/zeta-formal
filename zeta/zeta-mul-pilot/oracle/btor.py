"""Conservative one-step interpreter for this Yosys BTOR2 fragment.

Each vector is (value, unknown_mask), with unknown bits zero in value. An
unknown bit represents both possibilities, without assuming correlation.
An array is a dictionary of known entries. Absent entries are unconstrained.
Unsupported operations, schedules or initializations are errors.
"""
from pathlib import Path


def check(ok, message):
    if not ok:
        raise ValueError(message)


def shared(a, b):
    """Least independent-bit upper bound of a and b."""
    if isinstance(a, dict):
        return {key: shared(a[key], b[key]) for key in a.keys() & b.keys()}
    x, u = a
    y, v = b
    return (x & y, (x ^ y) | u | v)


def evaluate(vals, op, m, i, j, k, shift, sign):
    """m masks the result. shift is for concatenation. sign is input MSB."""
    if op == 'ite':
        if vals[i][1]:
            return shared(vals[j], vals[k])
        return vals[j] if vals[i][0] else vals[k]
    if op == 'read':
        idx, q = vals[j]
        return (0, m) if q else vals[i].get(idx, (0, m))
    if op == 'write':
        idx, q = vals[j]
        if q:
            return {}  # At worst every array element may have changed.
        mem = vals[i].copy()
        mem[idx] = vals[k]
        return mem
    x, u = vals[i]
    if op == 'slice':
        return (x >> k) & m, (u >> k) & m
    if op == 'uext':
        return x, u
    if op == 'not':
        return m ^ x ^ u, u
    if op == 'neg':
        return (0,m) if u else ((-x) & m, 0)
    if op == 'redor':
        return int(x != 0), int(not x and bool(u))
    y, v = vals[j]
    if op == 'concat':
        return (x << shift) | y, (u << shift) | v
    if op == 'and':
        return x & y, (u & v) | (u & y) | (v & x)
    if op == 'or':
        return x | y, (u | v) & ~(x | y)
    if op == 'xor':
        return (x ^ y) & ~(u | v), u | v
    if op == 'eq':
        if (x ^ y) & ~(u | v):
            return 0, 0
        return (0,1) if u or v else (1,0)
    if op in ('sll','srl') and not v:
        if y >= m.bit_length():
            return 0,0
        if op == 'sll':
            return (x << y) & m, (u << y) & m
        return x >> y, u >> y
    if u or v:
        return 0, m
    if op == 'mul':
        return x*y & m, 0
    if op == 'add':
        return (x+y) & m, 0
    if op == 'sub':
        return (x-y) & m, 0
    if op == 'udiv':
        return (x//y if y else m), 0
    if op.startswith('s'):
        x ^= sign
        y ^= sign
    if op.endswith('lte'):
        return int(x <= y),0
    if op.endswith('gte'):
        return int(x >= y),0
    if op.endswith('lt'):
        return int(x < y),0
    if op.endswith('gt'):
        return int(x > y),0
    raise ValueError(f'Unsupported operation {op}')


ARITY = {}
for op in 'not neg redor uext slice'.split():
    ARITY[op] = 1
for op in 'eq add sub mul udiv sll srl and or xor concat read ugt ugte ult ulte sgt sgte slt slte'.split():
    ARITY[op] = 2
ARITY.update(ite=3, write=3)


class Machine:
    """Parse one topological BTOR2 circuit. Validate and fold ROM initializers."""

    def __init__(self, path, tables, cuts=()):
        self.ins = {}
        self.outs = {}
        self.states = {}
        self.nxt = {}
        self.roms = {}
        self.widths = widths = {}
        self.init = {}
        sorts, ops, values = {}, {}, [None]
        for line in Path(path).read_text().splitlines():
            tokens = line.partition(';')[0].split()
            if not tokens:
                continue
            idx, op = int(tokens[0]), tokens[1]
            check(idx == len(values), 'unexpected BTOR2 numbering')
            values.append(None)
            args = tokens[2:]
            if op == 'sort':
                if args[0] == 'bitvec':
                    sorts[idx] = int(args[1])
                elif args[0] == 'array':
                    sorts[idx] = (sorts[int(args[1])],sorts[int(args[2])])
                else:
                    raise ValueError(f'unsupported sort {args[0]}')
                continue
            if op == 'output':
                check(args[1].startswith('obs_'),line)
                self.outs[args[1][4:]] = int(args[0])
                continue
            w = sorts[int(args[0])]
            widths[idx] = w
            a = args[1:]
            if op == 'const':
                check(len(a[0]) == w, line)
                values[idx] = (int(a[0], 2), 0)
            elif op in ('input','state'):
                (self.states if op == 'state' else self.ins)[idx] = a[0] if a else ''
                values[idx] = {} if isinstance(w,tuple) else (0,(1<<w)-1)
            elif op == 'next':
                dst, src = map(int,a[:2])
                check(dst in self.states and dst not in self.nxt, line)
                self.nxt[dst] = src
            elif op == 'init':
                dst, src = map(int,a[:2])
                name = self.states[dst]
                check(name in tables and self.nxt.get(dst,dst) == dst, line)
                self.init[dst] = src
            elif op in ARITY:
                refs = tuple(map(int,a[:ARITY[op]]))
                check(all(0 < r < idx for r in refs), line)
                ops[idx] = (op, refs, int(a[2]) if op == 'slice' else 0)
                if op == 'slice':
                    check(w == int(a[1])-int(a[2])+1, line)
            else:
                raise ValueError('unsupported BTOR2 operation '+op)
        self.vals = values
        # The six read-only tables are initialized by a chain of writes at
        # known addresses over an arbitrary base array. Match every row.
        for dst, src in self.init.items():
            name = self.states[dst]
            check(self.nxt[dst] == dst, name+' is not a ROM')
            seen = {}
            while src in ops:
                op, (prev, address, data), _ = ops[src]
                check(op == 'write', name)
                check(address not in ops and data not in ops, 'nonconstant ROM')
                idx, q = values[address]
                value, u = values[data]
                check(not q and not u and idx not in seen, 'invalid ROM write')
                seen[idx] = (value, 0)
                src = prev
            check(src in self.states and not values[src], name+' base')
            check(seen == {i:(v,0) for i,v in enumerate(tables[name])}, name+' contents disagree')
            values[dst] = seen
            self.roms[name] = len(seen)
        check(set(self.roms) == set(tables), 'missing ROM')
        self.pins = {name:idx for idx,name in self.ins.items() if name}
        check(set(self.pins) == {'clk','rst_n'} | set(cuts), 'unexpected input names')
        # Backward cone of next states and observation ports. ROM write
        # initializers have already been checked and need no cycle work.
        required = set(self.outs.values()) | set(self.nxt.values())
        order = []
        for idx in reversed(ops):
            if idx not in required:
                continue
            op, refs, low = ops[idx]
            required.update(refs)
            w = widths[idx]
            mask = 0 if isinstance(w, tuple) else (1<<w)-1
            i, j, k = (*refs,0,low)[:3] if len(refs)==1 else (*refs,0)[:3]
            shift = widths[j] if op == 'concat' else 0
            sign = 0 if isinstance(widths[i],tuple) else 1 << (widths[i]-1)
            order.append((idx,op,mask,i,j,k,shift,sign))
        check(self.pins['clk'] not in required, 'clock must be implicit in transition system')
        self.order = order[::-1]
        self.regs = [(dst,src) for dst,src in self.nxt.items() if dst != src]
        self.flops = {dst:w for dst,w in widths.items() if dst in self.nxt and isinstance(w,int)}
        self.fresh_inputs = len(required & set(self.ins)) - 1 - len(cuts)
        self.fresh_state = len(required & (set(self.states)-set(self.nxt)))

    def step(self, rst_n, commit=True):
        vals = self.vals
        vals[self.pins['rst_n']] = int(rst_n),0
        for idx,op,m,i,j,k,shift,sign in self.order:
            vals[idx] = evaluate(vals,op,m,i,j,k,shift,sign)
        observed = {name:vals[src] for name,src in self.outs.items()}
        if commit:
            for idx,x in [(dst,vals[src]) for dst,src in self.regs]:
                vals[idx] = x
        return observed

