UNFOLD UV - UI-PRESERVING NATIVE POLYGON EXPORT TEST
===================================================

CONFIRMED OFFLINE CAUSE (on user's test(2).obj)
  Same UPDATED C++ worker and same geometry, different OBJ topology:
  * OBJ with original native polygon faces => 44 seams; upper 16/16, lower 16/16.
  * OBJ triangulated into triangles    => 52 seams; upper 12/16, lower 12/16.

This reproduces your 52-edge preview and incomplete horizontal seam loops.
The two recent GitHub C++/test files cannot fix it when the installed MAXScript
exports only triangles. The MAXScript OBJ EXPORT FUNCTION must preserve native
polygons. Do NOT reset UVW mapping and do NOT change the tool UI.

PACKAGE CONTENTS
  Patch_Current_UnfoldUV_Exporter.py    Python patcher (source preserved)
  native_polygon_exporter.msfrag         Tested exporter from the repository

TO TEST, KEEPING YOUR NEWEST UI EXACTLY AS IS
  1) Keep a backup of your current editable Unfold UV .ms file.
  2) Open a Command Prompt or VS Code terminal with Python available.
  3) From the folder containing these two files, run:
     python Patch_Current_UnfoldUV_Exporter.py "C:\path\to\LATEST_UnfoldUV.ms"
  4) It creates LATEST_UnfoldUV_NATIVE_POLYGON_TEST.ms, leaving the source intact.
     It changes ONLY fn nativeAutoSeamExportOBJ; no UI/widgets/icons/other code.
  5) Run the test .ms from 3ds Max > Scripting > Run Script.
     Use a duplicate of your ChamferBox. Generate > Preview.
     Check for CLOSED horizontal loops BEFORE Apply/Unfold.

NOTE 1: MAXSCRIPT EXPORTER REQUIRES MATCHING GEOMETRY VERTEX INDICES
  If the Unwrap UVW modifier's native polygon indices do not correspond to
  snapshotAsMesh indices, export safely refuses rather than creating wrong seams.
  Test a clean, collapsed editable-poly copy if this occurs.

NOTE 2: CHECK THE EXECUTABLE PATH
  The existing script searches for RotateUV_AutoSeam.exe beside the .ms FIRST,
  then in the userScripts/scripts UnfoldUV folders. A stale EXE near the
  test .ms can override the updated worker. Check your latest worker file.

NOTE 3: SOURCE FORMAT
  This tool patches an editable .ms only. It cannot modify an encrypted .mse.
  It aborts rather than changing an unfamiliar layout; never overwrites input.
  To integrate this into a protected .mse/.mzp later, use your most recent
  editable .ms source, then compile/package that tested version.

GITHUB CHECKLIST - THIS STAGE ONLY
  * src/rounded_box_polygon_paths.h — LEAVE AS CURRENT (if build passed).
  * tests/test_max_style_chamferbox.py — LEAVE AS CURRENT.
  * src/autoseam_worker.cpp — UNCHANGED.
  * .github/workflows/build-windows.yml — UNCHANGED.
  * production UI, icons, existing .mse/.mzp — UNCHANGED.
  * local test .ms source: NEW copy generated; original unchanged.
  * GitHub Actions rerun: NO (no C++ source change).
  * Local EXE replace: NO (if latest worker already installed; verify path).

LIMITATION: The MAXScript patcher was validated structurally against the
repository V4.1 test source and an earlier Unfold_UV.ms. Actual runtime 3ds Max
has not been exercised here. 52/44 results come from real Linux C++ worker
executions on original and triangulated test(2).obj.
