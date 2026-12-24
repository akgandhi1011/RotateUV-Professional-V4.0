#!/usr/bin/env python3
"""Procedural Max-style ChamferBox polygon topology, NO user assets.

Six planar cores, 12 cylindrical bands, 8 spherical corner patches.
Four (N+1)-vertex rounded-rectangle arcs per ring, 2*N rings plus
4-vertex planar ends. Y is the extrusion axis. Unlike the old barycentric
fixture, the corner arcs are evenly sampled in angle (the construction used
by a ChamferBox fillet); this catches mismatched corner junction columns.

Output is a closed convex mesh with mixed quad and triangle polygons.
All faces are consistently wound outward. Supports non-uniform extents.
"""
import math
from pathlib import Path


def make_model(segments=3, core=(0.3619, 0.3234, 0.9035), radius=0.0625, decimals=8):
    n=segments
    if not 1 <= n <= 64 or min(core) <= 0 or radius <= 0:
        raise ValueError('Require 1..64 segments and positive core sizes/radius')
    A,B,C=map(float,core)
    verts=[];faces=[]
    def V(x,y,z):
        verts.append(tuple(round(v,decimals) for v in (x,y,z)))
        return len(verts)
    def ring(y,rho):
        pts=[]
        pts.append(V(-A,y,-C-rho))
        for k in range(1,n+1):
            t=k*math.pi/(2*n);pts.append(V(-A-rho*math.sin(t),y,-C-rho*math.cos(t)))
        pts.append(V(-A-rho,y,+C))
        for k in range(1,n+1):
            t=k*math.pi/(2*n);pts.append(V(-A-rho*math.cos(t),y,C+rho*math.sin(t)))
        pts.append(V(+A,y,C+rho))
        for k in range(1,n+1):
            t=k*math.pi/(2*n);pts.append(V(A+rho*math.sin(t),y,C+rho*math.cos(t)))
        pts.append(V(A+rho,y,-C))
        for k in range(1,n+1):
            t=k*math.pi/(2*n);pts.append(V(A+rho*math.cos(t),y,-C-rho*math.sin(t)))
        assert len(pts)==4*(n+1)
        return pts
    def orient(face):
        p=[verts[v-1] for v in face];a,b,c=p[:3]
        u=[b[i]-a[i] for i in range(3)];v=[c[i]-a[i] for i in range(3)]
        cross=(u[1]*v[2]-u[2]*v[1],u[2]*v[0]-u[0]*v[2],u[0]*v[1]-u[1]*v[0])
        mid=[sum(pp[i] for pp in p)/len(p) for i in range(3)]
        return face if sum(cross[i]*mid[i] for i in range(3))>0 else list(reversed(face))
    def F(ids,start=None):
        ordered=orient(ids)
        if start is not None:
            k=ordered.index(start)
            ordered=ordered[k:]+ordered[:k]
        faces.append(ordered)
    def core_face(y):
        return [V(-A,y,-C),V(-A,y,C),V(A,y,C),V(A,y,-C)]
    def cap_core_to_ring(core_pts,ring_pts,is_bottom=False):
        for k in range(4):
            nodes=ring_pts[k*(n+1):(k+1)*(n+1)]
            for j in range(n):F([core_pts[k],nodes[j],nodes[j+1]],start=(nodes[j] if is_bottom else None))
            k2=(k+1)%4
            F([core_pts[k],nodes[-1],ring_pts[k2*(n+1)],core_pts[k2]],start=(nodes[-1] if is_bottom else None))
    top=core_face(B+radius)
    F(top)
    rings=[]
    for i in range(1,n+1):
        theta=(n-i)*math.pi/(2*n)
        rings.append(ring(B+radius*math.sin(theta),radius*math.cos(theta)))
    for i in range(0,n):
        theta=i*math.pi/(2*n)
        rings.append(ring(-B-radius*math.sin(theta),radius*math.cos(theta)))
    bottom=core_face(-B-radius)
    F(bottom)
    cap_core_to_ring(top,rings[0])
    for layer0,layer1 in zip(rings,rings[1:]):
        for i in range(len(layer0)):
            j=(i+1)%len(layer0)
            F([layer0[i],layer0[j],layer1[j],layer1[i]],start=layer0[i])
    cap_core_to_ring(bottom,rings[-1],is_bottom=True)
    assert len(verts)==8+8*n*(n+1)
    assert len(faces)==(2+8+(2*n-1)*4*(n+1))+(8*n)
    return verts,faces


def write_model(path,segments=3,**kwargs):
    v,f=make_model(segments,**kwargs)
    path=Path(path)
    with path.open('w') as out:
        out.write('# GENERATED procedural Max-style chamferbox; no user geometry\n')
        for x,y,z in v:out.write('v %.10g %.10g %.10g\n'%(x,y,z))
        for face in f:out.write('f '+' '.join(str(i) for i in face)+'\n')
    return v,f

if __name__=='__main__':
    import argparse
    ap=argparse.ArgumentParser()
    ap.add_argument('out')
    ap.add_argument('-n','--segments',type=int,default=3)
    args=ap.parse_args()
    vs,fs=write_model(args.out,args.segments)
    print('vertices',len(vs),'polygons',len(fs))
