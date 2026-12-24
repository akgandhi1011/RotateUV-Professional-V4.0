#!/usr/bin/env python3
"""Regression for EXE OBJ n-gon handling and selectable seam-edge topology.

Generates a rounded box from our own procedural generator, reconstructs the
true planar/fillet quad loops, and tests that the worker never returns a hidden
triangulation diagonal. Does not require any private customer OBJ.
"""
import argparse
from collections import Counter
from pathlib import Path
import subprocess
import sys
import tempfile

# GitHub Actions runs tests with python -I; isolated mode excludes the
# script directory from sys.path. Resolve sibling test helpers explicitly.
sys.path.insert(0, str(Path(__file__).resolve().parent))

from rounded_box_stage2 import make_rounded_box, write_obj
from evaluate import read_obj, read_seams, build_charts, chart_local, chart_topology

SEGMENTS=(1,2,3,4,5,6,8,10,16,32)


def generate_poly_obj(path, N, **kwargs):
    verts,tris=make_rounded_box(N,**kwargs)
    # The generator emits each planar/fillet quad as exactly two consecutive
    # triangles. The corner octant patches are triangles and remain unchanged.
    nquads=6+12*N
    polygons=[]
    for k in range(nquads):
        t0,t1=tris[2*k],tris[2*k+1]
        counts=Counter(tuple(sorted(e)) for tri in (t0,t1)
                       for e in ((tri[0],tri[1]),(tri[1],tri[2]),(tri[2],tri[0])))
        perimeter={e for e,num in counts.items() if num==1}
        if len(perimeter)!=4:
            raise AssertionError(f'Could not recover quad {k} at N={N}')
        # Directed triangle boundaries trace a consistently wound loop.
        edges=[(a,b) for tri in (t0,t1)
               for a,b in ((tri[0],tri[1]),(tri[1],tri[2]),(tri[2],tri[0]))
               if tuple(sorted((a,b))) in perimeter]
        chain=[edges[0][0],edges[0][1]]
        while len(chain)<4:
            matches=[b for a,b in edges if a==chain[-1] and b not in chain]
            if len(matches)!=1:
                raise AssertionError(f'Broken quad loop at N={N}, {chain}')
            chain.append(matches[0])
        if set(chain)!=set(t0)|set(t1):
            raise AssertionError(f'Quad vertices mismatch at N={N}')
        polygons.append(chain)
    polygons.extend(tris[2*nquads:])
    path=Path(path)
    with path.open('w') as out:
        out.write('# native polygon boundary test, generated without user assets\n')
        for p in verts:
            out.write('v '+' '.join(f'{v:.17g}' for v in p)+'\n')
        for f in polygons:
            out.write('f '+' '.join(str(v) for v in f)+'\n')
    return verts,polygons


def source_edges(polygons):
    return {tuple(sorted((face[k],face[(k+1)%len(face)])))
            for face in polygons for k in range(len(face))}


def run(worker,src,dst):
    proc=subprocess.run([str(worker),str(src),str(dst),'--verbose'],
                        capture_output=True,text=True,timeout=90)
    if proc.returncode or not dst.exists():
        raise AssertionError(f'{src.name}: worker failed {proc.stderr}')
    return read_seams(dst),proc.stderr


def check_disks(V,F,seams):
    charts,start,dsu,_=build_charts(V,F,seams)
    if len(charts)!=6:
        raise AssertionError(f'Unexpected chart count: {len(charts)}')
    for chart in charts:
        p,tris=chart_local(V,F,chart,start,dsu)
        if chart_topology(p,tris)!=(1,1):
            raise AssertionError('Non-disk or damaged chart')


def main():
    ap=argparse.ArgumentParser()
    ap.add_argument('worker',type=Path)
    ap.add_argument('--v40',type=Path,help='Optional baseline worker for triangle-OBJ byte identity')
    args=ap.parse_args()
    worker=args.worker.resolve()
    base=args.v40.resolve() if args.v40 else None
    ok=0
    with tempfile.TemporaryDirectory() as td:
        d=Path(td)
        for N in SEGMENTS:
            for kind,kw in [('base',{}),('rotated',{'rotated':True}),
                            ('mirrored',{'mirrored':True})]:
                tri=d/f'tri_{N}_{kind}.obj'
                poly=d/f'poly_{N}_{kind}.obj'
                write_obj(tri,N,**kw)
                _,faces=generate_poly_obj(poly,N,**kw)
                S,verbose=run(worker,poly,d/f'poly_{N}_{kind}.seams')
                bad=S-source_edges(faces)
                if bad:
                    raise AssertionError(f'N={N} {kind}: nonselectable seams: {sorted(bad)[:5]}')
                V,F=read_obj(poly)
                check_disks(V,F,S)
                tri_out=d/f'tri_{N}_{kind}.seams'
                run(worker,tri,tri_out)
                if base:
                    old=d/f'old_{N}_{kind}.seams'
                    run(base,tri,old)
                    if old.read_bytes()!=tri_out.read_bytes():
                        raise AssertionError(f'Legacy triangle output changed N={N} {kind}')
                ok+=1
                print(f'PASS N={N:2d} {kind:8s}: {len(S):4d} native selectable cuts, six disks',flush=True)
        print(f'PASS {ok} native polygon meshes; prior triangle mode regression-free')
    return 0

if __name__=='__main__':
    sys.exit(main())
