#!/usr/bin/env python3
"""Build closed synthetic rounded-box test meshes and intentionally incomplete seam graphs.
Only standard-library Python. Each test includes 4 long planar sides around its ring
and 4 deterministic vertical cuts. The intended repair is two complete rings plus
4 connecting vertical paths (6 islands). No worker-output behavior is assumed.
"""
from pathlib import Path
import math
BASE = Path(__file__).resolve().parent
BASE.mkdir(parents=True, exist_ok=True)


def generate(n, axis=1, rotate=False, triangulate=False, outdir=None):
    dest=Path(outdir) if outdir else BASE
    dest.mkdir(parents=True,exist_ok=True)
    # n short chord edges per rounded corner, plus a long straight side.
    # 4*(n+1) vertices per fillet ring. Even and odd n are both tested.
    profile=[]
    a,b,r=2.0,4.0,.18
    corners=[(a-r,b-r,0),(-a+r,b-r,90),(-a+r,-b+r,180),(a-r,-b+r,270)]
    for cx,cz,base in corners:
        for j in range(n+1):
            th=math.radians(base+90*j/n)
            profile.append((cx+r*math.cos(th),cz+r*math.sin(th)))
    nv=len(profile)
    stations=[10.00,9.98,9.95,9.90,9.10,9.05,9.02,9.00]
    radii=[.155,.17,.18,.195,.195,.18,.17,.155]
    verts=[]
    for iy,station in enumerate(stations):
        scale=radii[iy]/r
        for x,z in profile:
            # Rounding with consistent precision to mirror Max OBJ export.
            xx=x*scale
            zz=z*scale
            p=(xx,station,zz)
            if axis==0:p=(station,xx,zz)
            if axis==2:p=(xx,zz,station)
            if rotate:
                # Two independent arbitrary rotations: no world axis is aligned.
                x,y,z=p; c,s=math.cos(.42),math.sin(.42)
                x,y=x*c-y*s, x*s+y*c
                c,s=math.cos(.31),math.sin(.31)
                y,z=y*c-z*s, y*s+z*c
                p=(x,y,z)
            verts.append(p)
    faces=[]
    faces.append(tuple(i+1 for i in range(nv-1,-1,-1)))
    for k in range(len(stations)-1):
        for i in range(nv):
            j=(i+1)%nv
            a=k*nv+i+1;b=k*nv+j+1
            c=(k+1)*nv+j+1;d=(k+1)*nv+i+1
            faces.append((a,b,c,d))
    faces.append(tuple((len(stations)-1)*nv+i+1 for i in range(nv)))
    path=dest/(f'rounded_box_chamfer_{n:02d}_axis{axis}'+('_rot' if rotate else '')+('_tri' if triangulate else '')+'.obj')
    if triangulate:
        tris=[]
        for f in faces:
            for j in range(1,len(f)-1):tris.append((f[0],f[j],f[j+1]))
        faces=tris
    with path.open('w') as f:
        f.write(f'# Synthetic closed rounded-box with {n} corner edges per ring\n')
        for p in verts:f.write('v %.7f %.7f %.7f\n'%p)
        for face in faces:f.write('f '+' '.join(map(str,face))+'\n')
    def ring_edges(level):
        return [tuple(sorted(((level*nv+i+1),(level*nv+((i+1)%nv)+1)))) for i in range(nv)]
    cut=set()
    # Roughly 2/3 coverage of each intended cross section, deliberately
    # fragmented. More rings at adjacent stations simulate erroneous switching.
    for level in (2,5):
        for i,e in enumerate(ring_edges(level)):
            if i%(n+1)!=1:cut.add(e)
    for level in (1,6):
        for i,e in enumerate(ring_edges(level)):
            if i%(n+1)==1:cut.add(e)
    # Four evenly distributed, axial connectors through central wall.
    for corner in range(4):
        pos=corner*(n+1)+(n//2)
        for level in (2,3,4):
            a=level*nv+pos+1;b=(level+1)*nv+pos+1
            cut.add(tuple(sorted((a,b))))
    sp=dest/(f'rounded_box_chamfer_{n:02d}_axis{axis}'+('_rot' if rotate else '')+('_tri' if triangulate else '')+'.seams')
    with sp.open('w') as f:
        f.write('COMPONENTS 1\nFAILED_COMPONENTS 0\nUNMATCHED_TRIANGLES 0\n')
        for a,b in sorted(cut):f.write(f'SEAM {a} {b}\n')
    return path,sp


if __name__=='__main__':
    for n in (1,3,4,5,8,16,32):
        for axis in (0,1,2):
            generate(n,axis)
