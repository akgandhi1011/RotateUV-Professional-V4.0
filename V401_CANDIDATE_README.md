# RotateUV 4.0.1-rc1 — native-polygon seam mapping candidate

**Status: DEVELOPMENT TEST, NOT APPROVED FOR PRODUCTION**

The previous V4.0 C++ worker produced six valid charts with zero estimated LSCM overlap on the supplied 1/3/6/8/10/16-segment rounded-box OBJs. That did not reproduce the incorrect seam previews observed inside 3ds Max. Consequently, another global seam-algorithm rewrite would be unjustified.

This candidate addresses a **separately reproducible interchange defect**: the MAXScript's `snapshotAsMesh` exports **triangulated faces**, while the Unwrap UVW modifier exposes **original polygons and their UVW edges**. Some worker cuts can follow hidden triangulation diagonals that are not selectable UV edges. In the user's separately supplied `test(1).obj`, **3 of the 53** former cuts had no matching original polygon edge.

## Surgical changes

1. The C++ OBJ reader accepts 3-to-10000-corner polygons and triangulates them internally while keeping the *original polygon-boundary edges* and vertex IDs.
2. Rounded boxes continue using the tested V4.0 region-seam planner if every cut is selectable on the original polygons. **Only when forbidden diagonals occur**, a new complete twelve-curve fillet path network is routed along native polygon edges using area-weighted vertex normals and Dijkstra. Exactly six disk charts are required or the candidate is rejected.
3. Native polygon inputs fail safely rather than emitting cuts on unselectable internal diagonals. **Triangle-only OBJ callers remain byte-identical to V4.0** (aside from the `--version` text).
4. A separate, unencrypted **Unfold UV test script** exports the live Unwrap modifier's actual geometry polygon face loops and uses the already established clear-selection + seam-map coverage safeguards. The existing Unfold UV UI and encrypted MSE are not replaced.

No installer is supplied. The worker's `RUVSEAM 1` output protocol remains unchanged. No third-party runtime has been added.

## Offline measurements

| User OBJ | V4.0 triangle cuts | Candidate native-polygon cuts | Nonselectable native-polygon cuts | Valid charts | Offline LSCM overlap |
|---|---:|---:|---:|---:|---:|
| 1 | 20 | 20 | 0 | 6 disks | 0 |
| 3 (same geometry as 6) | 84 | 84 | 0 | 6 disks | 0 |
| 6 | 84 | 84 | 0 | 6 disks | 0 |
| 8 | 116 | 116 | 0 | 6 disks | 0 |
| 10 | 140 | 140 | 0 | 6 disks | 0 |
| 16 | 212 | 212 | 0 | 6 disks | 0 |
| `test(1).obj` (rounded corner) | 53, with 3 unmappable | **48** | **0** | 6 disks | 0 |

- 30 fully synthetic native-polygon rounded-box cases across exact 1/2/3/4/5/6/8/10/16/32 fillet segments and rotated/mirrored poses: **30/30 passed**.
- Previously successful triangle OBJ output: **byte-for-byte unchanged** in the tests.
- Existing regression suites: primitive regression, 50 surface recognition, 80 seam-routing, symmetry and correspondence passed.
- Offline 34-model quality gate: no new regressions. **Three pre-existing defects remain** (two heavily perturbed meshes, generic one-chart chamfered-box UV overlap).
- **Not tested:** actual 3ds Max/MAXScript interface, Max's Unfold3D, MSVC build. These require the GitHub Actions build and an isolated Max scene test.

### What this does not establish

The old V4.0 C++ worker's seams for the supplied 6-, 8- and 16-segment boxes were already topologically valid and free from overlap under the offline solver, so this candidate **does not change their geometric seam layouts**. It prevents mapping errors when the real Max polygon topology differs from the worker's temporary triangulation. It is not a verified fix for every artist-visible seam-placement preference.

## Test inside 3ds Max 2026

1. Commit the candidate to a **development branch** and run its updated GitHub Actions workflow once.
2. Download the `RotateUV-V4.1-PolygonSafe-Test-Windows` artifact.
3. **Back up** the existing `RotateUV_AutoSeam.exe`, and put the new EXE and `Unfold_UV_V401_Native_Polygons_TEST.ms` in the *same standalone test folder*. A test copy of Unfold UV icons/assets may be needed beside the script. Do not change the encrypted MSE, production MCR or installed icons.
4. Run the editable `.ms` via **Scripting → Run Script**; do not simultaneously launch the original encrypted tool. The MAXScript Listener reports the exact EXE path used.
5. Use a **duplicate scene**: compare Auto Seam → Analyze → Preview (without Apply) for 6, 8 and 16 fillet segments. Then try your `test(1).obj` case. Apply only after preview is complete and no mapping mismatch is reported.
6. If Max reports a snapshot/Unwrap topology mismatch, the operation safely aborts without modifying seams; record the warning.

Do not promote to main/production until the above tests pass. Runtime MaxScript syntax and Unwrap interface behaviour cannot be verified in this Linux build environment.

## GitHub update checklist

See `GITHUB_UPDATE_V401.txt` for exact file paths; this is a code release requiring a **GitHub Actions rerun**, but the **local production EXE should remain unchanged** until validation.
