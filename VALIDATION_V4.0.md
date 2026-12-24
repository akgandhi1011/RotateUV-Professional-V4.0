# V4.0 validation record — 24 December 2026

This document describes tests **actually executed in the container** on a
Linux/g++ build of the supplied V4.0 source. The Windows MSVC GitHub workflow
has not yet run here; the final Windows artifact requires that external run.

| Check | Actual result |
|---|---|
| g++ -std=c++17 -O2 compilation | PASS |
| `--version` response | `RotateUV_AutoSeam 4.0.0` |
| 10 canonical primitive fixtures | PASS |
| 10 malformed OBJ rejection + negative relative indices | PASS |
| Surface recognition, 50 rounded-box variations | PASS |
| Stage 3 geometry, 80 models (10 resolutions x 8 variants) | PASS |
| Stage 3 A/B on N8 | PASS (old: 1 chart, 44 flips, stretch ~481.73; new: 6 charts, 0 flips, stretch ~1.16) |
| Offline complete-edge correspondence | PASS |
| Offline six-region seam symmetry checks | PASS |
| Curvature-relief regression | PASS |
| Mirrored and collapsed UV evaluator tests | PASS |
| Quality gate on 34 public test meshes | PASS in no-regression mode; 3 known defects remain |
| Same source baseline 3.8.5 vs V4.0 on 44 OBJ meshes | PASS, **byte-identical seam output** |
| Standard-library-only Windows smoke test, run on Linux binary as logic check | PASS |
| MSVC compile + native Windows EXE smoke test on GitHub | **NOT RUN HERE** |
| 3ds Max Unfold3D and MAXScript integration | **NOT RUN HERE** |

## Remaining known defects (offline LSCM)

- `prim_chamfer_box`: overlapping UV triangles are detected by the quality gate.
- `perturbed_N4_a0p04_s2`: 11 local foldovers and reported overlaps.
- `perturbed_N4_a0p08_s3`: 2 local foldovers and reported overlaps.

No solver, C++ seam-planning or MAXScript algorithm change was made to fix
those issues in V4.0; this release consolidates build and regression coverage.
The private production OBJ was not shipped and not retested as part of this ZIP.

## GitHub gating

The workflow first runs the complete Python/LSCM quality suite using a Linux
binary. Only if it passes does it transfer clean C++ source to the Windows
runner, compile with MSVC and run the native Windows smoke test. The user should
consider the V4.0 binary ready for 3ds Max A/B testing only after **both**
GitHub Actions jobs succeed.
