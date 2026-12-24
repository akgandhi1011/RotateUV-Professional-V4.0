# V4.0 regression tests

`fixtures.py` generates canonical triangulated OBJ primitives; the workers
accept `input.obj output.seams` and emit `RUVSEAM 1` in the same format as the
3ds Max Unfold UV integration.

The GitHub workflow executes the existing geometry, topology, curvature,
segment-independence, symmetry, mapping-contract and distortion tests using
a Linux test binary. The quality gate checks a 34-mesh public corpus by default
and can include an opt-in production asset (`RUV_ASSET`).

`quality_gate.py` defaults to **no-regressions mode**: old defects are printed
and compared with `quality_baseline.json`, while new/worsening defects fail.
`--strict` fails on *any* known defect and therefore does not currently pass.
Do not edit the baseline to hide regressions.

`test_v40_windows_smoke.py` is intentionally standard-library-only; it checks
the **actual MSVC-built binary** on Windows: version, output protocol, expected
primitive seam counts, determinism and malformed-input handling.

Do not commit generated `fx/`, `corpus/`, `work/` directories. The private OBJ
used during development is NOT included in this repository.
