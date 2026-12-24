#!/usr/bin/env python3
"""Regression: native polygon seam routing on a Max-style rounded box.

The mesh is procedurally generated, not copied from a customer OBJ.  It
intentionally uses angular fillet rings and face-loop ordering like a
ChamferBox; the older barycentric fixtures do not trigger the historical
high-segment rounded-box recognition failure.

Run: python -I tests/test_max_style_chamferbox.py <worker>
"""
import math
import os
from pathlib import Path
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parent))

from chamferbox_maxstyle import write_model
from evaluate import read_obj, read_seams, build_charts, chart_local, chart_topology

SEGMENTS = (1, 2, 3, 4, 5, 6, 8, 10, 16, 32)


def polygon_edges(faces):
    return {tuple(sorted((f[i], f[(i+1) % len(f)])))
            for f in faces for i in range(len(f))}


def run(worker, obj, dst):
    p = subprocess.run([str(worker), str(obj), str(dst), '--diagnose-surfaces'],
                       capture_output=True, text=True, timeout=90)
    if p.returncode or not dst.is_file():
        raise AssertionError(f'{obj.name}: worker failed rc={p.returncode}: {p.stderr[:700]}')
    if 'CLASS ROUNDED_BOX' not in p.stderr:
        raise AssertionError(f'{obj.name}: rounded box misclassified: {p.stderr[:600]}')
    return read_seams(dst)


def main():
    if len(sys.argv) != 2:
        print('Usage: test_max_style_chamferbox.py <worker>', file=sys.stderr)
        return 2
    worker = Path(sys.argv[1]).resolve()
    if not worker.is_file():
        raise AssertionError('Missing worker')
    physical_lengths = []
    with tempfile.TemporaryDirectory(prefix='ruv_maxstyle_') as td:
        td = Path(td)
        for n in SEGMENTS:
            obj = td / f'maxstyle_N{n}.obj'
            verts, faces = write_model(obj, n, decimals=4)
            result = td / f'maxstyle_N{n}.seams'
            seams = run(worker, obj, result)
            non_native = seams - polygon_edges(faces)
            if non_native:
                raise AssertionError(f'N={n}: {len(non_native)} cuts lie on hidden triangulation edges')
            V, F = read_obj(obj)
            charts, start, dsu, _ = build_charts(V, F, seams)
            if len(charts) != 6:
                raise AssertionError(f'N={n}: expected 6 connected UV charts, got {len(charts)}')
            for ch in charts:
                P, tris = chart_local(V, F, ch, start, dsu)
                if chart_topology(P, tris) != (1, 1):
                    raise AssertionError(f'N={n}: cut resulted in non-disk chart')
            from numpy.linalg import norm
            length = sum(norm(V[a-1]-V[b-1]) for a,b in seams)
            physical_lengths.append(length)
            if n in (3, 10, 16):
                second = td / f'maxstyle_N{n}_again.seams'
                run(worker, obj, second)
                if result.read_bytes() != second.read_bytes():
                    raise AssertionError(f'N={n}: non-deterministic seams')
            print(f'PASS Max-style N={n:2}: {len(seams)} selectable edges; '
                  f'6 disk charts; seam length {length:.5f}', flush=True)
        high = physical_lengths[-1]
        max_drift = max(abs(x/high - 1.0) for x in physical_lengths)
        if max_drift > .08:
            raise AssertionError(f'Physical seam length changes too much with tessellation: {max_drift:.3%}')
        print(f'PASS {len(SEGMENTS)} Max-style fillet resolutions; '
              f'max relative physical seam-length drift {max_drift:.2%}')
    return 0


if __name__ == '__main__':
    try:
        sys.exit(main())
    except (AssertionError, OSError, subprocess.TimeoutExpired) as e:
        print(f'FAIL Max-style rounded-box quality gate: {e}', file=sys.stderr)
        sys.exit(1)
