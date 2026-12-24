# RotateUV AutoSeam V4.0.2-rc1 — Segment-consistency test candidate

Status: **development candidate**, not a production-approved 3ds Max release.

This release makes two targeted changes to the V4.0.1 polygon-safe worker:

1. **Consistent fillet-junction columns on original polygon topology**
   (`src/rounded_box_polygon_paths.h`). The previous worker chose corner junctions
   independently on the two opposite rings of a rounded box. On certain
   triangulations these differed by one fillet lane, forcing a zigzag detour.
   The update pairs opposite junctions by their 3D transverse coordinates,
   reroutes along selectable original polygon edges, and accepts a new network
   **only if** it preserves six valid disk charts, reduces seam-edge count,
   and does not increase physical seam length. The old candidate is retained
   as a transactional fallback. There are no mesh-ID- or segment-count-specific
   seam rules.

2. **Recognition of a connected fillet despite fragmented normal labels**
   (`src/surface_recognition.h`). A high-segment rounded box can classify into
   more than twelve *face-normal tag components* despite having twelve
   geometric fillet bands. The old exact-equality requirement forced some
   N=10/16/32 meshes into a sphere fallback that emitted nonselectable
   triangulation diagonals. The new recognition allows extra tag components,
   but still requires six planar cores, twelve semantic bands, eight corners,
   and the downstream six-disk topology gate before accepting the special path.

## Reproducible findings (Linux g++17, offline)

The uploaded `test2.obj` and its approved 44-edge seam reference were used
**privately for comparison**; neither is included in this repository.

| Measure | 4.0.1 worker | 4.0.2 candidate | Approved reference |
|---|---:|---:|---:|
| Proposed native-polygon seam edges | 48 | **44** | 44 |
| Exact matching reference edges | 38 | **41** | 44 |
| Reference-edge F1 | 82.6% | **93.2%** | 100% |
| Total 3D seam length, same OBJ units | 13.77005 | **13.64079** | 13.64084 |
| UV charts / non-disk charts | 6 / 0 | **6 / 0** | 6 / 0 |
| Offline LSCM maximum stretch | 1.20751 | **1.20751** | 1.20751 |
| Offline LSCM flipped triangles | 0 | **0** | 0 |

*The candidate does not yet match every chosen reference edge: 3 desired
edges differ. This is a real improvement, not a claim of exact parity.*

For a separate **procedurally generated** ChamferBox-like native-polygon
corpus (not proprietary), exact fillet resolutions 1, 2, 3, 4, 5, 6, 8, 10,
16 and 32 all generated six connected disk UV charts with selectable edges.
The old worker failed on N=10/16/32 with a `Native polygon topology
conflict` and exit code 9; the new worker passed the same cases. Physical
seam length varied by at most 2.51% relative to the N=32 reference.

Historical triangle-only OBJ seam results are preserved. Runtime geometry
and MaxScript mapping tests inside 3ds Max 2026 are **not** verified here.

## Important MAXScript distinction

The EXE outputs the **proposed geometric seam cuts** (`RUVSEAM 1`). Applying
those cuts replaces Peel/Pelt seam selections but **does not automatically
weld or reset existing UV topology**. UV-border edges in an OBJ exported
*after* Unfold can therefore differ from the EXE proposal. For a valid A/B
comparison, use a duplicate scene, a fresh Unwrap UVW mapping, and the
V4.0.1 native-polygon test script that accompanies the build. Do not overwrite
an existing authored UV map.

## Known limitations

- Specific older OBJ models already recognized as rounded boxes may produce
  unchanged proposals. This change addresses demonstrable geometric detours
  and missed recognition; it is not a universal UV quality optimizer.
- A known generic chamfer-box overlap and certain stressed/perturbed asset
  cases remain in the quality-gate baseline; no baseline defects were waived.
- Actual 3ds Max Unfold3D solver output and Windows MSVC binary build require
  GitHub Actions and live Max validation. Do not replace the working EXE yet.

## GitHub update — one commit

REPLACE:
- `src/autoseam_worker.cpp` (version label only)
- `src/rounded_box_polygon_paths.h` (paired-column routing)
- `src/surface_recognition.h` (fragmented fillet normal-label recognition)
- `tests/test_stage3_seams.py` (expected version label only)
- `tests/test_consolidated_symmetry.py` (expected version label only)
- `tests/run_regression.py` (expected version label only)
- `tests/test_v40_windows_smoke.py` (version + high-N native test)
- `tests/test_native_polygon_contract.py` (prior isolated-Python import correction, included for reliable CI)
- `.github/workflows/build-windows.yml` (new test, version, packaging)
- `README.md` (V4.0.2 candidate notice)

ADD:
- `tests/chamferbox_maxstyle.py` (procedural Max-style geometry fixture)
- `tests/test_max_style_chamferbox.py` (ten-resolution regression)
- `V402_RELEASE_NOTES.md` (this document)

UNCHANGED: other C++ and MAXScript files, existing `.mse`/`.mcr`, textures,
icons and user assets. The included `tests/test_native_polygon_contract.py`
contains the previously supplied `python -I` import correction; if that exact
fix is already in GitHub this file will be identical.

GitHub Actions: **RUN** after the files are committed.
Expected artifact: `RotateUV-V4.0.2-Seam-Consistency-Windows`.
Local EXE: **KEEP OLD EXE**, evaluate candidate in a separate test directory.
