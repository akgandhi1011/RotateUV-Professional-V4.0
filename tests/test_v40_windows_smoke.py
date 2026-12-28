#!/usr/bin/env python3
"""Portable, NumPy-free post-MSVC smoke test for the V4.0 Windows worker.

Exercises the *compiled Windows binary* rather than a Linux proxy. The full
scientific geometry/regression suite executes on Linux before this build job.
"""
from pathlib import Path
import subprocess
import sys
import tempfile

EXPECTED_VERSION = 'RotateUV_AutoSeam 4.0.3-optionA-rc1'
EXPECTED_COUNTS = {'cube': 10, 'cylinder': 49, 'chamfer_box': 7,
                   'annulus': 1, 'hollow_tube': 100}


def call(args):
    return subprocess.run([str(a) for a in args], capture_output=True,
                          text=True, timeout=45)


def check_seams(path, vertices):
    lines = path.read_text(encoding='utf-8').splitlines()
    assert len(lines) >= 7 and lines[0] == 'RUVSEAM 1', 'Bad protocol header'
    assert lines[-1] == 'END', 'Missing protocol terminator'
    assert 'POLICY PROFESSIONAL_MINIMAL_SEAMS' in lines, 'Policy changed'
    count = next(int(s.split()[1]) for s in lines if s.startswith('SEAMS '))
    seams = [tuple(map(int, s.split()[1:])) for s in lines if s.startswith('SEAM ')]
    assert count == len(seams), 'SEAMS count does not match actual output'
    assert len(seams) == len(set(seams)), 'Duplicate seam edge'
    for a, b in seams:
        assert 1 <= a <= vertices and 1 <= b <= vertices and a != b, 'Invalid vertex index'
    return count


def main():
    if len(sys.argv) != 2:
        print('Usage: python -I tests/test_v40_windows_smoke.py <path_to_exe>',file=sys.stderr)
        return 2
    worker = Path(sys.argv[1]).resolve()
    assert worker.is_file(), f'Missing compiled worker: {worker}'
    version = call([worker, '--version'])
    assert version.returncode == 0 and version.stdout.strip() == EXPECTED_VERSION, \
        f'Bad version: {version.returncode}, {version.stdout!r}, {version.stderr!r}'
    fx = Path(__file__).resolve().parent/'fx'
    assert (fx/'cube.obj').is_file(), 'Missing generated fixtures; run tests/fixtures.py'
    with tempfile.TemporaryDirectory(prefix='ruv4_win_smoke_') as t:
        t = Path(t)
        for name, expected in EXPECTED_COUNTS.items():
            obj = fx/(name+'.obj')
            a, b = t/(name+'.seams'), t/(name+'.again.seams')
            for output in (a, b):
                result = call([worker, obj, output])
                assert result.returncode == 0 and output.is_file(), \
                    f'{name}: worker failed: {result.stderr}'
            assert a.read_bytes() == b.read_bytes(), f'{name}: nondeterministic output'
            verts = sum(1 for ln in obj.read_text().splitlines() if ln.startswith('v '))
            count = check_seams(a, verts)
            assert count == expected, f'{name}: expected {expected} edges, got {count}'
            print(f'PASS Windows {name}: {count} seams, deterministic', flush=True)
        poly = Path(__file__).resolve().parent/'assets'/'rounded_N1_native_polygon.obj'
        assert poly.is_file(), 'Linux staging did not include native polygon fixture'
        p0 = t/'native_polygon.seams'
        reply = call([worker, poly, p0])
        assert reply.returncode == 0 and p0.is_file(), \
            f'Native polygon OBJ failed: {reply.stderr}'
        P = [list(map(int, ln.split()[1:])) for ln in poly.read_text().splitlines()
             if ln.startswith('f ')]
        allowed = {tuple(sorted((face[i],face[(i+1)%len(face)])))
                   for face in P for i in range(len(face))}
        chosen = {tuple(sorted(map(int, ln.split()[1:])))
                  for ln in p0.read_text().splitlines() if ln.startswith('SEAM ')}
        assert len(chosen)==20, f'Unexpected native polygon seam count: {len(chosen)}'
        assert chosen <= allowed, f'Worker output non-selectable diagonals: {chosen-allowed}'
        print('PASS Windows native polygon topology: 20 selectable seam edges')

        maxstyle = Path(__file__).resolve().parent/'assets'/'maxstyle_N16_native_polygon.obj'
        assert maxstyle.is_file(), 'Linux staging did not include 16-segment chamfer fixture'
        ns = t/'maxstyle_N16.seams'
        result = call([worker, maxstyle, ns])
        assert result.returncode == 0 and ns.is_file(), \
            f'N16 native polygon seam planning failed: {result.stderr}'
        faces = [list(map(int, ln.split()[1:])) for ln in maxstyle.read_text().splitlines()
                 if ln.startswith('f ')]
        allowed = {tuple(sorted((face[i], face[(i+1) % len(face)])))
                   for face in faces for i in range(len(face))}
        selected = {tuple(sorted(map(int, ln.split()[1:])))
                    for ln in ns.read_text().splitlines() if ln.startswith('SEAM ')}
        assert len(selected) == 204, f'N16 expected 204 cuts, got {len(selected)}'
        assert selected <= allowed, 'N16 output contains nonselectable internal diagonals'

        # Old V4.0.2 produced 212 valid selectable cuts but switched ring
        # levels near corners. Six topological disks alone did not catch it.
        V=[tuple(map(float,ln.split()[1:4])) for ln in
           maxstyle.read_text().splitlines() if ln.startswith('v ')]
        planes={'top':set(),'bottom':set()}
        flat_counts={'top':0,'bottom':0}
        for a,b in selected:
            ya,yb=V[a-1][1],V[b-1][1]
            if abs(ya-yb)<1e-7:
                side='top' if (ya+yb)>0 else 'bottom'
                planes[side].add(round((ya+yb)*0.5,6))
                flat_counts[side]+=1
        assert len(planes['top'])==len(planes['bottom'])==1, \
            f'N16 seam loop changes axial level: {planes}'
        assert flat_counts=={'top':68,'bottom':68}, \
            f'N16 fillet rings incomplete: {flat_counts}'
        print('PASS Windows high-resolution native chamferbox: 204 selectable seam cuts')

        bad = t/'malformed.obj'
        bad.write_text('v 0 0 0\nf 1 2 3\n')
        got = call([worker, bad, t/'bad.seams'])
        assert got.returncode != 0, 'Malformed OBJ unexpectedly accepted'
        got = call([worker, '--stage32-feature-net'])
        assert got.returncode != 0, 'Unsafe experimental routing flag unexpectedly accepted'
    print('PASS V4.0.3 Option A Windows native binary checks', flush=True)
    return 0


if __name__ == '__main__':
    try:
        sys.exit(main())
    except (AssertionError, OSError, subprocess.TimeoutExpired) as ex:
        print(f'FAILED Windows native smoke test: {ex}', file=sys.stderr, flush=True)
        sys.exit(1)
