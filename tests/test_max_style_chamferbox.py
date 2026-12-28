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


def assert_complete_native_rings(n, verts, seams):
    """Validate complete, planar cap-edge cycles, not just six disk charts.

    The V4.0.2 regression had valid disks at N=8/10/16/32 but its cap
    loops jumped between axial rings. This test explicitly rejects that
    defect. Synthetic test topology is a rounded-rectangle extrusion along Y.
    """
    from collections import Counter, defaultdict
    ytol = 1.e-7
    top = []
    bot = []
    axial = []
    for a,b in seams:
        ya, yb = verts[a-1][1], verts[b-1][1]
        if abs(ya-yb) <= ytol:
            if (ya+yb)*0.5 > 0: top.append((a,b,0.5*(ya+yb)))
            else: bot.append((a,b,0.5*(ya+yb)))
        else:
            axial.append((a,b))
    expected = 4 * (n+1)
    for side, edges in (('top', top), ('bottom', bot)):
        if len(edges) != expected:
            raise AssertionError(f'N={n}: {side} loop has {len(edges)} edges, expected {expected}')
        levels = {round(y, 6) for _,_,y in edges}
        if len(levels) != 1:
            raise AssertionError(f'N={n}: {side} seam jumps across cap fillet rings: {sorted(levels)}')
        degree = Counter(x for a,b,_ in edges for x in (a,b))
        if any(d != 2 for d in degree.values()) or len(degree) != expected:
            raise AssertionError(f'N={n}: {side} cap ring is not exactly one simple closed loop')
        adj = defaultdict(list)
        for a,b,_ in edges: adj[a].append(b); adj[b].append(a)
        seen = set()
        todo = [edges[0][0]]
        while todo:
            v = todo.pop()
            if v not in seen: seen.add(v); todo.extend(adj[v])
        if len(seen) != expected:
            raise AssertionError(f'N={n}: {side} cap ring is disconnected')
    expected_side = 4 * (2*(n//2)+1)
    if len(axial) != expected_side:
        raise AssertionError(f'N={n}: longitudinal seams contain {len(axial)} edges, '
                             f'expected {expected_side} without switches')
    degrees = Counter(x for a,b in seams for x in (a,b))
    if Counter(degrees.values()) != Counter({2: len(degrees)-8, 3: 8}):
        raise AssertionError(f'N={n}: seam junctions are fragmented: {Counter(degrees.values())}')


def assert_pose_invariant(worker, src, verts, faces, seams):
    """Rotating or mirroring the same n-gon mesh must not change cut IDs."""
    theta = tuple(math.radians(x) for x in (19,37,23))
    def rotate(p):
        x,y,z = p
        ax,ay,az=theta
        y,z=y*math.cos(ax)-z*math.sin(ax), y*math.sin(ax)+z*math.cos(ax)
        x,z=x*math.cos(ay)+z*math.sin(ay), -x*math.sin(ay)+z*math.cos(ay)
        x,y=x*math.cos(az)-y*math.sin(az), x*math.sin(az)+y*math.cos(az)
        return x+11.0,y-7.0,z+23.0
    variations=(('rotated',[rotate(p) for p in verts],faces),
                ('mirrored',[(-x,y,z) for x,y,z in verts],
                 [list(reversed(f)) for f in faces]))
    for label,positions,polygons in variations:
        obj=src.parent/(src.stem+f'_{label}.obj')
        with obj.open('w') as out:
            for xyz in positions:out.write('v '+ ' '.join(f'{a:.11g}' for a in xyz)+'\n')
            for f in polygons:out.write('f '+ ' '.join(map(str,f))+'\n')
        transformed=run(worker,obj,obj.with_suffix('.seams'))
        if transformed!=seams:
            raise AssertionError(f'{src.stem}: {label} changed the seam edge IDs '
                                 f'({len(transformed^seams)} differences)')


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
            assert_complete_native_rings(n, verts, seams)
            if n in (3, 8, 16, 32):
                assert_pose_invariant(worker, obj, verts, faces, seams)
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
        print('PASS Option A: exact cap loops, four continuous native-edge '
              'fillet columns, pose/mirror invariance at N=3/8/16/32')
        print(f'PASS {len(SEGMENTS)} Max-style fillet resolutions; '
              f'max relative physical seam-length drift {max_drift:.2%}')

        # Regression for the artist-reported failure: cross-section extrusion
        # need NOT be the shortest bounding-box dimension.  In this procedural
        # ChamferBox, X is narrower than Y, but Y is still the structural ring
        # direction.  The original shortest-span heuristic placed two complete
        # loops on the wrong X-facing caps and passed the old six-disk test.
        # Odd/even cases both require complete Y-station loops, native edges,
        # four vertical connectors, and rotation/mirror-stable vertex IDs.
        for n in (2, 3, 4, 5, 6, 8, 10, 16, 32):
            obj = td / f'extruded_y_not_shortest_N{n}.obj'
            verts, faces = write_model(obj, n,
                                       core=(0.10, 0.32, 0.90), radius=0.040)
            seam_path = td / f'extruded_y_not_shortest_N{n}.seams'
            seams = run(worker, obj, seam_path)
            assert_complete_native_rings(n, verts, seams)
            if n in (3, 8, 16):
                assert_pose_invariant(worker, obj, verts, faces, seams)
            bad_edges = seams - polygon_edges(faces)
            if bad_edges:
                raise AssertionError(f'Non-shortest-axis N={n}: '
                                     f'{len(bad_edges)} non-native seams')
            V, F = read_obj(obj)
            charts, start, dsu, _ = build_charts(V, F, seams)
            if len(charts) != 6:
                raise AssertionError(f'Non-shortest-axis N={n}: '
                                     f'expected six charts, got {len(charts)}')
            for chart in charts:
                P, triangles = chart_local(V, F, chart, start, dsu)
                if chart_topology(P, triangles) != (1, 1):
                    raise AssertionError(f'Non-shortest-axis N={n}: non-disk chart')
            print(f'PASS extruded-Y, X-shortest N={n:2}: {len(seams)} seams, '
                  'two complete Y loops, four connected paths, six disk charts',
                  flush=True)
    return 0


if __name__ == '__main__':
    try:
        sys.exit(main())
    except (AssertionError, OSError, subprocess.TimeoutExpired) as e:
        print(f'FAIL Max-style rounded-box quality gate: {e}', file=sys.stderr)
        sys.exit(1)
