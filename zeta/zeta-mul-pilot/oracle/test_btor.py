#!/usr/bin/env python3
"""Exhaustive small-word tests for the conservative transfer functions."""
from itertools import product
from btor import ARITY, check, evaluate, shared

W = 3
M = (1<<W)-1
S = 1<<(W-1)


def signed(x):
    return x if x<S else x-M-1


def matches(word, value):
    actual, free = word
    return (value & ~free)==actual


def vectors(w):
    return {(x,u): [v for v in range(1<<w) if matches((x,u),v)]
            for x,u in product(range(1<<w), repeat=2) if not x&u}


def main():
    words = vectors(W)
    natural = {
        'not': lambda a: M-a,
        'neg': lambda a: (-a)%(M+1),
        'uext': lambda a: a,
        'slice': lambda a: a//2,
        'redor': lambda a: int(a>0),
    }
    binary = {
        'add':lambda a,b:(a+b)%(M+1),
        'sub':lambda a,b:(a-b)%(M+1),
        'mul':lambda a,b:(a*b)%(M+1),
        'udiv':lambda a,b:M if b==0 else a//b,
        'and':lambda a,b:a&b,
        'or':lambda a,b:a|b,
        'xor':lambda a,b:a^b,
        'sll':lambda a,b:(a*(2**b))%(M+1),
        'srl':lambda a,b:a//(2**b),
        'concat':lambda a,b:a*(M+1)+b,
        'eq':lambda a,b:int(a==b),
        'slt':lambda a,b:int(signed(a)<signed(b)),
        'slte':lambda a,b:int(signed(a)<=signed(b)),
        'sgt':lambda a,b:int(signed(a)>signed(b)),
        'sgte':lambda a,b:int(signed(a)>=signed(b)),
        'ult':lambda a,b:int(a<b),
        'ulte':lambda a,b:int(a<=b),
        'ugt':lambda a,b:int(a>b),
        'ugte':lambda a,b:int(a>=b),
    }
    check(set(natural)|set(binary)|{'ite','read','write'} == set(ARITY),'test coverage')
    count=0
    for op,fn in natural.items():
        mask={'redor':1,'slice':M//2,'uext':2*M+1}.get(op,M)
        for a, xs in words.items():
            value = evaluate([a],op,mask,0,0,1,0,S)
            for x in xs:
                check(matches(value,fn(x)), (op,x,value))
                count+=1
    for op,fn in binary.items():
        mask=(1<<(2*W))-1 if op=='concat' else M
        if op=='eq' or op.endswith(('lt','gt','lte','gte')):
            mask=1
        for (a,xs),(b,ys) in product(words.items(),repeat=2):
            value = evaluate([a,b],op,mask,0,1,0,W,S)
            for x,y in product(xs,ys):
                check(matches(value,fn(x,y)), (op,x,y,value))
                count+=1
    for (a,xs),(b,ys) in product(words.items(),repeat=2):
        check(all(matches(shared(a,b),v) for v in xs+ys), 'join')
        for c,cs in vectors(1).items():
            value = evaluate([c,a,b],'ite',M,0,1,2,0,S)
            mem = {0:a,1:b}
            read = evaluate([mem,c],'read',M,0,1,0,0,S)
            update = evaluate([mem,c,b],'write',0,0,1,2,0,S)
            for d,x,y in product(cs,xs,ys):
                check(matches(value,x if d else y), 'mux')
                check(matches(read,[x,y][d]), 'read')
                expected=[x,y]
                expected[d]=y
                check(all(matches(update.get(i,(0,M)),v) for i,v in enumerate(expected)), 'write')
                count+=3
    print(f'PASS {count} concrete containment tests over {len(ARITY)} BTOR2 operations')


if __name__=='__main__':
    main()
