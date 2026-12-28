# Unfold UV / RotateUV AutoSeam — closed fillet-loop repair (Option A)

**Status: C++ geometry repair module implemented, compiled and tested offline. Not yet merged into the user's original `src/autoseam_worker.cpp`.** This package is a **worker-source integration kit**, not an installed 3ds Max plugin or production EXE.

## Problem fixed in the offline model

The provided `test(2).obj` has two complete 16-edge geometric perimeter rings, but UV-discontinuity edges from exported `vt` references cover only **11/16** of each. A local graph-cleanup approach that merely inserts the ten missing ring edges produces ten UV islands instead of six.

The new algorithm treats the full structural cut graph together:

1. Detect a **closed, single-component, genus-0** polygon manifold. Skip open, disconnected or non-box-like topology.
2. Determine candidate principal axes from mesh covariance; also check coordinate axes. Rotated meshes are supported in synthetic tests.
3. Find complete polygon-adjacency **perimeter edge cycles** at repeated stations along an axis, without relying on odd/even middle segment indexing.
4. Require two strongly supported but incomplete rings in an identifiable rounded-rectangle profile (four relatively long straight sides).
5. Require **four separated, unbranched, monotone vertical seam paths** already connecting the same two ring levels.
6. Replace the inconsistent ring/partial-path cut graph **as a whole** with two complete rings plus those four existing vertical paths.
7. Accept the edit only if it produces exactly six face-connected islands and zero dangling seam endpoints. Preserve original cuts otherwise. This also makes the operation idempotent.

This is intentionally **conservative** and scoped to the confirmed rounded-box failure. It does **not** attempt to redesign spherical, organic, torus, generic compound-curvature, or completely unsupported fillet cuts. A correct 1-segment chamfer is left alone.

## Test result with the provided model

`tests/test2_user.obj` is a copy of user-provided `test(2).obj` (28 December 2026). Since we do not have a captured **raw EXE seam proposal**, the `tests/test2_uv_cut_reference.seams` fixture is derived from the OBJ's `vt` discontinuities, **not** from the worker's raw `SEAM` output.

| Measure | Before (vt-derived) | After (calculated) |
|---|---:|---:|
| Upper horizontal fillet loop | 11/16 edges | **16/16** |
| Lower horizontal fillet loop | 11/16 edges | **16/16** |
| Total seam edges | 54 | 44 |
| Face-connected UV islands | 6 | 6 |
| Dangling seam endpoints | 2 | 0 |
| Vertical seam paths | 4 (with extra stray cuts) | 4 intact paths (12 edges) |

**Important:** These are calculated seam-edge topology results, not a 3ds Max interactive proof or a guarantee of Native Unfold3D results. To validate the actual worker, run its output through the same filter and compare.

Regression `python tests/run_regression.py <compiled_cli>` also covers *synthetic* rounded boxes with 1, 3, 4, 5, 8, 16 and 32 corner-edge segments, three axis assignments, arbitrary rotation, quad and triangulated input, idempotence, complete-correct layouts, open-mesh and cylindrical negative controls. The synthetic cases deliberately construct incomplete seam graphs; they are not measurements of the current EXE's behavior on those meshes.

## Files

- `src/rounded_box_loop_repair.h`: **new C++17 worker repair code** with `repairSeamFileInPlace()` integration hook.
- `tools/autoseam_loop_repair_cli.cpp`: standalone test runner; takes OBJ + existing `.seams` output and writes repaired `.seams`.
- `tests/test2_user.obj`: user model fixture with UV indices.
- `tests/test2_uv_cut_reference.seams`: UV discontinuities inferred from the OBJ; **not** raw worker output.
- `examples/test2.repaired.seams`: repaired 44-edge proposal for the provided OBJ.
- `tests/generate_regression_meshes.py`, `tests/run_regression.py`: synthetic offline regression tests.
- `tests/regression_results.txt`: recorded offline regression output.
- `CMakeLists.txt`: optional standalone test CLI build (C++17).
- `WORKER_INTEGRATION.md`: minimum single-EXE integration steps and explicit GitHub checklist.

## Offline CLI build and test

Linux or MinGW:

```sh
g++ -std=c++17 -O2 tools/autoseam_loop_repair_cli.cpp -o autoseam_loop_repair_cli
./autoseam_loop_repair_cli tests/test2_user.obj tests/test2_uv_cut_reference.seams fixed.seams
python3 tests/run_regression.py ./autoseam_loop_repair_cli
```

MSVC (Developer Command Prompt):

```cmd
cl /nologo /std:c++17 /EHsc /O2 tools\autoseam_loop_repair_cli.cpp /Fe:autoseam_loop_repair_cli.exe
autoseam_loop_repair_cli.exe tests\test2_user.obj tests\test2_uv_cut_reference.seams fixed.seams
```

To test against the actual existing worker EXE (after exporting the same triangulated OBJ that the worker receives):

```cmd
RotateUV_AutoSeam.exe mesh.obj raw.seams
autoseam_loop_repair_cli.exe mesh.obj raw.seams filtered.seams
```

The user-facing `Generate -> Preview -> Apply -> Unfold` workflow and all Unfold UV UI assets remain untouched in this package. **Do not overwrite your working `.mse`, `.mcr`, MZP or EXE with anything here.**
