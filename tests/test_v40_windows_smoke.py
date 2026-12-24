#!/usr/bin/env python3
"""Portable, NumPy-free post-MSVC smoke test for the V4.0 Windows worker.

Exercises the *compiled Windows binary* rather than a Linux proxy. The full
scientific geometry/regression suite executes on Linux before this build job.
"""
from pathlib import Path
import subprocess
import sys
import tempfile

EXPECTED_VERSION = 'RotateUV_AutoSeam 4.0.0'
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
        bad = t/'malformed.obj'
        bad.write_text('v 0 0 0\nf 1 2 3\n')
        got = call([worker, bad, t/'bad.seams'])
        assert got.returncode != 0, 'Malformed OBJ unexpectedly accepted'
        got = call([worker, '--stage32-feature-net'])
        assert got.returncode != 0, 'Unsafe experimental routing flag unexpectedly accepted'
    print('PASS V4.0 Windows native binary checks', flush=True)
    return 0


if __name__ == '__main__':
    try:
        sys.exit(main())
    except (AssertionError, OSError, subprocess.TimeoutExpired) as ex:
        print(f'FAILED Windows native smoke test: {ex}', file=sys.stderr, flush=True)
        sys.exit(1)
