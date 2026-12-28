# RotateUV AutoSeam V4.0.3 Option A — Native Fillet Loops

**Status: development / 3ds Max test candidate.** Based on V4.0.2. The
MAXScript-to-worker `RUVSEAM 1` format is unchanged. No mesh vertices or faces
are created or modified. `Unfold_UV_V401_Native_Polygons_TEST.ms` remains the
correct isolated test interface. The production encrypted MSE is unchanged.

## Why this correction is different

Previous C++ Dijkstra routes sometimes switched between axial fillet-ring
levels at ChamferBox corners, especially at 8/10/16/32 segments. The output
was still six topological disks and passed old tests; nevertheless the
artist-visible seam loop zigzagged, with extra selectable-edge segments.
This is not fixed by increasing dihedral thresholds or by forcing chart count.

**Option A: only existing polygon boundaries.** The worker now attempts to:

1. Detect the long, straight axial edges and recover the two fillet stations.
2. Detect complete closed native-polygon-edge rings on the two rounded caps.
3. Choose a coherent ring close to 45 degrees through each cap transition.
   Even N has a true middle edge; odd N chooses a deterministic adjacent
   native ring without modifying or subdividing the model.
4. Connect the cap rings using four single-column, strictly axial-progressing
   paths across the side fillets. A path cannot switch to a neighboring lane
   or take a hidden triangulation diagonal.
5. Validate that EVERY seam edge exists in the source-polygon graph and that
   the result is six connected topological disks.
6. **Preserve the original V4.0.2 result** unless the alternative has fewer
   native seam edges and no increase in total physical seam length. If no
   complete feature loops exist, fall back to the existing planner.

This recognizes a specific extruded rounded-box topology. It is not a general
UV self-intersection optimizer, a fix for pre-existing authored UV splits, or
proof that 3ds Max's Unfold3D output matches its offline LSCM estimates.

## Measured, reproducible offline results

Compiled with Linux g++ C++17 and evaluated on Max-style synthetic rounded
boxes. Every case retained six disk charts; **no hidden quad diagonals**.

| Fillet segments | V4.0.2 cuts | Option A cuts |
|---:|---:|---:|
| 1 | 20 | 20 |
| 2 | 36 | 36 |
| 3 | 44 | 44 |
| 4 | 60 | 60 |
| 5 | 68 | 68 |
| 6 | 84 | 84 |
| 8 | 116 | **108** |
| 10 | 140 | **132** |
| 16 | 212 | **204** |
| 32 | 420 | **396** |

The old worker's N=8 top loop split across **two ring levels**. The updated
worker has **one complete planar loop per cap** across all ten resolutions.
The old worker FAILS the new regression gate at N=8; the new worker passes.
The N=32 normalized physical seam-length drift versus other resolutions
remains below 1.8%. Determinism and rotation/mirror seam-edge identity passed
for N=3/8/16/32. Existing primitive and quality-gate regressions passed.

On the **user's actual 8-, 10- and 16-segment OBJ files**, the proposed seams
changed respectively 116→108, 140→132, 212→204 and the cap-loop axial level
count changed from two levels per cap to one. The same measured behavior is
present in the synthetic corpus. The user's actual 6-segment output stayed
byte-for-byte identical.

**Tradeoff:** Offline two-pin LSCM maximum stretch increased slightly on some
high-segment synthetic meshes (N=16: 1.2251→1.2374; N=32:
1.3057→1.3124), despite shorter, cleaner seams. Mean stretch stayed nearly
unchanged; this is not a measured Max Unfold3D quality result.

The existing *approved N=3 `test2.obj`* retained the earlier V4.0.2
41/44 reference-edge match (**93.2%**, not perfect 100%). This release solves
ring-level hopping; it does not claim to resolve the remaining three
artist-preference junction differences. The private OBJs and seam reference
are **not included** in the public GitHub package.

## Build and installation

The GitHub workflow **Build RotateUV 4.0.3 Option A — Native Fillet Loops**
uses Linux CI validation, safe source staging, Windows MSVC compilation,
Windows smoke test, and artifact upload last. Expected artifact:
`RotateUV-V4.0.3-OptionA-Windows`; binary version:
`RotateUV_AutoSeam 4.0.3-optionA-rc1`.

Use a separate test branch. Download the Windows artifact and copy ONLY
`RotateUV_AutoSeam.exe` and the unchanged
`Unfold_UV_V401_Native_Polygons_TEST.ms` into the SAME isolated test folder.
Launch the MS through **3ds Max → Scripting → Run Script**. Do not replace the
production MSE or EXE yet. Test fresh/duplicate ChamferBoxes with 3, 6, 8, 10,
16 and 32 fillet segments, comparing Analyze → Preview → Apply → Unfold with
V4.0.2. Confirm complete uninterrupted loops, no triangular diagonals, and
that the 6-segment acceptable case remains unchanged.

## Limitations

- Actual Windows MSVC compilation and MaxScript/3ds Max 2026 runtime behavior
  have **not** been verified here. Linux C++ tests are not equivalent.
- The native polygon loop information is essential. If a quad model has already
  been exported as triangles, hidden diagonals cannot be reliably recovered;
  the older triangle path is unchanged and may be unsuitable for parity tests.
- An extruded, ring-structured ChamferBox is recognized with high confidence;
  irregular fillets and non-manifold meshes retain the existing fallback.
- V4.0.2 generic chamfer-box UV overlap and other known defects remain open.

## EXACT GitHub update checklist (from V4.0.2)

**REPLACE**:
- `src/autoseam_worker.cpp` — version label only.
- `src/rounded_box_polygon_paths.h` — new ring-locked native-edge solver and
  transactional comparison to the previous feature path.
- `src/rounded_box_seams.h` — prefer validated native-polygon routing.
- `tests/test_max_style_chamferbox.py` — mandatory planar-loop/continuous-column
  and pose/mirror regression.
- `tests/run_regression.py` — expected version label only.
- `tests/test_stage3_seams.py` — expected version label only.
- `tests/test_consolidated_symmetry.py` — expected version label only.
- `tests/test_v40_windows_smoke.py` — version, N=16 count and actual
  planar-loop check on the compiled MSVC EXE.
- `.github/workflows/build-windows.yml` — matching version/staging/test/
  artifact name and include these release notes.
- `README.md`, `tests/README.md` — concise documentation.

**ADD**: `V403_OPTION_A_README.md` (these notes).

**UNCHANGED**: `src/surface_recognition.h`, geometry fixtures, quality gate,
quality baseline, all original MAXScript source/compiled MSE/MCR files,
icons, and `RUVSEAM 1` protocol.

**GitHub Actions:** RERUN after all files are committed. **Local EXE:**
DO NOT replace production; test the new binary separately and preserve the
existing backup.
