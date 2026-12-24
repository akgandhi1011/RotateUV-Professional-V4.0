/*
    Unfold UV V5.6 (Progressive / Multi-Stitch test)
    Category : Unfold UV
    Created by: akg_ai
    Pro rebuild based on UV_RotateTool.ms

    Main changes:
    - Safer local state / no leaked working globals
    - Reliable capture reset in Auto and Manual modes
    - Single undo transaction per command
    - Restores captured UV edge selection after operations
    - Auto-detects an Unwrap UVW modifier on a single selected object
    - Validates captured modifier / object state before use
    - Angle Snap is safely suspended/restored on 3ds Max 2026+
    - No blind Angle Snap toggle on older versions
    - Independent island rotation
    - Automatic rotation centers: island center for Auto, edge center for Manual
    - Single native Professional Minimal-Seam planner; no competing legacy seam engine
    - Apply replaces the Peel/Pelt seam set directly without resetting UVWs
    - Unfold3D uses explicit Peel seams; no seam = no destructive solve
    - Pro quad-grid Straighten UV / Straighten Shell
    - Rotation presets and custom angle
    - Auto compact-fit Horizontal / Vertical orientation using true UV connected components
    - Manual selected-edge Horizontal / Vertical orientation
    - Bottom / Top / Left / Right shell-bound alignment
    - Max-style Arrange Elements UI using native EditUVW icons
    - Horizontal row / Vertical column UV island arrangement
    - Compact Block H with dedicated horizontal-compaction icon plus native 3ds Max Pack Together on the V button
    - One-click Rescale Elements using Unwrap UVW RescaleCluster
    - Exact bounding-box spacing in UV units; preserves scale unless Rescale is enabled
    - Status feedback and compact Help
*/

global RotateUV_Open
global RotateUV_SourceDir
global RotateUV_MakeTopMost
global rol_UnfoldUV_Stitch
global UnfoldUV_V51_NativeStitch
global UnfoldUV_V51_StitchDialog
-- V5.6 Stitch additions: these functions do not modify the existing UV algorithms.
global UnfoldUV_V56_Progressive
global UnfoldUV_V56_MultiStitch
global UnfoldUV_V56_Preview

try
(
    local rotateUVSourceFile = getSourceFileName()
    RotateUV_SourceDir = if rotateUVSourceFile != undefined and rotateUVSourceFile != "" then getFilenamePath rotateUVSourceFile else ""
)
catch(RotateUV_SourceDir = "")

-- Apply topmost once on opening, never in a repeating timer.
-- IMPORTANT: Only change a window actually titled "Unfold UV".
-- Do not elevate the 3ds Max main window or a CUI docking host.
-- This avoids periodic Z-order changes while dragging geometry or UVs.
fn RotateUV_MakeTopMost ro =
(
    try
    (
        local h = ro.hwnd
        if h != 0 do
        (
            local isFloating = true
            try
            (
                if ro.dialogBar do isFloating = ((cui.getDockState ro) == #cui_floatable)
            )
            catch(isFloating = true)

            if isFloating do
            (
                local py =
                    "import ctypes\n" +
                    "from ctypes import wintypes\n" +
                    "u = ctypes.windll.user32\n" +
                    "u.GetParent.argtypes = [wintypes.HWND]\n" +
                    "u.GetParent.restype = wintypes.HWND\n" +
                    "u.GetWindowTextW.argtypes = [wintypes.HWND, wintypes.LPWSTR, ctypes.c_int]\n" +
                    "u.GetWindowTextW.restype = ctypes.c_int\n" +
                    "u.SetWindowPos.argtypes = [wintypes.HWND, wintypes.HWND, ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_int, wintypes.UINT]\n" +
                    "u.SetWindowPos.restype = wintypes.BOOL\n" +
                    "h = " + (h as string) + "\n" +
                    "max_h = " + ((windows.getMAXHWND()) as string) + "\n" +
                    "chosen = 0\n" +
                    "candidate = h\n" +
                    "for _ in range(12):\n" +
                    "    if not candidate or candidate == max_h: break\n" +
                    "    title = ctypes.create_unicode_buffer(256)\n" +
                    "    u.GetWindowTextW(wintypes.HWND(candidate), title, 256)\n" +
                    "    if title.value.strip() == 'Unfold UV': chosen = candidate\n" +
                    "    parent = u.GetParent(wintypes.HWND(candidate))\n" +
                    "    if not parent or parent == candidate: break\n" +
                    "    candidate = parent\n" +
                    "if chosen and chosen != max_h:\n" +
                    "    u.SetWindowPos(wintypes.HWND(chosen), wintypes.HWND(-1), 0, 0, 0, 0, 0x0213)\n"
                python.Execute py throwOnError:false clearUndoBuffer:false
            )
        )
    )
    catch()
)


-- V5.1 optional Stitch panel: native Unwrap UVW operations only.
-- Does not alter existing Auto Seam, Rotate, Align, Pack or Unfold code.
fn UnfoldUV_V51_FindAsset assetName =
(
    local found = ""
    local dirs = #()
    if RotateUV_SourceDir != undefined and RotateUV_SourceDir != "" do append dirs RotateUV_SourceDir
    try(append dirs ((getDir #userScripts) + "\\UnfoldUV\\"))catch()
    try(append dirs ((getDir #scripts) + "\\UnfoldUV\\"))catch()
    for dirPath in dirs while found == "" do
    (
        local candidate = dirPath + assetName
        if doesFileExist candidate do found = candidate
    )
    found
)

fn UnfoldUV_V51_Report txt =
(
    try(rol_UnfoldUV_Stitch.lbl_stitchStatus.text = txt)catch()
    try(rol_RotateUV.lbl_status.text = txt)catch()
)

fn UnfoldUV_V51_GetActiveUnwrap =
(
    local found = undefined
    local modObj = undefined
    try(modObj = modPanel.getCurrentObject())catch()
    if modObj != undefined and classOf modObj == Unwrap_UVW then
        found = modObj
    else if selection.count == 1 then
    (
        for m in selection[1].modifiers while found == undefined do
            if classOf m == Unwrap_UVW do found = m
        if found != undefined do
        (
            try(max modify mode)catch()
            try(modPanel.setCurrentObject found)catch()
        )
    )
    found
)

fn UnfoldUV_V51_HasStitchSelection uvMod =
(
    local mode = 0
    local n = 0
    try(mode = uvMod.getTVSubObjectMode())catch(mode = 0)
    case mode of
    (
        1: try(n = (uvMod.getSelectedVertices() as array).count)catch(n = 0)
        2: try(n = (uvMod.getSelectedEdges() as array).count)catch(n = 0)
        default: n = 0
    )
    n > 0
)

fn UnfoldUV_V51_NativeStitch align bias labelText =
(
    local uvMod = UnfoldUV_V51_GetActiveUnwrap()
    if uvMod == undefined then
    (
        UnfoldUV_V51_Report "Stitch: select an object with Unwrap UVW."
        return false
    )
    if not (UnfoldUV_V51_HasStitchSelection uvMod) then
    (
        UnfoldUV_V51_Report "Select UV border edges or vertices first."
        return false
    )

    local ok = false
    local clampedBias = bias as float
    if clampedBias < 0.0 do clampedBias = 0.0
    if clampedBias > 1.0 do clampedBias = 1.0
    undo "Unfold UV - Stitch" on
    (
        try
        (
            uvMod.stitchVerts align clampedBias
            ok = true
        )
        catch
        (
            format "Unfold UV Stitch failed: %\n" (getCurrentException())
            ok = false
        )
    )
    if ok then
    (
        try(uvMod.updateMap())catch()
        try(uvMod.invalidateView())catch()
        try(redrawViews())catch()
        UnfoldUV_V51_Report ("Stitch " + labelText + " applied.")
    )
    else UnfoldUV_V51_Report "Native Stitch failed; check Listener."
    ok
)

fn UnfoldUV_V51_StitchDialog =
(
    local uvMod = UnfoldUV_V51_GetActiveUnwrap()
    if uvMod == undefined then
    (
        UnfoldUV_V51_Report "Stitch: no Unwrap UVW modifier."
        return false
    )
    if not (UnfoldUV_V51_HasStitchSelection uvMod) then
    (
        UnfoldUV_V51_Report "Select UV border edges or vertices first."
        return false
    )
    local ok = false
    try
    (
        uvMod.stitchVertsDialog()
        ok = true
    )
    catch
    (
        format "Unfold UV Stitch dialog error: %\n" (getCurrentException())
    )
    if ok then UnfoldUV_V51_Report "Native Stitch settings opened."
    else UnfoldUV_V51_Report "Could not open native Stitch dialog."
    ok
)

-- V5.6: One-boundary-at-a-time progressive stitch and bounded multi-stitch.
-- Built from actual geometry-edge adjacency and UV-edge connected components.
-- Non-manifold geometry edges are skipped. No timer, focus changes, or auto-start.
-- Native stitchVerts performs the actual join; only selected matching boundary
-- UV vertices are exposed to it. Every batch has a strict step limit.
fn UnfoldUV_V56_CompareEdge a b =
(
    if a[1] < b[1] then -1 else
    if a[1] > b[1] then 1 else
    if a[2] < b[2] then -1 else
    if a[2] > b[2] then 1 else 0
)

fn UnfoldUV_V56_ReadTopology uvMod =
(
    local nf = 0
    try(nf = uvMod.numberPolygons())catch(nf = 0)
    if nf < 1 then return undefined

    local geomEdges = #()
    local uvEdges = #()
    local faceAdj = for i = 1 to nf collect #{}
    local faceIds = #()
    faceIds.count = nf

    for f = 1 to nf do
    (
        local nPts = 0
        try(nPts = uvMod.numberPointsInFace f)catch(nPts = 0)
        if nPts > 1 do
        (
            local geoV = #()
            local uvV = #()
            for k = 1 to nPts do
            (
                local g = 0
                local t = 0
                try(g = uvMod.getVertexGeomIndexFromFace f k)catch(g = 0)
                try(t = uvMod.getVertexIndexFromFace f k)catch(t = 0)
                append geoV g
                append uvV t
            )
            for k = 1 to nPts do
            (
                local k2 = if k == nPts then 1 else k + 1
                local a = geoV[k]
                local b = geoV[k2]
                local u = uvV[k]
                local v = uvV[k2]
                if a > 0 and b > 0 and a != b and u > 0 and v > 0 and u != v do
                (
                    append geomEdges #(amin a b, amax a b, f, u, v)
                    append uvEdges #(amin u v, amax u v, f)
                )
            )
        )
    )

    if uvEdges.count < 1 then return undefined
    qsort uvEdges UnfoldUV_V56_CompareEdge
    local i = 1
    while i <= uvEdges.count do
    (
        local j = i + 1
        while j <= uvEdges.count and uvEdges[j][1] == uvEdges[i][1] and uvEdges[j][2] == uvEdges[i][2] do j += 1
        if (j-i) > 1 do
        (
            local firstFace = uvEdges[i][3]
            for k = i+1 to j-1 do
            (
                local otherFace = uvEdges[k][3]
                if otherFace != firstFace do
                (
                    faceAdj[firstFace][otherFace] = true
                    faceAdj[otherFace][firstFace] = true
                )
            )
        )
        i = j
    )

    local components = #()
    for startFace = 1 to nf do
    (
        if faceIds[startFace] == undefined do
        (
            local nextID = components.count + 1
            local faces = #{}
            local queue = #(startFace)
            local q = 1
            faceIds[startFace] = nextID
            while q <= queue.count do
            (
                local f = queue[q]
                q += 1
                faces[f] = true
                for n in faceAdj[f] do
                (
                    if faceIds[n] == undefined do
                    (
                        faceIds[n] = nextID
                        append queue n
                    )
                )
            )
            append components faces
        )
    )
    qsort geomEdges UnfoldUV_V56_CompareEdge
    #(faceIds, components, geomEdges)
)

-- Returns the first safe shared geometry edge connecting a seed UV island to
-- a different UV island. The two geometry faces must be the ONLY edge owners.
fn UnfoldUV_V56_FindNext topo seedFaces allowedFaces =
(
    if topo == undefined then return undefined
    local ids = topo[1]
    local edges = topo[3]
    local seedComponents = #{}
    for f in seedFaces do
    (
        if f >= 1 and f <= ids.count and ids[f] != undefined do
            seedComponents[ids[f]] = true
    )
    if seedComponents.isEmpty then return undefined

    local i = 1
    while i <= edges.count do
    (
        local j = i + 1
        while j <= edges.count and edges[j][1] == edges[i][1] and edges[j][2] == edges[i][2] do j += 1
        if j - i == 2 do
        (
            local a = edges[i]
            local b = edges[i+1]
            local ca = ids[a[3]]
            local cb = ids[b[3]]
            if ca != cb do
            (
                local aSeed = seedComponents[ca]
                local bSeed = seedComponents[cb]
                if aSeed != bSeed do
                (
                    local otherFace = if aSeed then b[3] else a[3]
                    if allowedFaces == undefined or allowedFaces[otherFace] then
                        return #(a, b)
                )
            )
        )
        i = j
    )
    undefined
)

-- Nearby means original shell plus all shells immediately bordering it,
-- before any stitches are performed. Connected means unrestricted growth.
fn UnfoldUV_V56_NearbyAllowed topo seedFaces =
(
    if topo == undefined then return #{}
    local ids = topo[1]
    local comps = topo[2]
    local edges = topo[3]
    local seedIDs = #{}
    for f in seedFaces do
    (
        if f >= 1 and f <= ids.count and ids[f] != undefined do
            seedIDs[ids[f]] = true
    )
    local allowIDs = copy seedIDs
    local i = 1
    while i <= edges.count do
    (
        local j = i+1
        while j <= edges.count and edges[j][1] == edges[i][1] and edges[j][2] == edges[i][2] do j += 1
        if j - i == 2 do
        (
            local aID = ids[edges[i][3]]
            local bID = ids[edges[i+1][3]]
            if aID != bID do
            (
                if seedIDs[aID] do allowIDs[bID] = true
                if seedIDs[bID] do allowIDs[aID] = true
            )
        )
        i = j
    )
    local allowedFaces = #{}
    for id in allowIDs do allowedFaces += comps[id]
    allowedFaces
)

fn UnfoldUV_V56_GetSeed uvMod =
(
    local mode = 0
    try(mode = uvMod.getTVSubObjectMode())catch()
    if mode != 3 then return #{}
    local selected = #{}
    try(selected = copy (uvMod.getSelectedFaces()))catch()
    selected
)

-- One actual native stitch. Returns true only if the UV topology now joins
-- the two candidate faces. The calling function manages Undo + selection.
fn UnfoldUV_V56_JoinPair uvMod pair align bias =
(
    if pair == undefined then return false
    local a = pair[1]
    local b = pair[2]
    local verts = #{}
    for t in #(a[4],a[5],b[4],b[5]) do if t > 0 do verts[t] = true
    if verts.numberSet < 2 then return false

    local ok = false
    try
    (
        uvMod.setTVSubObjectMode 1
        uvMod.selectVertices verts
        uvMod.stitchVerts align bias
        local nowTopo = UnfoldUV_V56_ReadTopology uvMod
        if nowTopo != undefined then
        (
            local ids = nowTopo[1]
            if a[3] <= ids.count and b[3] <= ids.count do
                ok = (ids[a[3]] == ids[b[3]])
        )
    )
    catch(format "Unfold UV V5.6 Stitch: %\n" (getCurrentException()))
    ok
)

fn UnfoldUV_V56_Preview connectedScope =
(
    local uvMod = UnfoldUV_V51_GetActiveUnwrap()
    if uvMod == undefined then
    (
        UnfoldUV_V51_Report "Stitch: select an object with Unwrap UVW."
        return false
    )
    local seed = UnfoldUV_V56_GetSeed uvMod
    if seed.isEmpty then
    (
        UnfoldUV_V51_Report "Select a UV face in the UV Editor first."
        return false
    )
    local topo = UnfoldUV_V56_ReadTopology uvMod
    if topo == undefined then return false
    local allowed = if connectedScope then undefined else (UnfoldUV_V56_NearbyAllowed topo seed)
    local nextPair = UnfoldUV_V56_FindNext topo seed allowed
    if nextPair == undefined then
        UnfoldUV_V51_Report "Preview: no eligible adjacent UV shell found."
    else
        UnfoldUV_V51_Report ("Preview: first join across mesh edge " + (nextPair[1][1] as string) + "-" + (nextPair[1][2] as string) + ".")
    (nextPair != undefined)
)

fn UnfoldUV_V56_Progressive align bias =
(
    local uvMod = UnfoldUV_V51_GetActiveUnwrap()
    if uvMod == undefined then
    (
        UnfoldUV_V51_Report "Stitch: select an object with Unwrap UVW."
        return false
    )
    local seed = UnfoldUV_V56_GetSeed uvMod
    if seed.isEmpty then
    (
        -- Retain the old native Stitch behaviour for manually selected
        -- border edges or vertices (V5.5 functionality).
        if UnfoldUV_V51_HasStitchSelection uvMod then
            return (UnfoldUV_V51_NativeStitch align bias "manual")
        UnfoldUV_V51_Report "Select a UV face (or UV border edges)."
        return false
    )
    local topo = UnfoldUV_V56_ReadTopology uvMod
    local pair = UnfoldUV_V56_FindNext topo seed undefined
    if pair == undefined then
    (
        UnfoldUV_V51_Report "Progressive: no adjacent shell remains."
        return false
    )
    local selectionSaved = UnfoldUV_V52_SaveSelection uvMod
    local done = false
    undo "Unfold UV - Progressive Stitch" on
    (
        done = UnfoldUV_V56_JoinPair uvMod pair align bias
        UnfoldUV_V52_RestoreSelection uvMod selectionSaved
    )
    try(uvMod.updateMap())catch()
    try(uvMod.invalidateView())catch()
    try(redrawViews())catch()
    if done then UnfoldUV_V51_Report "Progressive: joined next adjacent UV shell."
    else UnfoldUV_V51_Report "Progressive: native stitch did not join this seam; Undo if it moved UVs."
    done
)

fn UnfoldUV_V56_MultiStitch align bias connectedScope maxJoins confirmFirst =
(
    local uvMod = UnfoldUV_V51_GetActiveUnwrap()
    if uvMod == undefined then
    (
        UnfoldUV_V51_Report "Multi-Stitch: no Unwrap UVW modifier."
        return false
    )
    local seed = UnfoldUV_V56_GetSeed uvMod
    if seed.isEmpty then
    (
        UnfoldUV_V51_Report "Multi-Stitch: select UV face(s) first."
        return false
    )
    local topo = UnfoldUV_V56_ReadTopology uvMod
    if topo == undefined then return false
    local allowed = if connectedScope then undefined else (UnfoldUV_V56_NearbyAllowed topo seed)
    local candidate = UnfoldUV_V56_FindNext topo seed allowed
    if candidate == undefined then
    (
        UnfoldUV_V51_Report "Multi-Stitch: no eligible adjacent shells."
        return false
    )
    local cap = amax 1 (amin 100 maxJoins)
    if confirmFirst do
    (
        local msg = ("Multi-Stitch will join up to " + (cap as string) + " adjacent shells in ONE Undo step.\n\nScope: " + (if connectedScope then "All Connected" else "Direct Neighbors") + ".\nContinue?")
        if not (queryBox msg title:"Unfold UV - Multi-Stitch") then return false
    )
    local saved = UnfoldUV_V52_SaveSelection uvMod
    local joined = 0
    local failed = false
    undo "Unfold UV - Multi-Stitch" on
    (
        while joined < cap and candidate != undefined and not failed do
        (
            local didJoin = UnfoldUV_V56_JoinPair uvMod candidate align bias
            if didJoin then
            (
                joined += 1
                topo = UnfoldUV_V56_ReadTopology uvMod
                candidate = UnfoldUV_V56_FindNext topo seed allowed
            )
            else failed = true
        )
        UnfoldUV_V52_RestoreSelection uvMod saved
    )
    try(uvMod.updateMap())catch()
    try(uvMod.invalidateView())catch()
    try(redrawViews())catch()
    if joined > 0 then
        UnfoldUV_V51_Report ("Multi-Stitch: joined " + (joined as string) + " shell(s) in one Undo step.")
    else
        UnfoldUV_V51_Report "Multi-Stitch: no joins completed; inspect/Undo if UVs moved."
    (joined > 0)
)

-- V5.2 Pixel / Texel Density: isolated native Unwrap UVW functions.
-- Formula: px per physical unit = sqrt(UV area / geometry area) *
-- sqrt(texture width * texture height) * system-units-per-physical-unit.
-- No packing, geometry modification or background callbacks.
global rol_UnfoldUV_Density

fn UnfoldUV_V52_DensityReport messageText =
(
    try(rol_UnfoldUV_Density.lbl_densityStatus.text = messageText)catch()
    try(rol_RotateUV.lbl_status.text = messageText)catch()
)

fn UnfoldUV_V52_SaveSelection uvMod =
(
    local mode = 0
    local verts = #{}
    local edges = #{}
    local faces = #{}
    try(mode = uvMod.getTVSubObjectMode())catch()
    try(verts = copy (uvMod.getSelectedVertices()))catch()
    try(edges = copy (uvMod.getSelectedEdges()))catch()
    try(faces = copy (uvMod.getSelectedFaces()))catch()
    #(mode,verts,edges,faces)
)

fn UnfoldUV_V52_RestoreSelection uvMod saved =
(
    if saved == undefined or saved.count < 4 then return false
    local ok = true
    try
    (
        uvMod.setTVSubObjectMode 1
        uvMod.selectVertices saved[2]
        uvMod.setTVSubObjectMode 2
        uvMod.selectEdges saved[3]
        uvMod.setTVSubObjectMode 3
        uvMod.selectFaces saved[4]
        if saved[1] >= 0 and saved[1] <= 3 do uvMod.setTVSubObjectMode saved[1]
    )
    catch(ok = false)
    ok
)

fn UnfoldUV_V52_ActiveFaceSelection uvMod saved =
(
    local faces = #{}
    case saved[1] of
    (
        1:
        (
            if not saved[2].isEmpty do
            (
                uvMod.setTVSubObjectMode 3
                uvMod.selectFaces #{}
                uvMod.setTVSubObjectMode 1
                uvMod.selectVertices saved[2]
                uvMod.vertToFaceSelect()
                faces = copy (uvMod.getSelectedFaces())
            )
        )
        2:
        (
            if not saved[3].isEmpty do
            (
                uvMod.setTVSubObjectMode 3
                uvMod.selectFaces #{}
                uvMod.setTVSubObjectMode 2
                uvMod.selectEdges saved[3]
                uvMod.edgeToFaceSelect()
                faces = copy (uvMod.getSelectedFaces())
            )
        )
        3: faces = copy saved[4]
    )
    faces
)

-- Returns a record per selected complete UV shell:
-- #(faceBitArray, vertexBitArray, UVarea, geomArea).
-- The original selections/mode are restored before returning.
fn UnfoldUV_V52_CollectShells uvMod =
(
    local saved = UnfoldUV_V52_SaveSelection uvMod
    local shells = #()
    local ok = true
    try
    (
        local seeds = UnfoldUV_V52_ActiveFaceSelection uvMod saved
        if seeds != undefined and not seeds.isEmpty do
        (
            local visited = #{}
            for faceID in seeds do
            (
                if not visited[faceID] do
                (
                    uvMod.setTVSubObjectMode 3
                    uvMod.selectFaces #{faceID}
                    uvMod.selectElement()
                    local faceSet = copy (uvMod.getSelectedFaces())
                    if faceSet.isEmpty do faceSet = #{faceID}
                    visited += faceSet

                    uvMod.setTVSubObjectMode 1
                    uvMod.selectVertices #{}
                    uvMod.setTVSubObjectMode 3
                    uvMod.selectFaces faceSet
                    uvMod.faceToVertSelect()
                    local vertSet = copy (uvMod.getSelectedVertices())

                    local areaU = 0.0
                    local areaG = 0.0
                    local left = 0.0
                    local top = 0.0
                    local wd = 0.0
                    local ht = 0.0
                    uvMod.getArea faceSet &left &top &wd &ht &areaU &areaG
                    if not vertSet.isEmpty and areaU > 0.0000000001 and areaG > 0.0000000001 do
                        append shells #(faceSet, vertSet, areaU, areaG)
                )
            )
        )
    )
    catch
    (
        format "Unfold UV Density selection error: %\n" (getCurrentException())
        ok = false
    )
    UnfoldUV_V52_RestoreSelection uvMod saved
    if ok then shells else undefined
)

fn UnfoldUV_V52_UnitScale unitIndex =
(
    local lengthValue = 0.0
    try(lengthValue = units.decodeValue (if unitIndex == 2 then "1m" else "1cm"))catch(lengthValue = 0.0)
    lengthValue
)

fn UnfoldUV_V52_Measure texWidth texHeight unitIndex =
(
    if selection.count != 1 then
    (
        UnfoldUV_V52_DensityReport "Select one object with Unwrap UVW."
        return undefined
    )
    local uvMod = UnfoldUV_V51_GetActiveUnwrap()
    if uvMod == undefined then
    (
        UnfoldUV_V52_DensityReport "Select one object with Unwrap UVW."
        return undefined
    )
    local shells = UnfoldUV_V52_CollectShells uvMod
    if shells == undefined then
    (
        UnfoldUV_V52_DensityReport "Cannot read UV shell areas; see Listener."
        return undefined
    )
    if shells.count < 1 then
    (
        UnfoldUV_V52_DensityReport "Select UV shell faces, edges or vertices."
        return undefined
    )
    local scaleForUnit = UnfoldUV_V52_UnitScale unitIndex
    if scaleForUnit <= 0.0 then
    (
        UnfoldUV_V52_DensityReport "Scene system-unit conversion failed."
        return undefined
    )
    local totalUV = 0.0
    local totalGeom = 0.0
    for item in shells do
    (
        totalUV += item[3]
        totalGeom += item[4]
    )
    if totalGeom <= 0.0 then return undefined
    local resultDensity = (sqrt (totalUV / totalGeom)) * (sqrt ((texWidth as float) * (texHeight as float))) * scaleForUnit
    #(resultDensity, shells.count, shells, uvMod, scaleForUnit)
)

fn UnfoldUV_V52_Apply targetDensity texWidth texHeight unitIndex =
(
    if targetDensity <= 0.0 then
    (
        UnfoldUV_V52_DensityReport "Target density must be greater than zero."
        return false
    )
    local info = UnfoldUV_V52_Measure texWidth texHeight unitIndex
    if info == undefined then return false
    local uvMod = info[4]
    local pixelFactor = (sqrt ((texWidth as float) * (texHeight as float))) * info[5]
    local allUsed = #{}
    local plans = #()
    -- Pre-validate before editing any UVs.
    for item in info[3] do
    (
        if not (allUsed * item[2]).isEmpty then
        (
            UnfoldUV_V52_DensityReport "UV shells share vertices; cannot scale safely."
            return false
        )
        allUsed += item[2]
        local currentDensity = (sqrt (item[3] / item[4])) * pixelFactor
        if currentDensity <= 0.00000001 then return false
        local factor = (targetDensity as float) / currentDensity
        if factor < 0.001 or factor > 1000.0 then
        (
            UnfoldUV_V52_DensityReport "Scale factor out of safe range."
            return false
        )
        append plans #(item[2], factor)
    )

    local applied = true
    undo "Unfold UV - Pixel Density" on
    (
        try
        (
            for plan in plans do
            (
                local verts = plan[1]
                local factor = plan[2]
                local pts = #()
                local low = [1e20,1e20,0]
                local high = [-1e20,-1e20,0]
                for vertID in verts do
                (
                    local position = uvMod.getVertexPosition 0 vertID
                    append pts #(vertID, position)
                    low.x = amin low.x position.x
                    low.y = amin low.y position.y
                    high.x = amax high.x position.x
                    high.y = amax high.y position.y
                )
                local centerUV = (low + high) / 2.0
                for entry in pts do
                (
                    local oldP = entry[2]
                    local newP = [centerUV.x + (oldP.x-centerUV.x)*factor, centerUV.y + (oldP.y-centerUV.y)*factor, oldP.z]
                    uvMod.setVertexPosition 0 entry[1] newP
                )
            )
        )
        catch
        (
            format "Unfold UV Pixel Density Apply failed: %\n" (getCurrentException())
            applied = false
        )
    )
    if applied then
    (
        try(uvMod.updateMap())catch()
        try(uvMod.invalidateView())catch()
        try(redrawViews())catch()
        UnfoldUV_V52_DensityReport ((plans.count as string) + " shells set to " + (formattedPrint targetDensity format:".3f") + (if unitIndex == 2 then " px/m" else " px/cm") + ".")
    )
    else UnfoldUV_V52_DensityReport "Density apply failed; use Undo if needed."
    applied
)

fn RotateUV_Open =
(
    global rol_RotateUV
    global rol_UnfoldUV_Stitch
    global rol_UnfoldUV_Density
    try(destroyDialog rol_UnfoldUV_Stitch)catch()
    try(destroyDialog rol_UnfoldUV_Density)catch()

    -- Do not display this tool while 3ds Max loads its startup scripts.
    if ((getMaxscriptStartupState #stdScriptsLoading) or (getMaxscriptStartupState #startupScriptsLoading)) do return false

    -- Dockable CUI dialogs must be unregistered before destroyDialog.
    try(if rol_RotateUV != undefined and rol_RotateUV.dialogBar do cui.UnRegisterDialogBar rol_RotateUV)catch()
    try(destroyDialog rol_RotateUV)catch()

    rollout rol_RotateUV "Unfold UV"
    (
        local uv = undefined
        local capturedNode = undefined
        local capturedEdges = #{}
        local referenceEdges = #()
        local capturedTopologyIslands = #()
        local capturedSelectionData = undefined
        local capturedMode = 1
        local isBusy = false
        local seamSuggestedUVEdges = #{}
        local seamSuggestedGeomPairs = #()
        local seamAnalysisValid = false
        local seamAnalysisNode = undefined
        local seamAnalysisFaceCount = 0
        local seamTargetFaces = #{}
        local seamMapGeomMatches = 0
        local seamMapExpectedTVPairs = 0
        local seamMapFoundTVPairs = 0

        ----------------------------------------------------------------------
        -- UI - Vertical Micro Compact 2-Column Strip (layout only)
        ----------------------------------------------------------------------
        groupBox grp_mode "MODE" pos:[0,0] width:115 height:52
        radioButtons rb_workMode "" labels:#("Auto", "Manual") default:1 columns:2 pos:[1,13] width:84
        checkButton chk_capture "Capture" pos:[20,32] width:72 height:16 highlightColor:(color 55 150 70) tooltip:"Capture the current UV shell scope for repeated rotation commands."
        button btn_help "?" pos:[92,574] width:20 height:16 tooltip:"About / Help"

        groupBox grp_presets "ROTATE" pos:[0,52] width:115 height:104
        button btn_m90 "-90" pos:[26,69] width:30 height:24 tooltip:"Rotate selected UV islands -90 degrees."
        button btn_p90 "+90" pos:[60,69] width:30 height:24 tooltip:"Rotate selected UV islands +90 degrees."
        button btn_m45 "-45" pos:[26,97] width:30 height:24 tooltip:"Rotate selected UV islands -45 degrees."
        button btn_p45 "+45" pos:[60,97] width:30 height:24 tooltip:"Rotate selected UV islands +45 degrees."
        button btn_customAngle "ANG" pos:[26,125] width:30 height:24 tooltip:"Apply custom rotation angle in degrees. Negative rotates in the opposite direction."
        spinner spn_customAngle "" pos:[40,128] width:57 fieldWidth:30 range:[-360.0,360.0,15.0] type:#float scale:1.0 tooltip:"Custom angle in degrees. Enter a value, then click the gold angle icon to rotate."

        groupBox grp_align "ALIGN" pos:[0,158] width:115 height:98
        button btn_alignHoriz "" pos:[26,175] width:30 height:24 tooltip:"Orient Horizontal - Auto finds the most compact horizontal orientation for each target shell. Manual uses the selected reference edge."
        button btn_alignVert "" pos:[60,175] width:30 height:24 tooltip:"Orient Vertical - Auto finds the most compact vertical orientation for each target shell. Manual uses the selected reference edge."
        button btn_alignBottom "B" pos:[26,203] width:30 height:24 tooltip:"Bottom Align - align the bottom bounds of selected UV shells. No UV selection = all shells."
        button btn_alignTop "T" pos:[60,203] width:30 height:24 tooltip:"Top Align - align the top bounds of selected UV shells. No UV selection = all shells."
        button btn_alignLeft "L" pos:[26,231] width:30 height:21 tooltip:"Left Align - align the left bounds of selected UV shells. No UV selection = all shells."
        button btn_alignRight "R" pos:[60,231] width:30 height:21 tooltip:"Right Align - align the right bounds of selected UV shells. No UV selection = all shells."

        groupBox grp_arrange "ARRANGE" pos:[0,258] width:115 height:98
        button btn_arrangeHoriz "" pos:[26,275] width:30 height:24 tooltip:"Horizontal Row - arrange target shells left-to-right."
        button btn_arrangeVert "" pos:[60,275] width:30 height:24 tooltip:"Vertical Column - arrange target shells top-to-bottom."
        button btn_compactH "" pos:[26,303] width:30 height:24 tooltip:"Compact Block H - landscape-biased compact block."
        button btn_compactV "" pos:[60,303] width:30 height:24 tooltip:"Pack Together - native 3ds Max packing without normalization. Uses Rotate, Rescale and Space; selected shells only, or all shells when nothing is selected."
        button btn_rescaleNow "" pos:[26,331] width:30 height:21 tooltip:"Rescale Elements now - normalize relative cluster scale for target shells."
        button btn_pixelDensity "PX" pos:[60,331] width:30 height:21 tooltip:"Pixel Density - measure and apply texel density per selected UV shell (px/cm or px/m)."

        groupBox grp_options "OPTIONS" pos:[0,358] width:115 height:72
        checkbox cb_arrRotate "" pos:[10,375] width:14 height:14 checked:true tooltip:"Compact-orient each target shell before arrangement."
        dotNetControl lbl_optRotate "System.Windows.Forms.Label" pos:[24,373] width:31 height:15
        checkbox cb_arrRescale "" pos:[57,375] width:14 height:14 checked:false tooltip:"Normalize relative cluster scale before arrangement. OFF preserves current texel scale."
        dotNetControl lbl_optRescale "System.Windows.Forms.Label" pos:[71,373] width:35 height:15
        checkbox cb_fillGaps "" pos:[10,394] width:14 height:14 checked:true tooltip:"Compact Block H only: use smaller/thinner shells to fill available free spaces. Native Pack Together uses its own internal gap filling."
        dotNetControl lbl_optFillGaps "System.Windows.Forms.Label" pos:[24,392] width:46 height:15
        spinner spn_spacing "Space:" pos:[-10,411] width:94 fieldWidth:30 range:[0.0,100.0,0.01] type:#float scale:0.001 tooltip:"UV-space gap between arranged shell bounding boxes."

        groupBox grp_unfold "SEAM / UNFOLD" pos:[0,432] width:115 height:126
        button btn_seamAnalyze "" pos:[26,449] width:30 height:24 tooltip:"Generate Professional Auto Seam - one automatic topology-aware Minimal-Seam policy. No profile selection. Proposal only; the mesh is unchanged until Apply."
        button btn_seamPreview "" pos:[60,449] width:30 height:24 tooltip:"Preview Native Auto Seam - selects the proposed internal seam edges on the current Max mesh. Open mesh borders are not proposed."
        button btn_seamApply "" pos:[26,477] width:30 height:24 tooltip:"Apply Native Auto Seam - replaces the existing Peel/Pelt seam set with the analyzed proposal. Existing UV mapping is not reset."
        button btn_unfold "" pos:[60,477] width:30 height:24 tooltip:"Unfold - uses 3ds Max Unfold3D from applied Peel/Pelt seams or existing green Map Seams."
        button btn_optimize "" pos:[26,505] width:30 height:24 tooltip:"Optimize - gentle Unfold3D relaxation. It never creates or changes seams."
        button btn_straightenUV "" pos:[60,505] width:30 height:24 tooltip:"Straighten UV - rectangularize selected quad-grid UV patches. Preserves patch center and 3D-proportional row/column spacing."
        button btn_straightenShell "" pos:[26,533] width:30 height:21 tooltip:"Straighten Shell - promote selection to complete shells and rectangularize each valid quad-grid shell independently."
        button btn_stitchTools "S" pos:[60,533] width:30 height:21 tooltip:"Open or close the native Stitch Tools panel. Select UV border edges/vertices first."

        dotNetControl lbl_status "System.Windows.Forms.Label" pos:[6,562] width:82 height:14
        dotNetControl lbl_credit "System.Windows.Forms.Label" pos:[6,576] width:82 height:13

        ----------------------------------------------------------------------
        -- Helpers
        ----------------------------------------------------------------------
        fn setupBoundAlignIcons =
        (
            local iconFile = ""
            local maskFile = ""
            if RotateUV_SourceDir != undefined and RotateUV_SourceDir != "" do
            (
                iconFile = RotateUV_SourceDir + "RotateUV_AlignBounds.png"
                maskFile = RotateUV_SourceDir + "RotateUV_AlignBounds_Mask.png"
            )

            if iconFile == "" or maskFile == "" or not doesFileExist iconFile or not doesFileExist maskFile do
            (
                local roots = #(
                    (getDir #userScripts),
                    (getDir #scripts),
                    ((getDir #userScripts) + "\\UnfoldUV"),
                    ((getDir #scripts) + "\\UnfoldUV")
                )
                for root in roots while (iconFile == "" or maskFile == "" or not doesFileExist iconFile or not doesFileExist maskFile) do
                (
                    local i = root + "\\RotateUV_AlignBounds.png"
                    local m = root + "\\RotateUV_AlignBounds_Mask.png"
                    if doesFileExist i and doesFileExist m do
                    (
                        iconFile = i
                        maskFile = m
                    )
                )
            )

            if iconFile != "" and maskFile != "" and doesFileExist iconFile and doesFileExist maskFile do
            (
                btn_alignBottom.images = #(iconFile, maskFile, 4, 1, 1, 1, 1, false, false)
                btn_alignTop.images = #(iconFile, maskFile, 4, 2, 2, 2, 2, false, false)
                btn_alignLeft.images = #(iconFile, maskFile, 4, 3, 3, 3, 3, false, false)
                btn_alignRight.images = #(iconFile, maskFile, 4, 4, 4, 4, 4, false, false)
            )
        )

        fn setupCompactHIcon =
        (
            local iconFile = ""
            local maskFile = ""

            if RotateUV_SourceDir != undefined and RotateUV_SourceDir != "" do
            (
                iconFile = RotateUV_SourceDir + "UnfoldUV_CompactH.png"
                maskFile = RotateUV_SourceDir + "UnfoldUV_CompactH_Mask.png"
            )

            if iconFile == "" or maskFile == "" or not doesFileExist iconFile or not doesFileExist maskFile do
            (
                local roots = #(
                    (getDir #userScripts),
                    (getDir #scripts),
                    ((getDir #userScripts) + "\\UnfoldUV"),
                    ((getDir #scripts) + "\\UnfoldUV")
                )
                for root in roots while (iconFile == "" or maskFile == "" or not doesFileExist iconFile or not doesFileExist maskFile) do
                (
                    local i = root + "\\UnfoldUV_CompactH.png"
                    local m = root + "\\UnfoldUV_CompactH_Mask.png"
                    if doesFileExist i and doesFileExist m do
                    (
                        iconFile = i
                        maskFile = m
                    )
                )
            )

            if iconFile != "" and maskFile != "" and doesFileExist iconFile and doesFileExist maskFile do
                btn_compactH.images = #(iconFile, maskFile, 1, 1, 1, 1, 1, false, false)
        )

        -- V5.1 appearance only: original new align/stitch artwork + exact uploaded
        -- Pack Together and Rescale PNGs. Do not change connected commands.
        fn setupV51Icons =
        (
            local iconFile = UnfoldUV_V51_FindAsset "UnfoldUV_V51_Align.png"
            local maskFile = UnfoldUV_V51_FindAsset "UnfoldUV_V51_Align_Mask.png"
            if iconFile != "" and maskFile != "" do
            (
                btn_alignLeft.images   = #(iconFile, maskFile, 4, 1, 1, 1, 1, false, false)
                btn_alignRight.images  = #(iconFile, maskFile, 4, 2, 2, 2, 2, false, false)
                btn_alignTop.images    = #(iconFile, maskFile, 4, 3, 3, 3, 3, false, false)
                btn_alignBottom.images = #(iconFile, maskFile, 4, 4, 4, 4, 4, false, false)
            )
            iconFile = UnfoldUV_V51_FindAsset "UnfoldUV_PackTogether_Original.png"
            maskFile = UnfoldUV_V51_FindAsset "UnfoldUV_PackTogether_Original_Mask.png"
            if iconFile != "" and maskFile != "" do
                btn_compactV.images = #(iconFile, maskFile, 1, 1, 1, 1, 1, false, false)
            iconFile = UnfoldUV_V51_FindAsset "UnfoldUV_Rescale_Original.png"
            maskFile = UnfoldUV_V51_FindAsset "UnfoldUV_Rescale_Original_Mask.png"
            if iconFile != "" and maskFile != "" do
                btn_rescaleNow.images = #(iconFile, maskFile, 1, 1, 1, 1, 1, false, false)
            iconFile = UnfoldUV_V51_FindAsset "UnfoldUV_V51_Stitch.png"
            maskFile = UnfoldUV_V51_FindAsset "UnfoldUV_V51_Stitch_Mask.png"
            if iconFile != "" and maskFile != "" do
                btn_stitchTools.images = #(iconFile, maskFile, 4, 1, 1, 1, 1, false, false)
        )

        -- V5.3 GOLD THEME: visual-only replacement for built-in cyan icon assets.
        -- Tool handlers, icon positions, layout, PX density and underlying algorithms unchanged.
        fn setupGoldThemeIcons =
        (
            local iconFile = UnfoldUV_V51_FindAsset "UnfoldUV_Yellow_Tools.png"
            local maskFile = UnfoldUV_V51_FindAsset "UnfoldUV_Yellow_Tools_Mask.png"
            if iconFile != "" and maskFile != "" do
            (
                btn_alignHoriz.images = #(iconFile, maskFile, 14, 3, 3, 3, 3, false, false)
                btn_alignVert.images = #(iconFile, maskFile, 14, 4, 4, 4, 4, false, false)
                btn_arrangeHoriz.images = #(iconFile, maskFile, 14, 5, 5, 5, 5, false, false)
                btn_arrangeVert.images = #(iconFile, maskFile, 14, 6, 6, 6, 6, false, false)
                btn_pixelDensity.images = #(iconFile, maskFile, 14, 14, 14, 14, 14, false, false)
            )
        )

        -- V5.5: functional seam/unfold icon art (seven 24px frames).
        -- Icons only: all seam/unfold/straighten handlers and solvers remain unchanged.
        fn setupV55SeamUnfoldIcons =
        (
            local iconFile = UnfoldUV_V51_FindAsset "UnfoldUV_V55_SeamUnfold.png"
            local maskFile = UnfoldUV_V51_FindAsset "UnfoldUV_V55_SeamUnfold_Mask.png"
            if iconFile != "" and maskFile != "" do
            (
                btn_seamAnalyze.images = #(iconFile, maskFile, 7, 1, 1, 1, 1, false, false)
                btn_seamPreview.images = #(iconFile, maskFile, 7, 2, 2, 2, 2, false, false)
                btn_seamApply.images = #(iconFile, maskFile, 7, 3, 3, 3, 3, false, false)
                btn_unfold.images = #(iconFile, maskFile, 7, 4, 4, 4, 4, false, false)
                btn_optimize.images = #(iconFile, maskFile, 7, 5, 5, 5, 5, false, false)
                btn_straightenUV.images = #(iconFile, maskFile, 7, 6, 6, 6, 6, false, false)
                btn_straightenShell.images = #(iconFile, maskFile, 7, 7, 7, 7, 7, false, false)
            )
        )

        -- Custom angle symbol: an original gold protractor icon (one 24px frame).
        fn setupV57CustomAngleIcon =
        (
            local iconFile = UnfoldUV_V51_FindAsset "UnfoldUV_V57_CustomAngle.png"
            local maskFile = UnfoldUV_V51_FindAsset "UnfoldUV_V57_CustomAngle_Mask.png"
            if iconFile != "" and maskFile != "" do
                btn_customAngle.images = #(iconFile, maskFile, 1, 1, 1, 1, 1, false, false)
        )

        fn setStatus txt =
        (
            lbl_status.text = txt
        )

        fn clearCapture updateButton:true =
        (
            capturedNode = undefined
            capturedEdges = #{}
            referenceEdges = #()
            capturedTopologyIslands = #()
            capturedSelectionData = undefined
            capturedMode = rb_workMode.state
            if updateButton do chk_capture.state = false
            chk_capture.text = "Capture"
        )

        fn firstBit ba =
        (
            local a = ba as array
            if a.count > 0 then a[1] else undefined
        )

        fn resolveUnwrap =
        (
            local currentMod = undefined
            local found = undefined

            try(currentMod = modPanel.getCurrentObject())catch(currentMod = undefined)
            if currentMod != undefined and (classOf currentMod == Unwrap_UVW) then
            (
                found = currentMod
            )
            else if selection.count == 1 then
            (
                for m in selection[1].modifiers while found == undefined do
                (
                    if classOf m == Unwrap_UVW do found = m
                )

                if found != undefined do
                (
                    try(max modify mode)catch()
                    try(modPanel.setCurrentObject found)catch()
                )
            )
            found
        )

        fn ensureUnwrapReady =
        (
            if uv == undefined do uv = resolveUnwrap()
            if uv == undefined then
            (
                setStatus "No Unwrap UVW modifier found."
                messageBox "Select one object with an Unwrap UVW modifier, then try again." title:"Unfold UV"
                false
            )
            else
            (
                local currentMod = undefined
                try(currentMod = modPanel.getCurrentObject())catch(currentMod = undefined)
                if currentMod != uv do
                (
                    try(max modify mode)catch()
                    try(modPanel.setCurrentObject uv)catch()
                )
                true
            )
        )

        fn captureStillValid =
        (
            if not chk_capture.state then
            (
                setStatus "Capture UV islands first."
                false
            )
            else if uv == undefined then
            (
                setStatus "Capture is empty - capture again."
                clearCapture()
                false
            )
            else if capturedMode == 1 and capturedTopologyIslands.count == 0 then
            (
                setStatus "Auto capture is empty - capture again."
                clearCapture()
                false
            )
            else if capturedMode == 2 and referenceEdges.count == 0 then
            (
                setStatus "Manual capture is empty - capture again."
                clearCapture()
                false
            )
            else if capturedNode != undefined and not isValidNode capturedNode then
            (
                setStatus "Captured object is no longer valid."
                clearCapture()
                false
            )
            else
            (
                local currentMod = undefined
                try(currentMod = modPanel.getCurrentObject())catch(currentMod = undefined)
                if currentMod != uv then
                (
                    setStatus "Modifier changed - Capture Islands again."
                    false
                )
                else true
            )
        )

        fn getEdgeVerts edgeBA =
        (
            local result = #()
            try
            (
                uv.selectEdges edgeBA
                uv.edgeToVertSelect()
                result = uv.getSelectedVertices() as array
            )
            catch(result = #())
            result
        )

        fn getEdgePoints edgeBA =
        (
            local verts = getEdgeVerts edgeBA
            if verts.count < 2 then undefined
            else
            (
                local p1 = undefined
                local p2 = undefined
                try
                (
                    p1 = uv.getVertexPosition 0 verts[1]
                    p2 = uv.getVertexPosition 0 verts[2]
                )
                catch
                (
                    p1 = undefined
                    p2 = undefined
                )
                if p1 == undefined or p2 == undefined then undefined else #(p1,p2)
            )
        )

        -- Manual operations use the selected/reference edge center.
        -- Auto topology operations use each island center (see topologyPivot).
        fn getPivot edgeBA =
        (
            local pts = getEdgePoints edgeBA
            if pts == undefined then undefined else ((pts[1] + pts[2]) / 2.0)
        )

        fn suspendAngleSnap =
        (
            local state = undefined
            try
            (
                if isProperty snapMode #angleSnapActive do
                (
                    state = snapMode.angleSnapActive
                    snapMode.angleSnapActive = false
                )
            )
            catch(state = undefined)
            state
        )

        fn restoreAngleSnap state =
        (
            if state != undefined do
            (
                try(snapMode.angleSnapActive = state)catch()
            )
        )

        fn rotateIsland edgeBA angleRad =
        (
            local pivot = getPivot edgeBA
            if pivot == undefined then false
            else
            (
                local snapState = suspendAngleSnap()
                local ok = true
                try
                (
                    uv.selectEdges edgeBA
                    uv.selectElement()
                    uv.RotateSelected angleRad [pivot.x,pivot.y,0]
                )
                catch(ok = false)
                restoreAngleSnap snapState
                ok
            )
        )

        fn normalizeAxisAngle a =
        (
            local n = a
            while n > 90.0 do n -= 180.0
            while n < -90.0 do n += 180.0
            n
        )

        fn alignIsland edgeBA axisMode =
        (
            local pts = getEdgePoints edgeBA
            if pts == undefined then false
            else
            (
                local p1 = pts[1]
                local p2 = pts[2]
                local dx = p2.x - p1.x
                local dy = p2.y - p1.y
                if (abs dx < 0.0000001 and abs dy < 0.0000001) then false
                else
                (
                    local currentAngle = atan2 dy dx
                    local correction = 0.0
                    if axisMode == #horizontal then
                    (
                        correction = -(normalizeAxisAngle currentAngle)
                    )
                    else
                    (
                        correction = -(normalizeAxisAngle (currentAngle - 90.0))
                    )
                    rotateIsland edgeBA (degToRad correction)
                )
            )
        )

        fn getIslandPoints edgeSet =
        (
            local points = #()
            try
            (
                uv.selectEdges edgeSet
                uv.edgeToVertSelect()
                local verts = uv.getSelectedVertices() as array
                for v in verts do append points (uv.getVertexPosition 0 v)
            )
            catch(points = #())
            points
        )

        fn compactBBoxScore points angleDeg =
        (
            if points.count < 2 then undefined
            else
            (
                local c = cos angleDeg
                local sn = sin angleDeg
                local minX = 1e30
                local minY = 1e30
                local maxX = -1e30
                local maxY = -1e30

                for p in points do
                (
                    local x = (p.x * c) - (p.y * sn)
                    local y = (p.x * sn) + (p.y * c)
                    if x < minX do minX = x
                    if x > maxX do maxX = x
                    if y < minY do minY = y
                    if y > maxY do maxY = y
                )

                local w = maxX - minX
                local h = maxY - minY
                local area = w * h
                local maxDim = if w > h then w else h
                #(area, maxDim, w, h)
            )
        )

        fn bestCompactEdge islandEdges axisMode =
        (
            local islandPoints = getIslandPoints islandEdges
            if islandPoints.count < 2 then undefined
            else
            (
                local bestEdge = undefined
                local bestCorrection = 0.0
                local bestArea = 1e30
                local bestMaxDim = 1e30
                local bestLength = -1.0
                local bestTurn = 1e30
                local testedAngles = #()

                for edgeID in (islandEdges as array) do
                (
                    local edgeBA = #{edgeID}
                    local pts = getEdgePoints edgeBA
                    if pts != undefined do
                    (
                        local dx = pts[2].x - pts[1].x
                        local dy = pts[2].y - pts[1].y
                        local edgeLen = sqrt((dx*dx) + (dy*dy))
                        if edgeLen > 0.0000001 do
                        (
                            local edgeAngle = atan2 dy dx
                            local baseCorrection = -(normalizeAxisAngle edgeAngle)
                            local correction = if axisMode == #horizontal then baseCorrection else (baseCorrection + 90.0)

                            -- Parallel / near-parallel edges lead to the same compact test.
                            -- Quantize to 0.25 degree so dense shells do not repeat work.
                            local canonical = normalizeAxisAngle baseCorrection
                            local key = (floor((canonical / 0.25) + 0.5)) as integer

                            if (findItem testedAngles key) == 0 do
                            (
                                append testedAngles key
                                local score = compactBBoxScore islandPoints correction
                                if score != undefined do
                                (
                                    local area = score[1]
                                    local maxDim = score[2]
                                    local turn = abs(normalizeAxisAngle correction)
                                    local eps = 0.00000001

                                    local better = false
                                    if area < (bestArea - eps) then
                                        better = true
                                    else if abs(area - bestArea) <= eps then
                                    (
                                        if maxDim < (bestMaxDim - eps) then
                                            better = true
                                        else if abs(maxDim - bestMaxDim) <= eps then
                                        (
                                            if edgeLen > (bestLength + eps) then
                                                better = true
                                            else if abs(edgeLen - bestLength) <= eps and turn < bestTurn do
                                                better = true
                                        )
                                    )

                                    if better do
                                    (
                                        bestArea = area
                                        bestMaxDim = maxDim
                                        bestLength = edgeLen
                                        bestTurn = turn
                                        bestEdge = edgeBA
                                        bestCorrection = correction
                                    )
                                )
                            )
                        )
                    )
                )

                if bestEdge == undefined then undefined else #(bestEdge, bestCorrection, bestArea)
            )
        )

        fn buildIslandEdgeSets selectedEdges =
        (
            local islands = #()
            local remaining = copy selectedEdges
            local safety = 0

            while not remaining.isEmpty and safety < 100000 do
            (
                safety += 1
                local seedID = firstBit remaining
                if seedID == undefined then
                    remaining = #{}
                else
                (
                    local seedBA = #{seedID}
                    local islandEdges = undefined
                    try
                    (
                        uv.selectEdges seedBA
                        uv.selectElement()
                        islandEdges = uv.getSelectedEdges()
                    )
                    catch(islandEdges = undefined)

                    if islandEdges == undefined or islandEdges.isEmpty then
                        remaining[seedID] = false
                    else
                    (
                        append islands (copy islandEdges)
                        remaining = remaining - islandEdges
                    )
                )
            )
            islands
        )

        fn alignIslandCompact islandEdges axisMode =
        (
            local best = bestCompactEdge islandEdges axisMode
            if best == undefined then false
            else rotateIsland best[1] (degToRad best[2])
        )

        fn longestEdgeFrom edgeSet =
        (
            local edgeArray = edgeSet as array
            local bestID = undefined
            local bestLength = -1.0

            for edgeID in edgeArray do
            (
                local edgeBA = #{edgeID}
                local pts = getEdgePoints edgeBA
                if pts != undefined do
                (
                    local d = distance pts[1] pts[2]
                    if d > bestLength do
                    (
                        bestLength = d
                        bestID = edgeID
                    )
                )
            )

            if bestID == undefined then undefined else #{bestID}
        )

        fn buildReferenceEdges mode =
        (
            referenceEdges = #()
            local originalSelection = undefined
            try(originalSelection = uv.getSelectedEdges())catch(originalSelection = undefined)

            if originalSelection == undefined or originalSelection.isEmpty then false
            else
            (
                capturedEdges = copy originalSelection
                local remainingSeeds = copy originalSelection
                local failed = false

                while not remainingSeeds.isEmpty and not failed do
                (
                    local seedID = firstBit remainingSeeds
                    if seedID == undefined then
                    (
                        failed = true
                    )
                    else
                    (
                        local seedBA = #{seedID}
                        local islandEdges = undefined
                        try
                        (
                            uv.selectEdges seedBA
                            uv.selectElement()
                            islandEdges = uv.getSelectedEdges()
                        )
                        catch(islandEdges = undefined)

                        if islandEdges == undefined or islandEdges.isEmpty then
                        (
                            failed = true
                        )
                        else
                        (
                            local ref = undefined
                            if mode == 1 then
                                ref = longestEdgeFrom islandEdges
                            else
                                ref = seedBA

                            if ref != undefined do append referenceEdges ref
                            remainingSeeds = remainingSeeds - islandEdges
                        )
                    )
                )

                try(uv.selectEdges capturedEdges)catch()
                (referenceEdges.count > 0 and not failed)
            )
        )

        fn buildDirectReferenceEdges selectedEdges =
        (
            local directRefs = #()
            local remaining = copy selectedEdges
            local safety = 0

            while not remaining.isEmpty and safety < 100000 do
            (
                safety += 1
                local seedID = firstBit remaining
                if seedID == undefined then
                (
                    remaining = #{}
                )
                else
                (
                    local seedBA = #{seedID}
                    local islandEdges = undefined
                    try
                    (
                        uv.selectEdges seedBA
                        uv.selectElement()
                        islandEdges = uv.getSelectedEdges()
                    )
                    catch(islandEdges = undefined)

                    if islandEdges == undefined or islandEdges.isEmpty then
                    (
                        remaining[seedID] = false
                    )
                    else
                    (
                        append directRefs seedBA
                        remaining = remaining - islandEdges
                    )
                )
            )
            directRefs
        )


        fn getCurrentSelectionAsVertices =
        (
            /*
                ACTIVE UV SELECTION RULE
                ------------------------
                The ACTIVE UV sub-object mode defines the processing set.
                This prevents stale selections stored in the other UV modes from
                unexpectedly pulling unrelated shells into Auto Align/Arrange.

                Vertex mode -> selected TV vertices
                Edge mode   -> vertices touched by selected UV edges
                Face mode   -> vertices touched by selected UV faces/elements

                The original selections in all modes are restored afterwards.
                If seedVerts is empty, callers may deliberately fall back to ALL
                UV shells.
            */
            local subMode = 0
            local savedVerts = #{}
            local savedEdges = #{}
            local savedFaces = #{}
            local seedVerts = #{}
            local tempVerts = #{}

            try(subMode = uv.getTVSubObjectMode())catch(subMode = 0)
            try(savedVerts = copy (uv.getSelectedVertices()))catch(savedVerts = #{})
            try(savedEdges = copy (uv.getSelectedEdges()))catch(savedEdges = #{})
            try(savedFaces = copy (uv.getSelectedFaces()))catch(savedFaces = #{})

            case subMode of
            (
                1:
                (
                    seedVerts = copy savedVerts
                )
                2:
                (
                    if not savedEdges.isEmpty do
                    (
                        try
                        (
                            uv.setTVSubObjectMode 2
                            uv.selectEdges savedEdges
                            uv.edgeToVertSelect()
                            tempVerts = copy (uv.getSelectedVertices())
                            seedVerts = copy tempVerts
                        )
                        catch(seedVerts = #{})
                    )
                )
                3:
                (
                    if not savedFaces.isEmpty do
                    (
                        try
                        (
                            uv.setTVSubObjectMode 3
                            uv.selectFaces savedFaces
                            uv.faceToVertSelect()
                            tempVerts = copy (uv.getSelectedVertices())
                            seedVerts = copy tempVerts
                        )
                        catch(seedVerts = #{})
                    )
                )
                default:
                (
                    seedVerts = #{}
                )
            )

            try
            (
                uv.setTVSubObjectMode 1
                uv.selectVertices savedVerts
                uv.setTVSubObjectMode 2
                uv.selectEdges savedEdges
                uv.setTVSubObjectMode 3
                uv.selectFaces savedFaces
                if subMode >= 1 and subMode <= 3 do uv.setTVSubObjectMode subMode
            )
            catch()

            #(subMode, savedVerts, savedEdges, savedFaces, seedVerts)
        )

        fn restoreUVSelection selectionData =
        (
            if selectionData == undefined or selectionData.count < 5 then false
            else
            (
                local subMode = selectionData[1]
                local ok = true
                try
                (
                    uv.setTVSubObjectMode 1
                    uv.selectVertices selectionData[2]
                    uv.setTVSubObjectMode 2
                    uv.selectEdges selectionData[3]
                    uv.setTVSubObjectMode 3
                    uv.selectFaces selectionData[4]
                    if subMode >= 1 and subMode <= 3 do uv.setTVSubObjectMode subMode
                )
                catch(ok = false)
                ok
            )
        )

        /*
            Build ALL true UV shells from the active Unwrap topology.

            IMPORTANT:
            A packing shell is connected through SHARED UV EDGES, not merely
            through a shared TV vertex.  Vertex-only contact must NOT merge two
            shells, otherwise many visually separate pieces become one giant
            component and rotate together.

            Returned island format:
                #( islandVertexBitArray, boundaryEdgePairsArray )

            boundaryEdgePairsArray entries are #(tvVertA, tvVertB).
            Only boundary edges are kept because a minimum-area axis-aligned
            orientation is always represented by an outer-boundary direction;
            internal triangulation edges should not drive packing orientation.
        */

        fn uvEdgeRecordCompare a b =
        (
            if a[1] < b[1] then -1
            else if a[1] > b[1] then 1
            else if a[2] < b[2] then -1
            else if a[2] > b[2] then 1
            else if a[3] < b[3] then -1
            else if a[3] > b[3] then 1
            else 0
        )

        fn buildAllUVIslands =
        (
            local islands = #()
            local numVerts = 0
            local numFaces = 0
            try(numVerts = uv.NumberVertices())catch(numVerts = 0)
            try(numFaces = uv.numberPolygons())catch(numFaces = 0)

            if numVerts < 1 or numFaces < 1 then return islands

            local faceVerts = for f = 1 to numFaces collect #()
            local faceAdj = for f = 1 to numFaces collect #{}
            local boundaryByFace = for f = 1 to numFaces collect #()
            local edgeRecords = #()

            -- Read texture-face topology and make canonical UV edge records:
            -- #(minTV, maxTV, faceIndex).
            for f = 1 to numFaces do
            (
                local nPts = 0
                try(nPts = uv.numberPointsInFace f)catch(nPts = 0)

                if nPts > 1 do
                (
                    local fv = #()
                    for k = 1 to nPts do
                    (
                        local tv = 0
                        try(tv = uv.getVertexIndexFromFace f k)catch(tv = 0)
                        append fv tv
                    )
                    faceVerts[f] = fv

                    for k = 1 to fv.count do
                    (
                        local a = fv[k]
                        local b = fv[if k == fv.count then 1 else k + 1]
                        if a >= 1 and b >= 1 and a <= numVerts and b <= numVerts and a != b do
                        (
                            local lo = if a < b then a else b
                            local hi = if a < b then b else a
                            append edgeRecords #(lo, hi, f)
                        )
                    )
                )
            )

            if edgeRecords.count < 1 then return islands

            qsort edgeRecords uvEdgeRecordCompare

            -- Faces are adjacent ONLY when they share the same complete UV edge.
            -- An edge occurring once is a shell boundary candidate.
            local i = 1
            while i <= edgeRecords.count do
            (
                local lo = edgeRecords[i][1]
                local hi = edgeRecords[i][2]
                local firstFace = edgeRecords[i][3]
                local j = i + 1

                while j <= edgeRecords.count and edgeRecords[j][1] == lo and edgeRecords[j][2] == hi do
                    j += 1

                local groupCount = j - i
                if groupCount == 1 then
                (
                    append boundaryByFace[firstFace] #(lo, hi)
                )
                else
                (
                    -- Connect every face in this edge group to the first face.
                    -- This also behaves sensibly for rare non-manifold UV edges.
                    local r = i + 1
                    while r < j do
                    (
                        local otherFace = edgeRecords[r][3]
                        if otherFace != firstFace do
                        (
                            faceAdj[firstFace][otherFace] = true
                            faceAdj[otherFace][firstFace] = true
                        )
                        r += 1
                    )
                )

                i = j
            )

            -- Flood-fill FACE components.  This is the key difference from the
            -- previous version: touching at only one UV vertex does not connect.
            local visitedFaces = #{}

            for startFace = 1 to numFaces do
            (
                if faceVerts[startFace].count > 1 and not visitedFaces[startFace] do
                (
                    local queue = #(startFace)
                    local qIndex = 1
                    local componentFaces = #{}
                    local islandVerts = #{}
                    local boundaryPairs = #()
                    visitedFaces[startFace] = true

                    while qIndex <= queue.count do
                    (
                        local f = queue[qIndex]
                        qIndex += 1
                        componentFaces[f] = true

                        for tv in faceVerts[f] do
                        (
                            if tv >= 1 and tv <= numVerts do islandVerts[tv] = true
                        )

                        for pair in boundaryByFace[f] do append boundaryPairs pair

                        for n in faceAdj[f] do
                        (
                            if not visitedFaces[n] do
                            (
                                visitedFaces[n] = true
                                append queue n
                            )
                        )
                    )

                    if not islandVerts.isEmpty do append islands #(islandVerts, boundaryPairs, componentFaces)
                )
            )

            islands
        )

        fn filterTopologyIslandsBySelection allIslands selectionData =
        (
            /*
                If the active UV mode has a selection, return only complete UV
                shells touched by that selection.  A partial face/edge/vertex
                selection therefore promotes to its complete UV shell.

                If there is no active UV selection, return all shells so Auto can
                still be used globally.
            */
            if allIslands == undefined then return #()
            if selectionData == undefined or selectionData.count < 5 then return allIslands

            local seedVerts = selectionData[5]
            if seedVerts == undefined or seedVerts.isEmpty then return allIslands

            local filtered = #()
            for islandData in allIslands do
            (
                if islandData != undefined and islandData.count >= 1 do
                (
                    local islandVerts = islandData[1]
                    local hit = false
                    if islandVerts != undefined do
                    (
                        for v in seedVerts while not hit do
                        (
                            if islandVerts[v] do hit = true
                        )
                    )
                    if hit do append filtered islandData
                )
            )
            filtered
        )

        fn selectionScopeLabel selectionData =
        (
            if selectionData != undefined and selectionData.count >= 5 and selectionData[5] != undefined and not selectionData[5].isEmpty then
                "selected"
            else
                "all"
        )

        fn getPointsFromVerts vertBA =
        (
            local points = #()
            if vertBA != undefined do
            (
                for v in vertBA do
                (
                    local p = undefined
                    try(p = uv.getVertexPosition 0 v)catch(p = undefined)
                    if p != undefined do append points p
                )
            )
            points
        )

        fn centerFromVerts vertBA =
        (
            local pts = getPointsFromVerts vertBA
            if pts.count == 0 then undefined
            else
            (
                local c = [0.0,0.0,0.0]
                for p in pts do c += p
                c / pts.count
            )
        )

        fn bestCompactPair islandVerts edgePairs axisMode =
        (
            local islandPoints = getPointsFromVerts islandVerts
            if islandPoints.count < 2 or edgePairs.count < 1 then undefined
            else
            (
                local bestPair = undefined
                local bestCorrection = 0.0
                local bestArea = 1e30
                local bestMaxDim = 1e30
                local bestLength = -1.0
                local bestTurn = 1e30
                local testedAngles = #()

                for pair in edgePairs do
                (
                    if pair.count >= 2 do
                    (
                        local p1 = undefined
                        local p2 = undefined
                        try
                        (
                            p1 = uv.getVertexPosition 0 pair[1]
                            p2 = uv.getVertexPosition 0 pair[2]
                        )
                        catch
                        (
                            p1 = undefined
                            p2 = undefined
                        )

                        if p1 != undefined and p2 != undefined do
                        (
                            local dx = p2.x - p1.x
                            local dy = p2.y - p1.y
                            local edgeLen = sqrt((dx*dx) + (dy*dy))
                            if edgeLen > 0.0000001 do
                            (
                                local edgeAngle = atan2 dy dx
                                local baseCorrection = -(normalizeAxisAngle edgeAngle)
                                local correction = if axisMode == #horizontal then baseCorrection else (baseCorrection + 90.0)

                                local canonical = normalizeAxisAngle baseCorrection
                                local key = (floor((canonical / 0.25) + 0.5)) as integer

                                if (findItem testedAngles key) == 0 do
                                (
                                    append testedAngles key
                                    local score = compactBBoxScore islandPoints correction
                                    if score != undefined do
                                    (
                                        local area = score[1]
                                        local maxDim = score[2]
                                        local turn = abs(normalizeAxisAngle correction)
                                        local eps = 0.00000001
                                        local better = false

                                        if area < (bestArea - eps) then
                                            better = true
                                        else if abs(area - bestArea) <= eps then
                                        (
                                            if maxDim < (bestMaxDim - eps) then
                                                better = true
                                            else if abs(maxDim - bestMaxDim) <= eps then
                                            (
                                                if edgeLen > (bestLength + eps) then
                                                    better = true
                                                else if abs(edgeLen - bestLength) <= eps and turn < bestTurn do
                                                    better = true
                                            )
                                        )

                                        if better do
                                        (
                                            bestArea = area
                                            bestMaxDim = maxDim
                                            bestLength = edgeLen
                                            bestTurn = turn
                                            bestPair = pair
                                            bestCorrection = correction
                                        )
                                    )
                                )
                            )
                        )
                    )
                )

                if bestPair == undefined then undefined else #(bestPair, bestCorrection, bestArea)
            )
        )

        fn rotateIslandVerts islandVerts angleRad pivot =
        (
            if islandVerts == undefined or islandVerts.isEmpty or pivot == undefined then false
            else
            (
                local snapState = suspendAngleSnap()
                local ok = true
                try
                (
                    uv.selectVertices islandVerts
                    uv.RotateSelected angleRad [pivot.x,pivot.y,0]
                )
                catch(ok = false)
                restoreAngleSnap snapState
                ok
            )
        )

        fn alignTopologyIslandCompact islandData axisMode =
        (
            if islandData == undefined or islandData.count < 2 then false
            else
            (
                local islandVerts = islandData[1]
                local edgePairs = islandData[2]
                local best = bestCompactPair islandVerts edgePairs axisMode
                local pivot = centerFromVerts islandVerts

                if best == undefined or pivot == undefined then false
                else rotateIslandVerts islandVerts (degToRad best[2]) pivot
            )
        )

        fn bboxFromVerts vertBA =
        (
            if vertBA == undefined or vertBA.isEmpty then undefined
            else
            (
                local minX = 1e30
                local minY = 1e30
                local maxX = -1e30
                local maxY = -1e30
                local validCount = 0

                for v in vertBA do
                (
                    local p = undefined
                    try(p = uv.getVertexPosition 0 v)catch(p = undefined)
                    if p != undefined do
                    (
                        validCount += 1
                        if p.x < minX do minX = p.x
                        if p.x > maxX do maxX = p.x
                        if p.y < minY do minY = p.y
                        if p.y > maxY do maxY = p.y
                    )
                )

                if validCount < 1 then undefined
                else
                (
                    local w = maxX - minX
                    local h = maxY - minY
                    local cx = (minX + maxX) * 0.5
                    local cy = (minY + maxY) * 0.5
                    #(minX, minY, maxX, maxY, w, h, cx, cy)
                )
            )
        )

        fn buildArrangementItems topologyIslands =
        (
            local items = #()
            for islandData in topologyIslands do
            (
                if islandData != undefined and islandData.count >= 1 do
                (
                    local bb = bboxFromVerts islandData[1]
                    if bb != undefined do append items #(islandData, bb)
                )
            )
            items
        )


        fn arrangementGroupCenter items =
        (
            if items == undefined or items.count < 1 then undefined
            else
            (
                local minX = 1e30
                local minY = 1e30
                local maxX = -1e30
                local maxY = -1e30

                for item in items do
                (
                    local bb = item[2]
                    if bb[1] < minX do minX = bb[1]
                    if bb[2] < minY do minY = bb[2]
                    if bb[3] > maxX do maxX = bb[3]
                    if bb[4] > maxY do maxY = bb[4]
                )

                #((minX + maxX) * 0.5, (minY + maxY) * 0.5)
            )
        )

        fn topologyFaceSelection topologyIslands =
        (
            local faceSel = #{}
            if topologyIslands != undefined do
            (
                for islandData in topologyIslands do
                (
                    if islandData != undefined and islandData.count >= 3 do
                    (
                        for f in islandData[3] do faceSel[f] = true
                    )
                )
            )
            faceSel
        )

        fn activeUnwrapNode =
        (
            if selection.count == 1 then selection[1]
            else if capturedNode != undefined and isValidNode capturedNode then capturedNode
            else undefined
        )

        fn rescaleTopologyIslands topologyIslands =
        (
            local node = activeUnwrapNode()
            local faceSel = topologyFaceSelection topologyIslands
            if node == undefined or faceSel.isEmpty then false
            else
            (
                local ok = true
                try(uv.RescaleCluster faceSel node)catch(ok = false)
                ok
            )
        )

        fn rotateTopologyIslandsForArrange topologyIslands axisMode =
        (
            local rotated = 0
            if topologyIslands != undefined do
            (
                for islandData in topologyIslands do
                (
                    if alignTopologyIslandCompact islandData axisMode do rotated += 1
                )
            )
            rotated
        )

        fn rescaleCurrentIslands =
        (
            if isBusy then false
            else
            (
                isBusy = true
                uv = resolveUnwrap()
                local result = false

                if ensureUnwrapReady() then
                (
                    local selectionData = getCurrentSelectionAsVertices()
                    local allTopologyIslands = buildAllUVIslands()
                    local topologyIslands = filterTopologyIslandsBySelection allTopologyIslands selectionData
                    local totalCount = topologyIslands.count

                    if totalCount < 1 then
                    (
                        if selectionData != undefined do restoreUVSelection selectionData
                        setStatus "Rescale: no UV shells detected."
                    )
                    else
                    (
                        local oldElementMode = undefined
                        local oldLock = undefined
                        local ok = false
                        try(oldElementMode = uv.getTVElementMode())catch(oldElementMode = undefined)
                        try(oldLock = uv.getLock())catch(oldLock = undefined)

                        undo "Rescale UV Elements" on
                        (
                            try(uv.setTVElementMode false)catch()
                            try(uv.setLock false)catch()
                            ok = rescaleTopologyIslands topologyIslands
                            if oldLock != undefined do try(uv.setLock oldLock)catch()
                            if oldElementMode != undefined do try(uv.setTVElementMode oldElementMode)catch()
                            if selectionData != undefined do restoreUVSelection selectionData
                        )

                        try(uv.updateMap())catch()
                        try(uv.invalidateView())catch()
                        try(redrawViews())catch()

                        if ok then
                        (
                            local scopeLabel = selectionScopeLabel selectionData
                            setStatus ((totalCount as string) + " " + scopeLabel + " shells rescaled.")
                            result = true
                        )
                        else
                        (
                            messageBox "Rescale Elements could not be applied. Select one object with an active Unwrap UVW modifier and try again." title:"Unfold UV"
                            setStatus "Rescale Elements failed."
                        )
                    )
                )

                isBusy = false
                result
            )
        )

        fn sortArrangementItems items axisMode =
        (
            -- Stable insertion sort avoids MAXScript closure/comparator issues.
            local sorted = #()
            for item in items do
            (
                local key = if axisMode == #horizontal then item[2][7] else item[2][8]
                local inserted = false

                if sorted.count == 0 then
                (
                    append sorted item
                    inserted = true
                )
                else
                (
                    for i = 1 to sorted.count while not inserted do
                    (
                        local otherKey = if axisMode == #horizontal then sorted[i][2][7] else sorted[i][2][8]
                        local goesBefore = if axisMode == #horizontal then (key < otherKey) else (key > otherKey)
                        if goesBefore do
                        (
                            insertItem item sorted i
                            inserted = true
                        )
                    )
                )

                if not inserted do append sorted item
            )
            sorted
        )

        fn moveIslandVerts islandVerts offset =
        (
            if islandVerts == undefined or islandVerts.isEmpty then false
            else
            (
                local ok = true
                try
                (
                    uv.selectVertices islandVerts
                    uv.moveSelected [offset.x, offset.y, 0]
                )
                catch(ok = false)
                ok
            )
        )

        fn alignShellBounds edgeMode =
        (
            if isBusy then false
            else
            (
                isBusy = true
                uv = resolveUnwrap()
                local result = false

                if ensureUnwrapReady() then
                (
                    local selectionData = getCurrentSelectionAsVertices()
                    local allTopologyIslands = buildAllUVIslands()
                    local topologyIslands = filterTopologyIslandsBySelection allTopologyIslands selectionData
                    local items = buildArrangementItems topologyIslands
                    local totalCount = items.count

                    if totalCount < 1 then
                    (
                        if selectionData != undefined do restoreUVSelection selectionData
                        messageBox "No valid UV shells could be detected in the active Unwrap." title:"Unfold UV"
                        setStatus "Align: no UV shells detected."
                    )
                    else
                    (
                        local targetValue = undefined
                        case edgeMode of
                        (
                            #bottom: for item in items do if targetValue == undefined or item[2][2] < targetValue do targetValue = item[2][2]
                            #top:    for item in items do if targetValue == undefined or item[2][4] > targetValue do targetValue = item[2][4]
                            #left:   for item in items do if targetValue == undefined or item[2][1] < targetValue do targetValue = item[2][1]
                            #right:  for item in items do if targetValue == undefined or item[2][3] > targetValue do targetValue = item[2][3]
                        )

                        local successCount = 0
                        local oldElementMode = undefined
                        local oldLock = undefined
                        try(oldElementMode = uv.getTVElementMode())catch(oldElementMode = undefined)
                        try(oldLock = uv.getLock())catch(oldLock = undefined)

                        undo "Align UV Shell Bounds" on
                        (
                            try(uv.setTVElementMode false)catch()
                            try(uv.setLock false)catch()
                            try(uv.setTVSubObjectMode 1)catch()

                            for item in items do
                            (
                                local islandData = item[1]
                                local bb = item[2]
                                local offset = [0.0, 0.0, 0.0]

                                case edgeMode of
                                (
                                    #bottom: offset.y = targetValue - bb[2]
                                    #top:    offset.y = targetValue - bb[4]
                                    #left:   offset.x = targetValue - bb[1]
                                    #right:  offset.x = targetValue - bb[3]
                                )

                                if (abs offset.x) <= 0.00000001 and (abs offset.y) <= 0.00000001 then
                                    successCount += 1
                                else if moveIslandVerts islandData[1] offset do
                                    successCount += 1
                            )

                            if oldLock != undefined do try(uv.setLock oldLock)catch()
                            if oldElementMode != undefined do try(uv.setTVElementMode oldElementMode)catch()
                            if selectionData != undefined do restoreUVSelection selectionData
                        )

                        try(uv.updateMap())catch()
                        try(uv.invalidateView())catch()
                        try(redrawViews())catch()

                        local alignLabel = case edgeMode of
                        (
                            #bottom: "Bottom"
                            #top: "Top"
                            #left: "Left"
                            #right: "Right"
                            default: "Bounds"
                        )
                        local scopeLabel = selectionScopeLabel selectionData
                        setStatus ((successCount as string) + "/" + (totalCount as string) + " " + scopeLabel + " shells -> " + alignLabel + " Align.")
                        result = (successCount > 0)
                    )
                )

                isBusy = false
                result
            )
        )

        fn arrangeAllUVIslands axisMode =
        (
            if isBusy then false
            else
            (
                isBusy = true
                uv = resolveUnwrap()
                local result = false

                if ensureUnwrapReady() then
                (
                    local selectionData = getCurrentSelectionAsVertices()
                    local allTopologyIslands = buildAllUVIslands()
                    local topologyIslands = filterTopologyIslandsBySelection allTopologyIslands selectionData
                    local initialItems = buildArrangementItems topologyIslands
                    local totalCount = initialItems.count

                    if totalCount < 1 then
                    (
                        if selectionData != undefined do restoreUVSelection selectionData
                        messageBox "No valid UV shells could be detected in the active Unwrap." title:"Unfold UV"
                        setStatus "Arrange: no UV shells detected."
                    )
                    else
                    (
                        local originalCenter = arrangementGroupCenter initialItems
                        local gap = spn_spacing.value
                        local successCount = 0
                        local rescaleOK = true
                        local oldElementMode = undefined
                        local oldLock = undefined
                        try(oldElementMode = uv.getTVElementMode())catch(oldElementMode = undefined)
                        try(oldLock = uv.getLock())catch(oldLock = undefined)

                        undo "Arrange UV Islands" on
                        (
                            try(uv.setTVElementMode false)catch()
                            try(uv.setLock false)catch()
                            try(uv.setTVSubObjectMode 1)catch()

                            if cb_arrRescale.checked do rescaleOK = rescaleTopologyIslands topologyIslands
                            if cb_arrRotate.checked do rotateTopologyIslandsForArrange topologyIslands axisMode

                            local items = buildArrangementItems topologyIslands
                            local sortedItems = sortArrangementItems items axisMode
                            local totalSpan = 0.0
                            local groupCenterX = if originalCenter == undefined then 0.0 else originalCenter[1]
                            local groupCenterY = if originalCenter == undefined then 0.0 else originalCenter[2]

                            if axisMode == #horizontal then
                            (
                                for item in sortedItems do totalSpan += item[2][5]
                            )
                            else
                            (
                                for item in sortedItems do totalSpan += item[2][6]
                            )
                            if sortedItems.count > 1 do totalSpan += gap * (sortedItems.count - 1)

                            local cursor = if axisMode == #horizontal then (groupCenterX - totalSpan * 0.5) else (groupCenterY + totalSpan * 0.5)

                            for item in sortedItems do
                            (
                                local islandData = item[1]
                                local bb = item[2]
                                local targetX = bb[7]
                                local targetY = bb[8]

                                if axisMode == #horizontal then
                                (
                                    targetX = cursor + (bb[5] * 0.5)
                                    targetY = groupCenterY
                                    cursor += bb[5] + gap
                                )
                                else
                                (
                                    targetX = groupCenterX
                                    targetY = cursor - (bb[6] * 0.5)
                                    cursor -= bb[6] + gap
                                )

                                if moveIslandVerts islandData[1] [targetX - bb[7], targetY - bb[8], 0] do successCount += 1
                            )

                            if oldLock != undefined do try(uv.setLock oldLock)catch()
                            if oldElementMode != undefined do try(uv.setTVElementMode oldElementMode)catch()
                            if selectionData != undefined do restoreUVSelection selectionData
                        )

                        try(uv.updateMap())catch()
                        try(uv.invalidateView())catch()
                        try(redrawViews())catch()

                        local axisLabel = if axisMode == #horizontal then "Horizontal Row" else "Vertical Column"
                        local scopeLabel = selectionScopeLabel selectionData
                        local optionText = " | Rotate " + (if cb_arrRotate.checked then "On" else "Off") + " | Rescale " + (if cb_arrRescale.checked then "On" else "Off")
                        if cb_arrRescale.checked and not rescaleOK do optionText += "(failed)"
                        setStatus ((successCount as string) + "/" + (totalCount as string) + " " + scopeLabel + " shells | " + axisLabel + " | Pad " + (formattedPrint gap format:".4f") + optionText)
                        result = (successCount > 0)
                    )
                )

                isBusy = false
                result
            )
        )


        fn compactItemArea item =
        (
            if item == undefined or item.count < 2 then 0.0
            else
            (
                local bb = item[2]
                bb[5] * bb[6]
            )
        )

        fn compactItemThinness item =
        (
            if item == undefined or item.count < 2 then 0.0
            else
            (
                local bb = item[2]
                local smallDim = if bb[5] < bb[6] then bb[5] else bb[6]
                local largeDim = if bb[5] > bb[6] then bb[5] else bb[6]
                if smallDim <= 0.0000001 then 999999.0 else (largeDim / smallDim)
            )
        )

        fn sortCompactItems items =
        (
            -- Large/normal shells first. Very thin strips deliberately go last,
            -- even when their bounding-box area is relatively large.
            local sorted = #()
            local thinThreshold = 5.0

            for item in items do
            (
                local itemArea = compactItemArea item
                local itemThin = compactItemThinness item
                local itemClass = if itemThin >= thinThreshold then 1 else 0
                local inserted = false

                for i = 1 to sorted.count while not inserted do
                (
                    local other = sorted[i]
                    local otherArea = compactItemArea other
                    local otherThin = compactItemThinness other
                    local otherClass = if otherThin >= thinThreshold then 1 else 0

                    local before = false
                    if itemClass < otherClass then
                        before = true
                    else if itemClass == otherClass and itemArea > otherArea then
                        before = true
                    else if itemClass == otherClass and abs(itemArea - otherArea) <= 0.00000001 then
                    (
                        -- For equal area, keep the less extreme aspect first.
                        if itemThin < otherThin do before = true
                    )

                    if before do
                    (
                        insertItem item sorted i
                        inserted = true
                    )
                )

                if not inserted do append sorted item
            )
            sorted
        )

        fn packHorizontalShelves sortedItems targetWidth gap =
        (
            local rows = #()
            local rowItems = #()
            local rowWidth = 0.0
            local rowHeight = 0.0

            for item in sortedItems do
            (
                local bb = item[2]
                local w = bb[5]
                local h = bb[6]
                local nextWidth = if rowItems.count == 0 then w else (rowWidth + gap + w)

                if rowItems.count > 0 and nextWidth > targetWidth then
                (
                    append rows #(rowItems, rowWidth, rowHeight)
                    rowItems = #()
                    rowWidth = 0.0
                    rowHeight = 0.0
                )

                append rowItems item
                if rowItems.count == 1 then rowWidth = w else rowWidth += gap + w
                if h > rowHeight do rowHeight = h
            )

            if rowItems.count > 0 do append rows #(rowItems, rowWidth, rowHeight)
            if rows.count == 0 then return undefined

            local blockWidth = 0.0
            local blockHeight = 0.0
            for row in rows do
            (
                if row[2] > blockWidth do blockWidth = row[2]
                blockHeight += row[3]
            )
            if rows.count > 1 do blockHeight += gap * (rows.count - 1)

            local placements = #()
            local yCursor = blockHeight * 0.5

            for row in rows do
            (
                local rowItemsLocal = row[1]
                local rowWidthLocal = row[2]
                local rowHeightLocal = row[3]
                local xCursor = -(rowWidthLocal * 0.5)
                local rowCenterY = yCursor - (rowHeightLocal * 0.5)

                for item in rowItemsLocal do
                (
                    local bb = item[2]
                    local cx = xCursor + (bb[5] * 0.5)
                    append placements #(item, cx, rowCenterY)
                    xCursor += bb[5] + gap
                )

                yCursor -= rowHeightLocal + gap
            )

            #(placements, blockWidth, blockHeight)
        )

        fn packVerticalShelves sortedItems targetHeight gap =
        (
            local cols = #()
            local colItems = #()
            local colWidth = 0.0
            local colHeight = 0.0

            for item in sortedItems do
            (
                local bb = item[2]
                local w = bb[5]
                local h = bb[6]
                local nextHeight = if colItems.count == 0 then h else (colHeight + gap + h)

                if colItems.count > 0 and nextHeight > targetHeight then
                (
                    append cols #(colItems, colWidth, colHeight)
                    colItems = #()
                    colWidth = 0.0
                    colHeight = 0.0
                )

                append colItems item
                if colItems.count == 1 then colHeight = h else colHeight += gap + h
                if w > colWidth do colWidth = w
            )

            if colItems.count > 0 do append cols #(colItems, colWidth, colHeight)
            if cols.count == 0 then return undefined

            local blockWidth = 0.0
            local blockHeight = 0.0
            for col in cols do
            (
                blockWidth += col[2]
                if col[3] > blockHeight do blockHeight = col[3]
            )
            if cols.count > 1 do blockWidth += gap * (cols.count - 1)

            local placements = #()
            local xCursor = -(blockWidth * 0.5)

            for col in cols do
            (
                local colItemsLocal = col[1]
                local colWidthLocal = col[2]
                local colHeightLocal = col[3]
                local colCenterX = xCursor + (colWidthLocal * 0.5)
                local yCursor = colHeightLocal * 0.5

                for item in colItemsLocal do
                (
                    local bb = item[2]
                    local cy = yCursor - (bb[6] * 0.5)
                    append placements #(item, colCenterX, cy)
                    yCursor -= bb[6] + gap
                )

                xCursor += colWidthLocal + gap
            )

            #(placements, blockWidth, blockHeight)
        )

        fn compactPackScore packData desiredRatio =
        (
            if packData == undefined or packData.count < 3 then 1e30
            else
            (
                local w = packData[2]
                local h = packData[3]
                if w <= 0.0000001 or h <= 0.0000001 then 1e30
                else
                (
                    local area = w * h
                    local ratio = w / h
                    local penalty = abs(ratio - desiredRatio) / desiredRatio
                    area * (1.0 + (penalty * 0.20))
                )
            )
        )

        fn findBestCompactPack sortedItems orientation gap =
        (
            if sortedItems.count == 0 then return undefined

            local totalArea = 0.0
            local maxW = 0.0
            local maxH = 0.0
            for item in sortedItems do
            (
                local bb = item[2]
                totalArea += bb[5] * bb[6]
                if bb[5] > maxW do maxW = bb[5]
                if bb[6] > maxH do maxH = bb[6]
            )

            if totalArea <= 0.0000001 then return undefined

            local desiredRatio = if orientation == #horizontal then 1.65 else (1.0 / 1.65)
            local bestPack = undefined
            local bestScore = 1e30
            local factors = #(0.72, 0.84, 0.94, 1.0, 1.08, 1.20, 1.36, 1.55)

            if orientation == #horizontal then
            (
                local baseWidth = sqrt(totalArea * desiredRatio)
                for f in factors do
                (
                    local targetWidth = if maxW > (baseWidth * f) then maxW else (baseWidth * f)
                    local candidate = packHorizontalShelves sortedItems targetWidth gap
                    local score = compactPackScore candidate desiredRatio
                    if score < bestScore do
                    (
                        bestScore = score
                        bestPack = candidate
                    )
                )
            )
            else
            (
                local baseHeight = sqrt(totalArea / desiredRatio)
                for f in factors do
                (
                    local targetHeight = if maxH > (baseHeight * f) then maxH else (baseHeight * f)
                    local candidate = packVerticalShelves sortedItems targetHeight gap
                    local score = compactPackScore candidate desiredRatio
                    if score < bestScore do
                    (
                        bestScore = score
                        bestPack = candidate
                    )
                )
            )

            bestPack
        )

        fn coordAlreadyExists coords value =
        (
            local found = false
            for c in coords while not found do
            (
                if abs(c - value) <= 0.0000001 do found = true
            )
            found
        )

        fn placementOverlaps x y w h placed gap =
        (
            local hit = false
            for p in placed while not hit do
            (
                local px = p[2]
                local py = p[3]
                local pw = p[4]
                local ph = p[5]
                local separated = ((x + w + gap) <= px) or ((px + pw + gap) <= x) or ((y + h + gap) <= py) or ((py + ph + gap) <= y)
                if not separated do hit = true
            )
            hit
        )

        fn gapFillCandidateScore width height desiredRatio =
        (
            if width <= 0.0000001 or height <= 0.0000001 then 1e30
            else
            (
                local area = width * height
                local ratio = width / height
                local ratioPenalty = abs(ratio - desiredRatio) / desiredRatio
                area * (1.0 + ratioPenalty * 0.30)
            )
        )

        fn findGapFillPack sortedItems orientation gap =
        (
            if sortedItems == undefined or sortedItems.count < 1 then return undefined

            -- For very large shell counts, use the fast shelf solver rather than
            -- an expensive candidate-grid search.
            if sortedItems.count > 140 then return findBestCompactPack sortedItems orientation gap

            local desiredRatio = if orientation == #horizontal then 1.70 else (1.0 / 1.70)
            local placed = #()
            local currentW = 0.0
            local currentH = 0.0

            for itemIndex = 1 to sortedItems.count do
            (
                local item = sortedItems[itemIndex]
                local bb = item[2]
                local w = bb[5]
                local h = bb[6]

                if itemIndex == 1 then
                (
                    append placed #(item, 0.0, 0.0, w, h)
                    currentW = w
                    currentH = h
                )
                else
                (
                    local xs = #(0.0)
                    local ys = #(0.0)
                    for p in placed do
                    (
                        local newX = p[2] + p[4] + gap
                        local newY = p[3] + p[5] + gap
                        if not coordAlreadyExists xs newX do append xs newX
                        if not coordAlreadyExists ys newY do append ys newY
                    )

                    local bestX = undefined
                    local bestY = undefined
                    local bestW = 0.0
                    local bestH = 0.0
                    local bestScore = 1e30
                    local bestArea = 1e30

                    for x in xs do
                    (
                        for y in ys do
                        (
                            if not placementOverlaps x y w h placed gap do
                            (
                                local candidateW = if (x + w) > currentW then (x + w) else currentW
                                local candidateH = if (y + h) > currentH then (y + h) else currentH
                                local score = gapFillCandidateScore candidateW candidateH desiredRatio
                                local area = candidateW * candidateH

                                if score < (bestScore - 0.00000001) or (abs(score - bestScore) <= 0.00000001 and area < bestArea) do
                                (
                                    bestScore = score
                                    bestArea = area
                                    bestX = x
                                    bestY = y
                                    bestW = candidateW
                                    bestH = candidateH
                                )
                            )
                        )
                    )

                    -- Safety fallback: append to the primary growth direction.
                    if bestX == undefined then
                    (
                        if orientation == #horizontal then
                        (
                            bestX = currentW + gap
                            bestY = 0.0
                        )
                        else
                        (
                            bestX = 0.0
                            bestY = currentH + gap
                        )
                        bestW = if (bestX + w) > currentW then (bestX + w) else currentW
                        bestH = if (bestY + h) > currentH then (bestY + h) else currentH
                    )

                    append placed #(item, bestX, bestY, w, h)
                    currentW = bestW
                    currentH = bestH
                )
            )

            local placements = #()
            for p in placed do
            (
                local cx = p[2] + (p[4] * 0.5) - (currentW * 0.5)
                local cy = p[3] + (p[5] * 0.5) - (currentH * 0.5)
                append placements #(p[1], cx, cy)
            )

            #(placements, currentW, currentH)
        )

        fn arrangeCompactBlock orientation =
        (
            if isBusy then false
            else
            (
                isBusy = true
                uv = resolveUnwrap()
                local result = false

                if ensureUnwrapReady() then
                (
                    local selectionData = getCurrentSelectionAsVertices()
                    local allTopologyIslands = buildAllUVIslands()
                    local topologyIslands = filterTopologyIslandsBySelection allTopologyIslands selectionData
                    local initialItems = buildArrangementItems topologyIslands
                    local totalCount = initialItems.count

                    if totalCount < 1 then
                    (
                        if selectionData != undefined do restoreUVSelection selectionData
                        messageBox "No valid UV shells could be detected in the active Unwrap." title:"Unfold UV"
                        setStatus "Compact Block: no UV shells detected."
                    )
                    else
                    (
                        local originalCenter = arrangementGroupCenter initialItems
                        local gap = spn_spacing.value
                        local successCount = 0
                        local rescaleOK = true
                        local packData = undefined
                        local oldElementMode = undefined
                        local oldLock = undefined
                        try(oldElementMode = uv.getTVElementMode())catch(oldElementMode = undefined)
                        try(oldLock = uv.getLock())catch(oldLock = undefined)

                        undo "Compact Arrange UV Islands" on
                        (
                            try(uv.setTVElementMode false)catch()
                            try(uv.setLock false)catch()
                            try(uv.setTVSubObjectMode 1)catch()

                            if cb_arrRescale.checked do rescaleOK = rescaleTopologyIslands topologyIslands
                            if cb_arrRotate.checked do rotateTopologyIslandsForArrange topologyIslands orientation

                            local items = buildArrangementItems topologyIslands
                            local sortedItems = sortCompactItems items
                            packData = if cb_fillGaps.checked then (findGapFillPack sortedItems orientation gap) else (findBestCompactPack sortedItems orientation gap)

                            if packData != undefined do
                            (
                                local groupCenterX = if originalCenter == undefined then 0.0 else originalCenter[1]
                                local groupCenterY = if originalCenter == undefined then 0.0 else originalCenter[2]
                                local placements = packData[1]

                                for placement in placements do
                                (
                                    local item = placement[1]
                                    local islandData = item[1]
                                    local bb = item[2]
                                    local targetX = groupCenterX + placement[2]
                                    local targetY = groupCenterY + placement[3]
                                    if moveIslandVerts islandData[1] [targetX - bb[7], targetY - bb[8], 0] do successCount += 1
                                )
                            )

                            if oldLock != undefined do try(uv.setLock oldLock)catch()
                            if oldElementMode != undefined do try(uv.setTVElementMode oldElementMode)catch()
                            if selectionData != undefined do restoreUVSelection selectionData
                        )

                        try(uv.updateMap())catch()
                        try(uv.invalidateView())catch()
                        try(redrawViews())catch()

                        if packData == undefined then
                        (
                            setStatus "Compact Block: could not build a layout."
                        )
                        else
                        (
                            local modeLabel = if orientation == #horizontal then "Compact Block H" else "Compact Block V"
                            local scopeLabel = selectionScopeLabel selectionData
                            local blockW = packData[2]
                            local blockH = packData[3]
                            local fillLabel = if cb_fillGaps.checked then "Fill Gaps" else "Shelves"
                            local optionText = " | " + fillLabel + " | Rotate " + (if cb_arrRotate.checked then "On" else "Off") + " | Rescale " + (if cb_arrRescale.checked then "On" else "Off")
                            if cb_arrRescale.checked and not rescaleOK do optionText += "(failed)"
                            setStatus ((successCount as string) + "/" + (totalCount as string) + " " + scopeLabel + " shells | " + modeLabel + " | " + (formattedPrint blockW format:".3f") + " x " + (formattedPrint blockH format:".3f") + optionText)
                            result = successCount > 0
                        )
                    )
                )

                isBusy = false
                result
            )
        )


        ----------------------------------------------------------------------
        -- NATIVE PACK TOGETHER
        -- Mirrors 3ds Max Arrange Elements > Pack Together behavior:
        --   * selected shells only when there is an active UV selection
        --   * all shells when nothing is selected
        --   * no normalization of the whole result
        --   * honors this tool's Rotate / Rescale / Space controls
        --
        -- Compact Block H remains the custom landscape-biased packer.
        ----------------------------------------------------------------------
        fn nativePackTogether =
        (
            if isBusy then false
            else
            (
                isBusy = true
                uv = resolveUnwrap()
                local result = false

                if ensureUnwrapReady() then
                (
                    local selectionData = getCurrentSelectionAsVertices()
                    local allTopologyIslands = buildAllUVIslands()
                    local topologyIslands = filterTopologyIslandsBySelection allTopologyIslands selectionData
                    local faceSel = topologyFaceSelection topologyIslands
                    local totalCount = topologyIslands.count

                    if totalCount < 1 then
                    (
                        if selectionData != undefined do restoreUVSelection selectionData
                        setStatus "Pack Together: no UV shells detected."
                    )
                    else
                    (
                        local oldPackRescale = undefined
                        local hadExplicitSelection = false
                        if selectionData != undefined and selectionData.count >= 5 and selectionData[5] != undefined do
                            hadExplicitSelection = not selectionData[5].isEmpty

                        try(oldPackRescale = uv.GetPackRescaleCluster())catch(oldPackRescale = undefined)

                        undo "Native Pack Together" on
                        (
                            try
                            (
                                -- Pack Together acts on selected clusters when a
                                -- selection exists, otherwise on every cluster.
                                -- Polygon mode gives Max an unambiguous cluster scope.
                                uv.setTVSubObjectMode 3
                                if hadExplicitSelection then
                                    uv.selectFaces faceSel
                                else
                                    uv.selectFaces #{}

                                -- Match the Arrange Elements switches.
                                try(uv.SetPackRescaleCluster cb_arrRescale.checked)catch()

                                -- method 3 = Unfold3D packer in modern 3ds Max.
                                -- normalize:false is the defining Pack Together behavior.
                                -- fillholes:true lets the native packer use available gaps;
                                -- this is internal to packing and does not alter shell topology.
                                uv.pack 3 spn_spacing.value false cb_arrRotate.checked true

                                result = true
                            )
                            catch
                            (
                                result = false
                            )

                            if oldPackRescale != undefined do try(uv.SetPackRescaleCluster oldPackRescale)catch()
                            if selectionData != undefined do restoreUVSelection selectionData
                        )

                        try(uv.updateMap())catch()
                        try(uv.invalidateView())catch()
                        try(redrawViews())catch()

                        if result then
                        (
                            local scopeLabel = selectionScopeLabel selectionData
                            setStatus ((totalCount as string) + " " + scopeLabel + " shells | Native Pack Together | Rotate " +
                                       (if cb_arrRotate.checked then "On" else "Off") + " | Rescale " +
                                       (if cb_arrRescale.checked then "On" else "Off") + " | Space " +
                                       (formattedPrint spn_spacing.value format:".4f"))
                        )
                        else
                        (
                            setStatus "Pack Together failed."
                            messageBox "3ds Max native Pack Together could not complete on the current UV selection." title:"Unfold UV - Pack Together"
                        )
                    )
                )

                isBusy = false
                result
            )
        )


        -- Auto/captured topology rotations always use the island center.
        fn topologyPivot islandData =
        (
            if islandData == undefined or islandData.count < 1 then undefined
            else centerFromVerts islandData[1]
        )

        fn captureIslands =
        (
            if isBusy then false
            else
            (
                isBusy = true
                clearCapture updateButton:false
                uv = resolveUnwrap()

                local result = false
                if ensureUnwrapReady() then
                (
                    capturedNode = if selection.count == 1 then selection[1] else undefined
                    capturedMode = rb_workMode.state

                    if capturedMode == 1 then
                    (
                        -- AUTO CAPTURE uses the active UV component selection as
                        -- a shell filter.  Partial face/edge/vertex selections are
                        -- promoted to their complete UV shells.  With no active
                        -- UV selection it deliberately falls back to all shells.
                        local selectionData = getCurrentSelectionAsVertices()
                        local allTopologyIslands = buildAllUVIslands()
                        capturedTopologyIslands = filterTopologyIslandsBySelection allTopologyIslands selectionData
                        local scopeLabel = selectionScopeLabel selectionData
                        setStatus ("Scanning " + scopeLabel + " UV shells...")
                        capturedSelectionData = selectionData
                        restoreUVSelection selectionData

                        if capturedTopologyIslands.count > 0 then
                        (
                            chk_capture.state = true
                            chk_capture.text = "Captured"
                            local scopeLabel2 = selectionScopeLabel selectionData
                            setStatus ((capturedTopologyIslands.count as string) + " " + scopeLabel2 + " UV shells captured - ready.")
                            result = true
                        )
                        else
                        (
                            clearCapture updateButton:false
                            chk_capture.state = false
                            messageBox "No valid UV shells could be detected in the active Unwrap." title:"Unfold UV"
                            setStatus "Nothing captured."
                        )
                    )
                    else
                    (
                        -- MANUAL CAPTURE remains one selected reference edge per shell.
                        local subMode = 0
                        try(subMode = uv.getTVSubObjectMode())catch(subMode = 0)
                        if subMode != 2 then
                        (
                            chk_capture.state = false
                            messageBox "Manual mode requires EDGE sub-object mode. Select one reference edge per island, then Capture Islands." title:"Unfold UV"
                            setStatus "Manual capture: Edge mode required."
                        )
                        else if buildReferenceEdges capturedMode then
                        (
                            chk_capture.state = true
                            chk_capture.text = "Captured"
                            setStatus ((referenceEdges.count as string) + " manual islands captured - ready.")
                            result = true
                        )
                        else
                        (
                            clearCapture updateButton:false
                            chk_capture.state = false
                            messageBox "No valid UV edge selection was found." title:"Unfold UV"
                            setStatus "Nothing captured."
                        )
                    )
                )
                else
                (
                    chk_capture.state = false
                )

                isBusy = false
                result
            )
        )

        fn restoreCapturedSelection =
        (
            if uv != undefined do
            (
                if capturedMode == 1 and capturedSelectionData != undefined then
                    restoreUVSelection capturedSelectionData
                else if capturedEdges != undefined do
                    try(uv.selectEdges capturedEdges)catch()
            )
        )

        fn rotateCaptured angleDeg =
        (
            if captureStillValid() then
            (
                local successCount = 0

                if capturedMode == 1 then
                (
                    local oldElementMode = undefined
                    local oldLock = undefined
                    try(oldElementMode = uv.getTVElementMode())catch(oldElementMode = undefined)
                    try(oldLock = uv.getLock())catch(oldLock = undefined)

                    undo "Unfold UV" on
                    (
                        try(uv.setTVElementMode false)catch()
                        try(uv.setLock false)catch()
                        try(uv.setTVSubObjectMode 1)catch()

                        for islandData in capturedTopologyIslands do
                        (
                            local pivot = topologyPivot islandData
                            if rotateIslandVerts islandData[1] (degToRad angleDeg) pivot do successCount += 1
                        )

                        if oldLock != undefined do try(uv.setLock oldLock)catch()
                        if oldElementMode != undefined do try(uv.setTVElementMode oldElementMode)catch()
                        restoreCapturedSelection()
                    )
                    setStatus ((successCount as string) + "/" + (capturedTopologyIslands.count as string) + " islands rotated " + (formattedPrint angleDeg format:".1f") + " deg.")
                )
                else
                (
                    undo "Unfold UV" on
                    (
                        for refEdge in referenceEdges do
                        (
                            if rotateIsland refEdge (degToRad angleDeg) do successCount += 1
                        )
                        restoreCapturedSelection()
                    )
                    setStatus ((successCount as string) + "/" + (referenceEdges.count as string) + " islands rotated " + (formattedPrint angleDeg format:".1f") + " deg.")
                )
            )
        )

        -- Pro rotation action:
        -- 1) If Capture Islands is active, rotate the captured shells.
        -- 2) Otherwise rotate the LIVE UV selection.
        -- 3) Auto mode with no active UV selection deliberately rotates all shells,
        --    matching the tool's existing selection-scope rule.
        fn rotateCurrentSelection angleDeg =
        (
            if isBusy then false
            else
            (
                isBusy = true
                uv = resolveUnwrap()
                local result = false

                if ensureUnwrapReady() then
                (
                    local subMode = 0
                    try(subMode = uv.getTVSubObjectMode())catch(subMode = 0)

                    if rb_workMode.state == 1 then
                    (
                        local selectionData = getCurrentSelectionAsVertices()
                        local allTopologyIslands = buildAllUVIslands()
                        local topologyIslands = filterTopologyIslandsBySelection allTopologyIslands selectionData
                        local scopeLabel = selectionScopeLabel selectionData
                        local totalCount = topologyIslands.count
                        local successCount = 0
                        local oldElementMode = undefined
                        local oldLock = undefined

                        try(oldElementMode = uv.getTVElementMode())catch(oldElementMode = undefined)
                        try(oldLock = uv.getLock())catch(oldLock = undefined)

                        if totalCount < 1 then
                        (
                            if selectionData != undefined do restoreUVSelection selectionData
                            messageBox "No UV shells could be detected in the active Unwrap." title:"Unfold UV"
                            setStatus "Rotate: no UV shells detected."
                        )
                        else
                        (
                            undo "Unfold UV" on
                            (
                                try(uv.setTVElementMode false)catch()
                                try(uv.setLock false)catch()
                                try(uv.setTVSubObjectMode 1)catch()

                                for islandData in topologyIslands do
                                (
                                    local pivot = topologyPivot islandData
                                    if rotateIslandVerts islandData[1] (degToRad angleDeg) pivot do successCount += 1
                                )

                                if oldLock != undefined do try(uv.setLock oldLock)catch()
                                if oldElementMode != undefined do try(uv.setTVElementMode oldElementMode)catch()
                                if selectionData != undefined do restoreUVSelection selectionData
                            )

                            setStatus ("Rotate: " + (successCount as string) + "/" + (totalCount as string) + " " + scopeLabel + " shells | " + (formattedPrint angleDeg format:".1f") + " deg.")
                            result = successCount > 0
                        )
                    )
                    else
                    (
                        -- Manual mode rotates each island around the center of its
                        -- currently selected reference edge.
                        if subMode != 2 then
                        (
                            messageBox "Manual mode uses selected UV edges. Switch the UV Editor to EDGE mode and select one reference edge per island." title:"Unfold UV"
                            setStatus "Manual rotate: Edge mode required."
                        )
                        else
                        (
                            local originalSelection = undefined
                            try(originalSelection = copy (uv.getSelectedEdges()))catch(originalSelection = undefined)

                            if originalSelection == undefined or originalSelection.isEmpty then
                            (
                                messageBox "Select one UV reference edge on each island you want to rotate." title:"Unfold UV"
                                setStatus "Manual rotate: no UV edge selection."
                            )
                            else
                            (
                                local directRefs = buildDirectReferenceEdges originalSelection
                                local totalCount = directRefs.count
                                local successCount = 0

                                undo "Unfold UV" on
                                (
                                    for refEdge in directRefs do
                                    (
                                        if rotateIsland refEdge (degToRad angleDeg) do successCount += 1
                                    )
                                    try(uv.selectEdges originalSelection)catch()
                                )

                                setStatus ("Manual rotate: " + (successCount as string) + "/" + (totalCount as string) + " islands | " + (formattedPrint angleDeg format:".1f") + " deg.")
                                result = successCount > 0
                            )
                        )
                    )
                )

                isBusy = false
                result
            )
        )

        fn rotatePro angleDeg =
        (
            -- Capture remains useful for repeated rotations, but it is no longer
            -- mandatory.  If the capture is stale, clear it and use the live
            -- selection instead of making the buttons appear dead.
            if chk_capture.state then
            (
                if captureStillValid() then
                (
                    rotateCaptured angleDeg
                )
                else
                (
                    clearCapture()
                    rotateCurrentSelection angleDeg
                )
            )
            else
            (
                rotateCurrentSelection angleDeg
            )
        )

        fn alignCurrentSelection axisMode =
        (
            if isBusy then false
            else
            (
                isBusy = true
                uv = resolveUnwrap()
                local result = false

                if ensureUnwrapReady() then
                (
                    local subMode = 0
                    try(subMode = uv.getTVSubObjectMode())catch(subMode = 0)

                    if rb_workMode.state == 1 then
                    (
                        -- AUTO uses the ACTIVE UV selection as a shell filter.
                        -- Any selected face/element/edge/vertex promotes to its full
                        -- UV shell.  Unselected shells remain untouched.  If there
                        -- is no active UV selection, Auto deliberately processes all
                        -- shells to preserve the global workflow.
                        local selectionData = getCurrentSelectionAsVertices()
                        local allTopologyIslands = buildAllUVIslands()
                        local topologyIslands = filterTopologyIslandsBySelection allTopologyIslands selectionData
                        local scopeLabel = selectionScopeLabel selectionData

                        setStatus ("Auto: scanning " + scopeLabel + " UV shells...")

                        local totalCount = topologyIslands.count
                        local successCount = 0
                        local oldElementMode = undefined
                        local oldLock = undefined

                        try(oldElementMode = uv.getTVElementMode())catch(oldElementMode = undefined)
                        try(oldLock = uv.getLock())catch(oldLock = undefined)

                        if totalCount < 1 then
                        (
                            if selectionData != undefined do restoreUVSelection selectionData
                            messageBox "No UV shells could be detected in the active Unwrap." title:"Unfold UV"
                            setStatus "Auto: no UV shells detected."
                        )
                        else
                        (
                            undo "Auto Orient UV" on
                            (
                                try(uv.setTVElementMode false)catch()
                                try(uv.setLock false)catch()
                                try(uv.setTVSubObjectMode 1)catch()

                                for islandData in topologyIslands do
                                (
                                    if alignTopologyIslandCompact islandData axisMode do successCount += 1
                                )

                                if oldLock != undefined do try(uv.setLock oldLock)catch()
                                if oldElementMode != undefined do try(uv.setTVElementMode oldElementMode)catch()
                                restoreUVSelection selectionData
                            )

                            local axisText = if axisMode == #horizontal then "Horizontal" else "Vertical"
                            setStatus ("Auto: " + (successCount as string) + "/" + (totalCount as string) + " " + scopeLabel + " UV shells -> " + axisText + ".")
                            result = (successCount > 0)
                        )
                    )
                    else
                    (
                        -- MANUAL remains edge-driven: one selected reference edge per island.
                        if subMode != 2 then
                        (
                            messageBox "Manual mode uses selected UV edges. Switch the Unwrap UV Editor to EDGE mode, select one reference edge per island, then click Horizontal or Vertical." title:"Unfold UV"
                            setStatus "Manual: Edge sub-object mode required."
                        )
                        else
                        (
                            local originalSelection = undefined
                            try(originalSelection = uv.getSelectedEdges())catch(originalSelection = undefined)

                            if originalSelection == undefined or originalSelection.isEmpty then
                            (
                                messageBox "Select one UV reference edge on each island you want to align." title:"Unfold UV"
                                setStatus "Manual: no UV edge selection."
                            )
                            else
                            (
                                local directRefs = buildDirectReferenceEdges originalSelection
                                local totalCount = directRefs.count
                                local successCount = 0

                                undo "Align UV" on
                                (
                                    for refEdge in directRefs do
                                    (
                                        if alignIsland refEdge axisMode do successCount += 1
                                    )
                                    try(uv.selectEdges originalSelection)catch()
                                )

                                local axisText = if axisMode == #horizontal then "Horizontal" else "Vertical"
                                setStatus ("Manual: " + (successCount as string) + "/" + (totalCount as string) + " islands -> " + axisText + ".")
                                result = (successCount > 0)
                            )
                        )
                    )
                )

                isBusy = false
                result
            )
        )

        ----------------------------------------------------------------------
        -- UNFOLD3D V4 - EXISTING UV SHELL BOUNDARIES ONLY
        ----------------------------------------------------------------------
        fn getUnfoldTargetIslands selectionData =
        (
            local allTopologyIslands = buildAllUVIslands()
            if allTopologyIslands == undefined or allTopologyIslands.count < 1 then #()
            else filterTopologyIslandsBySelection allTopologyIslands selectionData
        )

        -- Return the OPEN UV edges that form one shell's existing boundary.
        -- openEdgeSelect() has a long-standing behavior where the seed edge can
        -- remain in the selection, so we subtract each seed and union only the
        -- open edges discovered around it.  islandData[2] already contains the
        -- expected number of UV boundary edge pairs, allowing an early exit.
        fn getIslandOpenUVEdges islandData =
        (
            local openEdges = #{}
            if islandData == undefined or islandData.count < 3 then return openEdges
            if islandData[2] == undefined or islandData[2].count < 1 then return openEdges

            local faceSet = islandData[3]
            local shellEdges = #{}
            local expectedOpen = islandData[2].count

            try
            (
                uv.setTVSubObjectMode 3
                uv.selectFaces faceSet
                uv.faceToEdgeSelect()
                shellEdges = copy (uv.getSelectedEdges())
            )
            catch(shellEdges = #{})

            if shellEdges == undefined or shellEdges.isEmpty then return openEdges

            for edgeID in shellEdges while openEdges.numberSet < expectedOpen do
            (
                local seed = #{edgeID}
                try
                (
                    uv.setTVSubObjectMode 2
                    uv.selectEdges seed
                    uv.openEdgeSelect()
                    local discovered = copy (uv.getSelectedEdges())
                    if discovered != undefined do
                    (
                        discovered = discovered - seed
                        if not discovered.isEmpty do openEdges += discovered
                    )
                )
                catch()
            )

            openEdges
        )

        fn restoreIslandCenter islandData oldCenter =
        (
            if islandData == undefined or oldCenter == undefined then false
            else
            (
                local newCenter = centerFromVerts islandData[1]
                if newCenter == undefined then false
                else
                (
                    local offset = oldCenter - newCenter
                    if (distance oldCenter newCenter) > 0.00000001 then moveIslandVerts islandData[1] offset else true
                )
            )
        )

        fn getAllUVFaces =
        (
            local numFaces = 0
            try(numFaces = uv.numberPolygons())catch(numFaces = 0)
            local allFaces = #{}
            if numFaces > 0 do
            (
                allFaces.count = numFaces
                allFaces = -allFaces
            )
            allFaces
        )

        -- Unfold deliberately does NOT invent seams.  The last Auto Seam analysis
        -- scope is preferred after Preview/Apply so the selected preview edges do
        -- not accidentally reduce the solve to only faces touching those edges.
        fn getExplicitUnfoldFaceScope selectionData =
        (
            local node = activeUnwrapNode()
            if seamAnalysisValid and seamAnalysisNode == node and seamTargetFaces != undefined and not seamTargetFaces.isEmpty then
            (
                copy seamTargetFaces
            )
            else if selectionData != undefined and selectionData.count >= 4 and selectionData[1] == 3 and not selectionData[4].isEmpty then
            (
                copy selectionData[4]
            )
            else
            (
                getAllUVFaces()
            )
        )

        fn runUnfold3D optimizeOnly:false =
        (
            if isBusy then false
            else
            (
                isBusy = true
                uv = resolveUnwrap()
                local result = false
                local selectionData = undefined

                if ensureUnwrapReady() then
                (
                    selectionData = getCurrentSelectionAsVertices()
                    local faceSel = getExplicitUnfoldFaceScope selectionData

                    if faceSel == undefined or faceSel.isEmpty then
                    (
                        setStatus "Unfold: no faces available."
                    )
                    else
                    (
                        -- Keep the existing Unfold3D solve path, but do not require
                        -- a Peel/Pelt seam set first. Native Unfold3D can use existing
                        -- UV Map Seams (green seams) directly.
                        local canRun = true

                        if canRun do
                        (
                            local oldElementMode = undefined
                            local oldLock = undefined
                            try(oldElementMode = uv.getTVElementMode())catch(oldElementMode = undefined)
                            try(oldLock = uv.getLock())catch(oldLock = undefined)

                            try
                            (
                                local undoLabel = if optimizeOnly then "Optimize UVs" else "Unfold From Seams"
                                undo undoLabel on
                                (
                                    try(uv.setTVElementMode false)catch()
                                    try(uv.setLock false)catch()
                                    uv.setTVSubObjectMode 3
                                    uv.selectFaces faceSel

                                    if optimizeOnly then
                                    (
                                        uv.Unfold3DOptimize()
                                    )
                                    else
                                    (
                                        uv.Unfold3DSolve()
                                        uv.selectFaces faceSel
                                        uv.Unfold3DOptimize()
                                    )

                                    if oldLock != undefined do try(uv.setLock oldLock)catch()
                                    if oldElementMode != undefined do try(uv.setTVElementMode oldElementMode)catch()
                                    if selectionData != undefined do restoreUVSelection selectionData
                                    try(uv.updateMap())catch()
                                    try(uv.invalidateView())catch()
                                    try(redrawViews())catch()
                                )
                                result = true
                                if optimizeOnly then
                                    setStatus ("Optimize: " + (faceSel.numberSet as string) + " faces.")
                                else
                                    setStatus ("Unfold: " + (faceSel.numberSet as string) + " faces from explicit seams.")
                            )
                            catch
                            (
                                if oldLock != undefined do try(uv.setLock oldLock)catch()
                                if oldElementMode != undefined do try(uv.setTVElementMode oldElementMode)catch()
                                if selectionData != undefined do restoreUVSelection selectionData
                                result = false
                                messageBox ((if optimizeOnly then "Optimize failed.

" else "Unfold failed.

") + getCurrentException()) title:"Unfold UV - Unfold"
                            )
                        )
                    )
                )

                if selectionData != undefined do restoreUVSelection selectionData
                isBusy = false
                result
            )
        )

        -- Convert the ACTIVE live UV component selection to texture polygons,
        -- WITHOUT promoting it to complete UV shells. Used by Straighten UV.
        fn getActiveSelectionFaces selectionData =
        (
            local faces = #{}
            if selectionData == undefined or selectionData.count < 5 then return faces

            local subMode = selectionData[1]
            try
            (
                case subMode of
                (
                    1:
                    (
                        if not selectionData[2].isEmpty do
                        (
                            uv.setTVSubObjectMode 1
                            uv.selectVertices selectionData[2]
                            uv.vertToFaceSelect()
                            faces = copy (uv.getSelectedFaces())
                        )
                    )
                    2:
                    (
                        if not selectionData[3].isEmpty do
                        (
                            uv.setTVSubObjectMode 2
                            uv.selectEdges selectionData[3]
                            uv.edgeToFaceSelect()
                            faces = copy (uv.getSelectedFaces())
                        )
                    )
                    3:
                    (
                        faces = copy selectionData[4]
                    )
                )
            )
            catch(faces = #{})

            faces
        )

        ----------------------------------------------------------------------
        -- Shared seam-pair helpers
        -- Used by the native seam worker mapper.
        ----------------------------------------------------------------------
        fn seamPairExists pair pairArray =
        (
            local found = false
            if pair != undefined and pair.count >= 2 do
            (
                for p in pairArray while not found do
                (
                    if p[1] == pair[1] and p[2] == pair[2] do found = true
                )
            )
            found
        )

        fn seamAppendUniquePair pair pairArray =
        (
            if pair != undefined and pair.count >= 2 and pair[1] > 0 and pair[2] > 0 do
            (
                if not (seamPairExists pair pairArray) do append pairArray pair
            )
            pairArray
        )


        ----------------------------------------------------------------------
        -- NATIVE AUTO SEAM - Feature-Aware professional planner
        --
        -- The external worker receives only a temporary triangulated copy.
        -- It returns geometry-vertex PAIRS for structural seam edges selected by the native feature-aware planner.
        -- The Max model is never triangulated or modified by Generate/Preview.
        ----------------------------------------------------------------------
        fn nativeAutoSeamFindWorker =
        (
            local candidates = #()
            local srcFile = undefined
            try(srcFile = getSourceFileName())catch(srcFile = undefined)
            if srcFile != undefined and srcFile != "" do append candidates ((getFilenamePath srcFile) + "RotateUV_AutoSeam.exe")
            try(append candidates ((getDir #userScripts) + "\\UnfoldUV\\RotateUV_AutoSeam.exe"))catch()
            try(append candidates ((getDir #scripts) + "\\UnfoldUV\\RotateUV_AutoSeam.exe"))catch()
            for p in candidates do if p != undefined and doesFileExist p do return p
            undefined
        )

        -- V4.1 Candidate: Use Unwrap's actual geometry face loops as the
        -- worker's OBJ faces, not the hidden triangles produced by snapshotAsMesh.
        -- The snapshot supplies only the corresponding evaluated vertex positions.
        -- This prevents choosing an internal quad triangulation diagonal as a
        -- seam that Max cannot select in the live Unwrap UVW polygon topology.
        -- The worker triangulates n-gons internally and retains original borders.
        fn nativeAutoSeamExportOBJ outPath =
        (
            local node = activeUnwrapNode()
            if node == undefined then return #(false, "Select exactly one object with Unwrap UVW.", 0, 0)

            local m = undefined
            try(m = snapshotAsMesh node)catch(m = undefined)
            if m == undefined then return #(false, "Could not create a temporary mesh snapshot.", 0, 0)
            local nv = 0
            local nf = 0
            try(nv = getNumVerts m)catch(nv = 0)
            try(nf = getNumFaces m)catch(nf = 0)
            if nv < 3 or nf < 1 then
            (
                try(delete m)catch()
                return #(false, "The mesh has no usable triangles.", nv, nf)
            )

            local polyCount = 0
            try(polyCount = uv.numberPolygons())catch(polyCount = 0)
            if polyCount < 1 then
            (
                try(delete m)catch()
                return #(false, "Unwrap UVW has no geometry polygons.", nv, nf)
            )
            local polygonLoops = #()
            local allGood = true
            local failure = ""
            local fanTris = 0
            for f = 1 to polyCount while allGood do
            (
                local n = 0
                try(n = uv.numberPointsInFace f)catch(n = 0)
                if n < 3 then
                (
                    allGood = false
                    failure = "An Unwrap geometry polygon has fewer than three corners."
                )
                else
                (
                    local vs = #()
                    for k = 1 to n while allGood do
                    (
                        local g = 0
                        try(g = uv.getVertexGeomIndexFromFace f k)catch(g = 0)
                        if g < 1 or g > nv then
                        (
                            allGood = false
                            failure = "Unwrap geometry vertex indices do not match the evaluated mesh."
                        )
                        else if (findItem vs g) > 0 then
                        (
                            allGood = false
                            failure = "An Unwrap polygon contains repeated geometry vertices."
                        )
                        else append vs g
                    )
                    if allGood do
                    (
                        append polygonLoops vs
                        fanTris += n - 2
                    )
                )
            )
            -- A fundamental mismatch here indicates a modifier-stack change.
            -- Refuse to emit misleading seam IDs instead of silently dropping cuts.
            if not allGood then
            (
                try(delete m)catch()
                return #(false, failure, nv, nf)
            )
            if fanTris < 1 then
            (
                try(delete m)catch()
                return #(false, "No triangulatable Unwrap geometry polygons.", nv, nf)
            )

            -- Guard against badly mismatched vertex numbering: compare the
            -- aggregate area of the snapshot triangles against face-loop fans
            -- assembled from the same snapshot vertex positions.
            local snapshotArea = 0.0
            for f = 1 to nf do
            (
                local tri = getFace m f
                local a = getVert m (tri.x as integer)
                local b = getVert m (tri.y as integer)
                local c = getVert m (tri.z as integer)
                snapshotArea += 0.5 * (length (cross (b-a) (c-a)))
            )
            local polyArea = 0.0
            for vs in polygonLoops do
            (
                local a = getVert m vs[1]
                for k = 2 to (vs.count - 1) do
                (
                    local b = getVert m vs[k]
                    local c = getVert m vs[k+1]
                    polyArea += 0.5 * (length (cross (b-a) (c-a)))
                )
            )
            if (snapshotArea <= 0.0 or polyArea <= 0.0 or ((abs (snapshotArea - polyArea)) > (snapshotArea * 0.05))) then
            (
                try(delete m)catch()
                return #(false, "Snapshot/Unwrap polygon geometry mismatch. No seams generated.", nv, nf)
            )

            local out = undefined
            try(out = createFile outPath)catch(out = undefined)
            if out == undefined then
            (
                try(delete m)catch()
                return #(false, "Could not create temporary OBJ.", nv, nf)
            )
            local writeOK = true
            try
            (
                for i = 1 to nv do
                (
                    local p = getVert m i
                    format "v % % %\n" p.x p.y p.z to:out
                )
                for vs in polygonLoops do
                (
                    format "f" to:out
                    for g in vs do format " %" g to:out
                    format "\n" to:out
                )
            )
            catch(writeOK = false)
            try(close out)catch()
            try(delete m)catch()
            if not writeOK then
            (
                try(deleteFile outPath)catch()
                return #(false, "Could not export Unwrap native polygon topology.", nv, nf)
            )
            #(true, "Native polygon input, " + polyCount as string + " faces", nv, fanTris)
        )

        fn nativeAutoSeamReadResult resultPath =
        (
            local inp = undefined
            try(inp = openFile resultPath)catch(inp = undefined)
            if inp == undefined then return #(false, "Native worker did not create a readable seam result.", #(), 0, 0, 0)

            local first = readLine inp
            local ft = if first != undefined then filterString first " \t" else #()
            if ft.count < 2 or ft[1] != "RUVSEAM" then
            (
                try(close inp)catch()
                return #(false, "Malformed native seam result header.", #(), 0, 0, 0)
            )

            local pairs = #()
            local components = 0
            local failedComponents = 0
            local unmatchedTriangles = 0
            while not (eof inp) do
            (
                local line = readLine inp
                if line != undefined do
                (
                    local t = filterString line " \t"
                    if t.count > 0 do
                    (
                        case t[1] of
                        (
                            "COMPONENTS": if t.count >= 2 do components = t[2] as integer
                            "FAILED_COMPONENTS": if t.count >= 2 do failedComponents = t[2] as integer
                            "UNMATCHED_TRIANGLES": if t.count >= 2 do unmatchedTriangles = t[2] as integer
                            "SEAM":
                            (
                                if t.count >= 3 do
                                (
                                    local a = t[2] as integer
                                    local b = t[3] as integer
                                    local lo = if a < b then a else b
                                    local hi = if a < b then b else a
                                    seamAppendUniquePair #(lo,hi) pairs
                                )
                            )
                        )
                    )
                )
            )
            try(close inp)catch()
            #(true, "", pairs, components, failedComponents, unmatchedTriangles)
        )

        -- Stage 3.1: record complete correspondence, not just the number of UV edges.
        -- The worker emits geometric vertex pairs. Unwrap UVW exposes the UV
        -- face/TV-edge representation, which may contain duplicated UV vertices.
        -- Never apply a truncated proposal as though it were a valid seam net.
        fn seamMapCoverageOK geomPairs =
        (
            if geomPairs == undefined or geomPairs.count == 0 then false
            else if seamMapGeomMatches < geomPairs.count then false
            else if seamMapExpectedTVPairs == 0 then false
            else (seamMapFoundTVPairs >= seamMapExpectedTVPairs)
        )

        fn nativeAutoSeamMapGeomPairs geomPairs =
        (
            seamSuggestedUVEdges = #{}
            seamMapGeomMatches = 0
            seamMapExpectedTVPairs = 0
            seamMapFoundTVPairs = 0
            if geomPairs == undefined or geomPairs.count < 1 then return 0

            local numFaces = 0
            try(numFaces = uv.numberPolygons())catch(numFaces = 0)
            if numFaces < 1 then return 0

            local targetFaces = #{}
            local candidateTVPairs = #()
            local matchedGeomPairs = #()
            for f = 1 to numFaces do
            (
                targetFaces[f] = true
                local n = 0
                try(n = uv.numberPointsInFace f)catch(n = 0)
                if n > 1 do
                (
                    for k = 1 to n do
                    (
                        local k2 = if k == n then 1 else k + 1
                        local g1 = 0
                        local g2 = 0
                        local tv1 = 0
                        local tv2 = 0
                        try(g1 = uv.getVertexGeomIndexFromFace f k)catch(g1 = 0)
                        try(g2 = uv.getVertexGeomIndexFromFace f k2)catch(g2 = 0)
                        if g1 > 0 and g2 > 0 and g1 != g2 do
                        (
                            local glo = if g1 < g2 then g1 else g2
                            local ghi = if g1 < g2 then g2 else g1
                            if seamPairExists #(glo,ghi) geomPairs do
                            (
                                seamAppendUniquePair #(glo,ghi) matchedGeomPairs
                                try(tv1 = uv.getVertexIndexFromFace f k)catch(tv1 = 0)
                                try(tv2 = uv.getVertexIndexFromFace f k2)catch(tv2 = 0)
                                if tv1 > 0 and tv2 > 0 and tv1 != tv2 do
                                (
                                    local tlo = if tv1 < tv2 then tv1 else tv2
                                    local thi = if tv1 < tv2 then tv2 else tv1
                                    seamAppendUniquePair #(tlo,thi) candidateTVPairs
                                )
                            )
                        )
                    )
                )
            )
            seamMapGeomMatches = matchedGeomPairs.count
            seamMapExpectedTVPairs = candidateTVPairs.count

            local allUVEdges = #{}
            try
            (
                uv.setTVSubObjectMode 3
                uv.selectFaces targetFaces
                uv.faceToEdgeSelect()
                allUVEdges = copy (uv.getSelectedEdges())
            )
            catch(allUVEdges = #{})

            local foundTVPairs = #()
            if not allUVEdges.isEmpty and candidateTVPairs.count > 0 do
            (
                for eid in allUVEdges do
                (
                    local edgeVerts = #()
                    try
                    (
                        -- Important: the conversion can leave the modifier in
                        -- vertex mode. Restore edge mode and clear old UV vertex
                        -- selections before inspecting EACH edge. Without this,
                        -- an edge can report >2 vertices and be silently skipped.
                        uv.setTVSubObjectMode 1
                        uv.selectVertices #{}
                        uv.setTVSubObjectMode 2
                        uv.selectEdges #{eid}
                        uv.edgeToVertSelect()
                        edgeVerts = uv.getSelectedVertices() as array
                    )
                    catch(edgeVerts = #())
                    if edgeVerts.count == 2 do
                    (
                        local lo = if edgeVerts[1] < edgeVerts[2] then edgeVerts[1] else edgeVerts[2]
                        local hi = if edgeVerts[1] < edgeVerts[2] then edgeVerts[2] else edgeVerts[1]
                        if seamPairExists #(lo,hi) candidateTVPairs do
                        (
                            seamSuggestedUVEdges[eid] = true
                            seamAppendUniquePair #(lo,hi) foundTVPairs
                        )
                    )
                )
            )
            seamMapFoundTVPairs = foundTVPairs.count
            seamTargetFaces = targetFaces
            seamSuggestedUVEdges.numberSet
        )

        fn runNativeAutoSeam =
        (
            if isBusy then false
            else
            (
                isBusy = true
                uv = resolveUnwrap()
                local result = false
                local selectionData = undefined

                if ensureUnwrapReady() then
                (
                    selectionData = getCurrentSelectionAsVertices()
                    local worker = nativeAutoSeamFindWorker()
                    if worker == undefined then
                    (
                        messageBox (
                            "RotateUV_AutoSeam.exe was not found.\n\n" +
                            "Build the supplied RotateUV V3.4 GitHub project, then place RotateUV_AutoSeam.exe beside this .ms/.mcr file."
                        ) title:"Unfold UV - Auto Seam"
                        setStatus "AUTO SEAM: native worker not found."
                    )
                    else
                    (
                        local tempDir = (getDir #temp) + "\\RotateUVAutoSeam\\"
                        makeDir tempDir all:true
                        local tag = (timestamp()) as string
                        local inPath = tempDir + "seam_" + tag + ".obj"
                        local outPath = tempDir + "seam_" + tag + ".seams"
                        local logPath = tempDir + "seam_" + tag + ".log"

                        setStatus "AUTO SEAM: exporting temporary mesh..."
                        local exp = nativeAutoSeamExportOBJ inPath
                        if not exp[1] then
                        (
                            messageBox ("Auto Seam export failed.\n\n" + exp[2]) title:"Unfold UV - Auto Seam"
                            setStatus "AUTO SEAM: export failed."
                        )
                        else
                        (
                            local exitCode = -1
                            local cmd = "\"" + worker + "\" \"" + inPath + "\" \"" + outPath + "\" > \"" + logPath + "\" 2>&1"
                            setStatus "AUTO SEAM: planning Professional Minimal Seams..."
                            try(HiddenDOSCommand cmd startpath:(getFilenamePath worker) prompt:"Unfold UV - optimizing native seams..." exitCode:&exitCode)catch(exitCode = -999)

                            if exitCode != 0 or not doesFileExist outPath then
                            (
                                local detail = "Worker exit code: " + exitCode as string
                                if doesFileExist logPath do detail += "\n\nLog: " + logPath
                                messageBox ("Native Auto Seam failed.\n\n" + detail) title:"Unfold UV - Auto Seam"
                                setStatus "AUTO SEAM: worker failed."
                            )
                            else
                            (
                                local parsed = nativeAutoSeamReadResult outPath
                                if parsed[1] then
                                (
                                    seamSuggestedGeomPairs = parsed[3]
                                    local mappedCount = nativeAutoSeamMapGeomPairs seamSuggestedGeomPairs
                                    seamAnalysisNode = activeUnwrapNode()
                                    local nFaces = 0
                                    try(nFaces = uv.numberPolygons())catch(nFaces = 0)
                                    seamAnalysisFaceCount = nFaces
                                    seamAnalysisValid = (seamMapCoverageOK seamSuggestedGeomPairs)
                                    result = seamAnalysisValid

                                    if seamAnalysisValid then
                                    (
                                        local warn = ""
                                        if parsed[5] > 0 do warn += " | " + parsed[5] as string + " component fail"
                                        if parsed[6] > 0 do warn += " | " + parsed[6] as string + " unmatched tri"
                                        setStatus ("AUTO SEAM: " + mappedCount as string + " Max edges | " + parsed[3].count as string + " structural cuts" + warn)
                                    )
                                    else
                                    (
                                        local detail = "Worker proposed " + (seamSuggestedGeomPairs.count as string) + " geometric seam edges.\n" + \
                                                       "Found in UV geometry: " + (seamMapGeomMatches as string) + ".\n" + \
                                                       "UV edge pairs found: " + (seamMapFoundTVPairs as string) + " / " + (seamMapExpectedTVPairs as string) + ".\n\n" + \
                                                       "An incomplete seam network was rejected to avoid broken or fragmented UV seams. " + \
                                                       "Check modifier-stack topology / vertex numbering. Your previous seams were not replaced."
                                        seamSuggestedUVEdges = #{}
                                        setStatus "AUTO SEAM: mapping incomplete; no seams applied."
                                        messageBox detail title:"Unfold UV - V4.1 Native Polygon Mapping"
                                    )
                                )
                                else
                                (
                                    messageBox ("Auto Seam result could not be read.\n\n" + parsed[2]) title:"Unfold UV - Auto Seam"
                                    setStatus "AUTO SEAM: result parse failed."
                                )
                            )
                        )

                        try(deleteFile inPath)catch()
                        try(deleteFile outPath)catch()
                        if result do try(deleteFile logPath)catch()
                    )
                )

                if selectionData != undefined do restoreUVSelection selectionData
                isBusy = false
                result
            )
        )

        fn seamAnalyze =
        (
            runNativeAutoSeam()
        )

        fn seamPreview =
        (
            local node = activeUnwrapNode()
            if not seamAnalysisValid or seamAnalysisNode != node then
            (
                setStatus "AUTO SEAM: Generate first."
                false
            )
            else if seamSuggestedUVEdges.isEmpty then
            (
                setStatus "AUTO SEAM: no proposed edges."
                false
            )
            else if not ensureUnwrapReady() then false
            else
            (
                local ok = true
                try
                (
                    uv.setTVSubObjectMode 2
                    uv.selectEdges seamSuggestedUVEdges
                    try(uv.setPeltAlwaysShowSeams true)catch()
                )
                catch(ok = false)
                if ok then setStatus ("Preview: " + seamSuggestedUVEdges.numberSet as string + " seam edges | native optimized proposal.")
                else setStatus "Preview failed."
                ok
            )
        )

        fn seamApply =
        (
            local node = activeUnwrapNode()
            if not seamAnalysisValid or seamAnalysisNode != node then
            (
                setStatus "AUTO SEAM: Generate first."
                false
            )
            else if seamSuggestedGeomPairs == undefined or seamSuggestedGeomPairs.count < 1 then
            (
                setStatus "AUTO SEAM: nothing to apply."
                false
            )
            else if not ensureUnwrapReady() then false
            else
            (
                local ok = true
                local appliedCount = 0
                local confirmedCount = 0
                local selectionData = getCurrentSelectionAsVertices()

                undo "Apply Auto Seams" on
                (
                    try
                    (
                        -- IMPORTANT: do NOT reset UVWs here.  Reset UVWs destroys
                        -- the current UV topology and displays Max's destructive
                        -- confirmation dialog.  Instead, remap the worker's geometry
                        -- edge proposal against the CURRENT UV topology and replace
                        -- the existing Peel/Pelt seam set directly.
                        appliedCount = nativeAutoSeamMapGeomPairs seamSuggestedGeomPairs

                        if (not (seamMapCoverageOK seamSuggestedGeomPairs)) or appliedCount < 1 or seamSuggestedUVEdges == undefined or seamSuggestedUVEdges.isEmpty then
                        (
                            ok = false
                        )
                        else
                        (
                            uv.setTVSubObjectMode 2
                            uv.selectEdges seamSuggestedUVEdges

                            -- true = REPLACE the existing seam set; it does not add
                            -- these edges to stale seams from a previous operation.
                            uv.peltEdgeSelToSeam true
                            try(uv.setPeltAlwaysShowSeams true)catch()

                            local confirmed = #{}
                            try(confirmed = copy (uv.getPeltSelectedSeams()))catch(confirmed = #{})
                            confirmedCount = confirmed.numberSet
                            if confirmedCount < 1 do ok = false

                            try(uv.updateMap())catch()
                            try(uv.invalidateView())catch()
                            try(redrawViews())catch()
                        )
                    )
                    catch
                    (
                        ok = false
                    )

                    -- Applying seams should not unexpectedly leave the user in a
                    -- different UV sub-object selection mode.
                    if selectionData != undefined do restoreUVSelection selectionData
                )

                if ok then
                    setStatus ("Applied " + confirmedCount as string + " replacement seams. UV mapping preserved. Now press Unfold.")
                else
                (
                    setStatus "Apply seams failed."
                    messageBox "Unfold UV could not replace the Peel/Pelt seam set with the analyzed proposal. The UV mapping was NOT reset. Undo is available for this Apply operation." title:"Unfold UV - Auto Seam"
                )
                ok
            )
        )

        ----------------------------------------------------------------------
        -- PRO QUAD-GRID STRAIGHTENER
        --
        -- A valid patch must be topologically rectangular:
        --   * quads only
        --   * one simple boundary loop
        --   * exactly four grid corners
        --   * opposite boundary sides have matching segment counts
        --
        -- The target grid is axis-aligned, but row/column spacing is derived
        -- from corresponding 3D edge lengths when geometry lookup is available.
        -- Total current UV area is preserved approximately, so Straighten does
        -- not arbitrarily normalize the shell scale / texel density.
        ----------------------------------------------------------------------

        fn splitFaceSelectionUVComponents faceSel =
        (
            local components = #()
            if faceSel == undefined or faceSel.isEmpty then return components

            local numFaces = 0
            try(numFaces = uv.numberPolygons())catch(numFaces = 0)
            if numFaces < 1 then return components

            local faceAdj = for i = 1 to numFaces collect #{}
            local edgeRecords = #()

            for f in faceSel do
            (
                local nPts = 0
                try(nPts = uv.numberPointsInFace f)catch(nPts = 0)
                if nPts > 1 do
                (
                    local tvs = #()
                    for k = 1 to nPts do
                    (
                        local tv = 0
                        try(tv = uv.getVertexIndexFromFace f k)catch(tv = 0)
                        append tvs tv
                    )

                    for k = 1 to tvs.count do
                    (
                        local a = tvs[k]
                        local b = tvs[if k == tvs.count then 1 else k + 1]
                        if a > 0 and b > 0 and a != b do
                        (
                            local lo = if a < b then a else b
                            local hi = if a < b then b else a
                            append edgeRecords #(lo, hi, f)
                        )
                    )
                )
            )

            if edgeRecords.count > 0 do
            (
                qsort edgeRecords uvEdgeRecordCompare
                local i = 1
                while i <= edgeRecords.count do
                (
                    local lo = edgeRecords[i][1]
                    local hi = edgeRecords[i][2]
                    local j = i + 1
                    while j <= edgeRecords.count and edgeRecords[j][1] == lo and edgeRecords[j][2] == hi do j += 1

                    if (j - i) > 1 do
                    (
                        local baseFace = edgeRecords[i][3]
                        local r = i + 1
                        while r < j do
                        (
                            local otherFace = edgeRecords[r][3]
                            if otherFace != baseFace do
                            (
                                faceAdj[baseFace][otherFace] = true
                                faceAdj[otherFace][baseFace] = true
                            )
                            r += 1
                        )
                    )
                    i = j
                )
            )

            local visited = #{}
            for startFace in faceSel do
            (
                if not visited[startFace] do
                (
                    local queue = #(startFace)
                    local qi = 1
                    local comp = #{}
                    visited[startFace] = true

                    while qi <= queue.count do
                    (
                        local f = queue[qi]
                        qi += 1
                        comp[f] = true

                        for n in faceAdj[f] do
                        (
                            if faceSel[n] and not visited[n] do
                            (
                                visited[n] = true
                                append queue n
                            )
                        )
                    )
                    if not comp.isEmpty do append components comp
                )
            )
            components
        )

        fn gridGraphDistances startVert patchVerts vertAdj numVerts =
        (
            local dist = #()
            dist.count = numVerts
            local queue = #(startVert)
            local qi = 1
            dist[startVert] = 0

            while qi <= queue.count do
            (
                local v = queue[qi]
                qi += 1
                local nextD = dist[v] + 1
                if vertAdj[v] != undefined do
                (
                    for n in vertAdj[v] do
                    (
                        if patchVerts[n] and dist[n] == undefined do
                        (
                            dist[n] = nextD
                            append queue n
                        )
                    )
                )
            )
            dist
        )

        fn uvPolygonAreaFromTVs tvs =
        (
            if tvs == undefined or tvs.count < 3 then 0.0
            else
            (
                local sum = 0.0
                for k = 1 to tvs.count do
                (
                    local a = undefined
                    local b = undefined
                    try(a = uv.getVertexPosition 0 tvs[k])catch(a = undefined)
                    try(b = uv.getVertexPosition 0 tvs[if k == tvs.count then 1 else k + 1])catch(b = undefined)
                    if a != undefined and b != undefined do sum += (a.x * b.y) - (b.x * a.y)
                )
                abs(sum * 0.5)
            )
        )

        fn metricEdgeLength tvA tvB tvGeom geomMesh geomTM =
        (
            -- Prefer the real 3D edge length, but NEVER let a geometry lookup
            -- failure abort Straighten.  If anything is unavailable, fall back
            -- to the current UV edge length.
            local len = 0.0
            local usedGeom = false

            try
            (
                if geomMesh != undefined and tvGeom != undefined and
                   tvA >= 1 and tvB >= 1 and tvA <= tvGeom.count and tvB <= tvGeom.count do
                (
                    local gA = tvGeom[tvA]
                    local gB = tvGeom[tvB]
                    local meshVertCount = 0

                    -- Correct TriMesh vertex-count access for 3ds Max.
                    try(meshVertCount = getNumVerts geomMesh)
                    catch(try(meshVertCount = geomMesh.numverts)catch(meshVertCount = 0))

                    if gA != undefined and gB != undefined and
                       gA > 0 and gB > 0 and
                       meshVertCount > 0 and gA <= meshVertCount and gB <= meshVertCount do
                    (
                        try
                        (
                            local pA = getVert geomMesh gA
                            local pB = getVert geomMesh gB
                            if geomTM != undefined do
                            (
                                pA = pA * geomTM
                                pB = pB * geomTM
                            )
                            len = distance pA pB
                            usedGeom = len > 0.00000001
                        )
                        catch(usedGeom = false)
                    )
                )
            )
            catch(usedGeom = false)

            if not usedGeom do
            (
                local p1 = undefined
                local p2 = undefined
                try(p1 = uv.getVertexPosition 0 tvA)catch(p1 = undefined)
                try(p2 = uv.getVertexPosition 0 tvB)catch(p2 = undefined)
                if p1 != undefined and p2 != undefined do len = distance p1 p2
            )
            len
        )

        fn buildRectangularQuadGrid faceSel =
        (
            if faceSel == undefined or faceSel.isEmpty then return undefined

            local numVerts = 0
            try(numVerts = uv.NumberVertices())catch(numVerts = 0)
            if numVerts < 1 then return undefined

            local vertAdj = #()
            local boundaryAdj = #()
            local tvGeom = #()
            vertAdj.count = numVerts
            boundaryAdj.count = numVerts
            tvGeom.count = numVerts

            local patchVerts = #{}
            local edgeRecords = #()
            local faceTVs = #()
            local totalUVArea = 0.0

            for f in faceSel do
            (
                local nPts = 0
                try(nPts = uv.numberPointsInFace f)catch(nPts = 0)
                if nPts != 4 then return undefined

                local tvs = #()
                local geoms = #()
                for k = 1 to 4 do
                (
                    local tv = 0
                    local gv = 0
                    try(tv = uv.getVertexIndexFromFace f k)catch(tv = 0)
                    try(gv = uv.getVertexGeomIndexFromFace f k)catch(gv = 0)
                    if tv < 1 or tv > numVerts then return undefined
                    append tvs tv
                    append geoms gv
                    patchVerts[tv] = true
                    if gv > 0 and tvGeom[tv] == undefined do tvGeom[tv] = gv
                )
                append faceTVs tvs
                totalUVArea += uvPolygonAreaFromTVs tvs

                for k = 1 to 4 do
                (
                    local a = tvs[k]
                    local b = tvs[if k == 4 then 1 else k + 1]
                    if a == b then return undefined

                    if vertAdj[a] == undefined do vertAdj[a] = #{}
                    if vertAdj[b] == undefined do vertAdj[b] = #{}
                    vertAdj[a][b] = true
                    vertAdj[b][a] = true

                    local lo = if a < b then a else b
                    local hi = if a < b then b else a
                    append edgeRecords #(lo, hi, f)
                )
            )

            if edgeRecords.count < 4 then return undefined
            qsort edgeRecords uvEdgeRecordCompare

            local boundaryEdges = #()
            local i = 1
            while i <= edgeRecords.count do
            (
                local lo = edgeRecords[i][1]
                local hi = edgeRecords[i][2]
                local j = i + 1
                while j <= edgeRecords.count and edgeRecords[j][1] == lo and edgeRecords[j][2] == hi do j += 1
                local countSame = j - i

                if countSame == 1 then
                (
                    append boundaryEdges #(lo, hi)
                    if boundaryAdj[lo] == undefined do boundaryAdj[lo] = #{}
                    if boundaryAdj[hi] == undefined do boundaryAdj[hi] = #{}
                    boundaryAdj[lo][hi] = true
                    boundaryAdj[hi][lo] = true
                )
                else if countSame != 2 then
                (
                    return undefined
                )
                i = j
            )

            if boundaryEdges.count < 4 then return undefined

            local corners = #()
            for v in patchVerts do
            (
                local d = if vertAdj[v] == undefined then 0 else vertAdj[v].numberSet
                if d < 2 or d > 4 then return undefined
                if d == 2 do append corners v
            )
            if corners.count != 4 then return undefined

            -- Every boundary vertex must have exactly two boundary neighbors.
            for pair in boundaryEdges do
            (
                local a = pair[1]
                local b = pair[2]
                if boundaryAdj[a] == undefined or boundaryAdj[b] == undefined then return undefined
            )
            for v in patchVerts do
            (
                if boundaryAdj[v] != undefined and boundaryAdj[v].numberSet != 2 then return undefined
            )

            -- Trace the single boundary loop, starting at a corner.
            local startV = corners[1]
            local boundaryLoop = #(startV)
            local prevV = 0
            local curV = startV
            local safety = 0
            local closed = false

            while not closed and safety < (boundaryEdges.count + 4) do
            (
                safety += 1
                local nextV = 0
                for n in boundaryAdj[curV] while nextV == 0 do
                (
                    if n != prevV do nextV = n
                )
                if nextV == 0 then return undefined

                if nextV == startV then
                (
                    closed = true
                )
                else
                (
                    append boundaryLoop nextV
                    prevV = curV
                    curV = nextV
                )
            )
            if not closed or boundaryLoop.count != boundaryEdges.count then return undefined

            local cornerPos = #()
            for idx = 1 to boundaryLoop.count do
            (
                if (findItem corners boundaryLoop[idx]) > 0 do append cornerPos idx
            )
            if cornerPos.count != 4 or cornerPos[1] != 1 then return undefined

            local s1 = cornerPos[2] - cornerPos[1]
            local s2 = cornerPos[3] - cornerPos[2]
            local s3 = cornerPos[4] - cornerPos[3]
            local s4 = boundaryLoop.count - cornerPos[4] + cornerPos[1]
            if s1 < 1 or s2 < 1 or s1 != s3 or s2 != s4 then return undefined

            local A = boundaryLoop[cornerPos[1]]
            local B = boundaryLoop[cornerPos[2]]
            local C = boundaryLoop[cornerPos[3]]
            local D = boundaryLoop[cornerPos[4]]
            local W = s1
            local H = s4

            local dA = gridGraphDistances A patchVerts vertAdj numVerts
            local dB = gridGraphDistances B patchVerts vertAdj numVerts
            local dD = gridGraphDistances D patchVerts vertAdj numVerts

            local coords = #()
            coords.count = numVerts
            local cellToVert = #()
            cellToVert.count = (W + 1) * (H + 1)
            local cells = #{}

            for v in patchVerts do
            (
                if dA[v] == undefined or dB[v] == undefined or dD[v] == undefined then return undefined

                local rawI = (dA[v] - dB[v] + W) / 2.0
                local rawJ = (dA[v] - dD[v] + H) / 2.0
                local ii = floor(rawI + 0.5)
                local jj = floor(rawJ + 0.5)

                if abs(rawI - ii) > 0.001 or abs(rawJ - jj) > 0.001 then return undefined
                if ii < 0 or ii > W or jj < 0 or jj > H then return undefined

                local cellIndex = (jj * (W + 1)) + ii + 1
                if cells[cellIndex] then return undefined
                cells[cellIndex] = true
                cellToVert[cellIndex] = v
                coords[v] = [ii, jj, 0]
            )

            if patchVerts.numberSet != ((W + 1) * (H + 1)) or cells.numberSet != patchVerts.numberSet then return undefined

            #(patchVerts, faceSel, W, H, coords, cellToVert, tvGeom, totalUVArea, A, B, C, D)
        )

        fn rectangularizeQuadGrid faceSel =
        (
            local grid = buildRectangularQuadGrid faceSel
            if grid == undefined then return false

            local patchVerts = grid[1]
            local W = grid[3]
            local H = grid[4]
            local coords = grid[5]
            local cellToVert = grid[6]
            local tvGeom = grid[7]
            local totalUVArea = grid[8]
            local A = grid[9]
            local B = grid[10]
            local D = grid[12]

            local node = activeUnwrapNode()
            local geomMesh = undefined
            local geomTM = undefined
            if node != undefined do
            (
                try(geomMesh = snapshotAsMesh node)catch(geomMesh = undefined)
                try(geomTM = node.objectTransform)catch(geomTM = undefined)
            )

            local uLens = #()
            local vLens = #()

            for ii = 0 to (W - 1) do
            (
                local total = 0.0
                local count = 0
                for jj = 0 to H do
                (
                    local idx1 = (jj * (W + 1)) + ii + 1
                    local idx2 = idx1 + 1
                    local v1 = cellToVert[idx1]
                    local v2 = cellToVert[idx2]
                    if v1 != undefined and v2 != undefined do
                    (
                        local len = metricEdgeLength v1 v2 tvGeom geomMesh geomTM
                        if len > 0.00000001 do
                        (
                            total += len
                            count += 1
                        )
                    )
                )
                append uLens (if count > 0 then total / count else 1.0)
            )

            for jj = 0 to (H - 1) do
            (
                local total = 0.0
                local count = 0
                for ii = 0 to W do
                (
                    local idx1 = (jj * (W + 1)) + ii + 1
                    local idx2 = idx1 + (W + 1)
                    local v1 = cellToVert[idx1]
                    local v2 = cellToVert[idx2]
                    if v1 != undefined and v2 != undefined do
                    (
                        local len = metricEdgeLength v1 v2 tvGeom geomMesh geomTM
                        if len > 0.00000001 do
                        (
                            total += len
                            count += 1
                        )
                    )
                )
                append vLens (if count > 0 then total / count else 1.0)
            )

            local uCum = #(0.0)
            local vCum = #(0.0)
            for len in uLens do append uCum (uCum[uCum.count] + len)
            for len in vLens do append vCum (vCum[vCum.count] + len)

            local rawW = uCum[uCum.count]
            local rawH = vCum[vCum.count]
            if rawW <= 0.00000001 or rawH <= 0.00000001 then return false

            -- Preserve the patch's current UV area while adopting 3D-proportional
            -- row / column spacing. This keeps scale much more stable than forcing
            -- the raw world dimensions directly into UV space.
            local scale = 1.0
            if totalUVArea > 0.00000001 do scale = sqrt(totalUVArea / (rawW * rawH))
            for i = 1 to uCum.count do uCum[i] *= scale
            for i = 1 to vCum.count do vCum[i] *= scale

            local targetW = uCum[uCum.count]
            local targetH = vCum[vCum.count]
            local oldCenter = centerFromVerts patchVerts
            if oldCenter == undefined then return false

            local pA = uv.getVertexPosition 0 A
            local pB = uv.getVertexPosition 0 B
            local pD = uv.getVertexPosition 0 D
            local vecU = pB - pA
            local vecV = pD - pA

            -- Keep the grid's existing broad orientation: whichever topological
            -- axis already points more horizontally remains the horizontal axis.
            local uIsHorizontal = (abs vecU.x >= abs vecU.y)
            local signX = 1.0
            local signY = 1.0

            if uIsHorizontal then
            (
                if vecU.x < 0 do signX = -1.0
                if vecV.y < 0 do signY = -1.0
            )
            else
            (
                if vecV.x < 0 do signX = -1.0
                if vecU.y < 0 do signY = -1.0
            )

            local ok = true
            try
            (
                for v in patchVerts do
                (
                    local c = coords[v]
                    local ii = c.x as integer
                    local jj = c.y as integer
                    local oldP = uv.getVertexPosition 0 v
                    local newX = oldCenter.x
                    local newY = oldCenter.y

                    if uIsHorizontal then
                    (
                        newX = oldCenter.x + signX * (uCum[ii + 1] - (targetW * 0.5))
                        newY = oldCenter.y + signY * (vCum[jj + 1] - (targetH * 0.5))
                    )
                    else
                    (
                        newX = oldCenter.x + signX * (vCum[jj + 1] - (targetH * 0.5))
                        newY = oldCenter.y + signY * (uCum[ii + 1] - (targetW * 0.5))
                    )

                    uv.SetVertexPosition 0 v [newX, newY, oldP.z]
                )
            )
            catch(ok = false)

            ok
        )

        fn runStraightenUV =
        (
            if isBusy then false
            else
            (
                isBusy = true
                uv = resolveUnwrap()
                local result = false
                local selectionData = undefined

                if ensureUnwrapReady() then
                (
                    selectionData = getCurrentSelectionAsVertices()
                    local faceSel = getActiveSelectionFaces selectionData

                    if faceSel == undefined or faceSel.isEmpty then
                    (
                        setStatus "Straighten UV: select a quad-grid UV patch first."
                    )
                    else
                    (
                        local components = splitFaceSelectionUVComponents faceSel
                        local successCount = 0
                        local skippedCount = 0

                        undo "Straighten UV Grid" on
                        (
                            for comp in components do
                            (
                                local compOK = false
                                try(compOK = rectangularizeQuadGrid comp)catch(compOK = false)
                                if compOK then successCount += 1 else skippedCount += 1
                            )
                            restoreUVSelection selectionData
                            try(uv.updateMap())catch()
                            try(uv.invalidateView())catch()
                            try(redrawViews())catch()
                        )

                        result = successCount > 0
                        setStatus ("Straighten UV: " + (successCount as string) + " grid patch(es) | " + (skippedCount as string) + " skipped (non-grid).")

                        if successCount == 0 do
                        (
                            messageBox "Straighten UV requires a rectangular quad-grid patch.\n\nThe selected UV faces must form one or more clean quad grids with four logical corners. Triangular, radial, branched or irregular topology is left unchanged." title:"Unfold UV - Straighten"
                        )
                    )
                )

                if selectionData != undefined do restoreUVSelection selectionData
                isBusy = false
                result
            )
        )

        fn runStraightenShell =
        (
            if isBusy then false
            else
            (
                isBusy = true
                uv = resolveUnwrap()
                local result = false
                local selectionData = undefined

                if ensureUnwrapReady() then
                (
                    selectionData = getCurrentSelectionAsVertices()
                    local targetIslands = getUnfoldTargetIslands selectionData
                    local scopeText = selectionScopeLabel selectionData

                    if targetIslands.count < 1 then
                    (
                        setStatus "Straighten Shell: no UV shells found."
                    )
                    else
                    (
                        local successCount = 0
                        local skippedCount = 0

                        undo "Straighten UV Shells" on
                        (
                            for islandData in targetIslands do
                            (
                                local shellOK = false
                                try(shellOK = rectangularizeQuadGrid islandData[3])catch(shellOK = false)
                                if shellOK then successCount += 1 else skippedCount += 1
                            )

                            restoreUVSelection selectionData
                            try(uv.updateMap())catch()
                            try(uv.invalidateView())catch()
                            try(redrawViews())catch()
                        )

                        result = successCount > 0
                        setStatus ("Straighten Shell: " + (successCount as string) + "/" + (targetIslands.count as string) + " " + scopeText + " rectangular grid shells | " + (skippedCount as string) + " skipped.")
                    )
                )

                if selectionData != undefined do restoreUVSelection selectionData
                isBusy = false
                result
            )
        )

        ----------------------------------------------------------------------
        ----------------------------------------------------------------------
        -- Events
        ----------------------------------------------------------------------
        on chk_capture changed state do
        (
            if state then
            (
                if not captureIslands() do chk_capture.state = false
            )
            else
            (
                if not isBusy do
                (
                    clearCapture updateButton:false
                    setStatus "Capture cleared."
                )
            )
        )

        on rb_workMode changed newState do
        (
            if chk_capture.state do
            (
                clearCapture()
                setStatus "Mode changed - capture islands again."
            )
        )

        on btn_alignHoriz pressed do alignCurrentSelection #horizontal
        on btn_alignVert pressed do alignCurrentSelection #vertical
        on btn_alignBottom pressed do alignShellBounds #bottom
        on btn_alignTop pressed do alignShellBounds #top
        on btn_alignLeft pressed do alignShellBounds #left
        on btn_alignRight pressed do alignShellBounds #right

        on btn_arrangeHoriz pressed do arrangeAllUVIslands #horizontal
        on btn_arrangeVert pressed do arrangeAllUVIslands #vertical
        on btn_compactH pressed do arrangeCompactBlock #horizontal
        on btn_compactV pressed do nativePackTogether()
        on btn_rescaleNow pressed do rescaleCurrentIslands()

        on btn_pixelDensity pressed do
        (
            local densityIsOpen = false
            try(densityIsOpen = rol_UnfoldUV_Density.open)catch()
            if densityIsOpen then
                try(destroyDialog rol_UnfoldUV_Density)catch()
            else
            (
                local sidePos = undefined
                try(sidePos = (getDialogPos rol_RotateUV) + [125, 271])catch()
                if sidePos == undefined then
                    createDialog rol_UnfoldUV_Density 278 172 style:#(#style_titlebar, #style_sysmenu, #style_toolwindow) parent:(windows.getMAXHWND()) lockWidth:true lockHeight:true
                else
                    createDialog rol_UnfoldUV_Density 278 172 pos:sidePos style:#(#style_titlebar, #style_sysmenu, #style_toolwindow) parent:(windows.getMAXHWND()) lockWidth:true lockHeight:true
            )
        )

        on btn_m90 pressed do rotatePro -90.0
        on btn_m45 pressed do rotatePro -45.0
        on btn_p45 pressed do rotatePro 45.0
        on btn_p90 pressed do rotatePro 90.0
        on btn_customAngle pressed do rotatePro spn_customAngle.value


        on btn_seamAnalyze pressed do seamAnalyze()
        on btn_seamPreview pressed do seamPreview()
        on btn_seamApply pressed do seamApply()
        on btn_unfold pressed do runUnfold3D optimizeOnly:false
        on btn_optimize pressed do runUnfold3D optimizeOnly:true
        on btn_straightenUV pressed do runStraightenUV()
        on btn_straightenShell pressed do runStraightenShell()

        on btn_stitchTools pressed do
        (
            local stitchIsOpen = false
            try(stitchIsOpen = rol_UnfoldUV_Stitch.open)catch()
            if stitchIsOpen then
                try(destroyDialog rol_UnfoldUV_Stitch)catch()
            else
            (
                local sidePos = undefined
                try(sidePos = (getDialogPos rol_RotateUV) + [125, 0])catch()
                if sidePos == undefined then
                    createDialog rol_UnfoldUV_Stitch 286 283 style:#(#style_titlebar, #style_sysmenu, #style_toolwindow) parent:(windows.getMAXHWND()) lockWidth:true lockHeight:true
                else
                    createDialog rol_UnfoldUV_Stitch 286 283 pos:sidePos style:#(#style_titlebar, #style_sysmenu, #style_toolwindow) parent:(windows.getMAXHWND()) lockWidth:true lockHeight:true
            )
        )

        on rol_RotateUV close do
        (
            try(destroyDialog rol_UnfoldUV_Stitch)catch()
            try(destroyDialog rol_UnfoldUV_Density)catch()
        )

        on btn_help pressed do
        (
            messageBox (
                "Unfold UV\n\n" +
                "CONTROL                     FUNCTION\n" +
                "Auto - Compact Fit           Best compact orientation per target shell\n" +
                "Manual - Selected Edge       Selected edge controls alignment\n" +
                "Capture Islands              Stores current shell scope for repeated rotation\n" +
                "Align H / V icons            Orient target shells horizontally / vertically\n" +
                "Bottom / Top / Left / Right  Align selected shell bounding edges; no selection = all shells\n" +
                "Row H / Col V                Simple row or column arrangement\n" +
                "Block H / Block V            Compact landscape / portrait arrangement\n" +
                "Rescale icon                 Rescale target UV clusters now\n" +
                "Rotate option                Compact-orient before arranging\n" +
                "Rescale option               Normalize cluster scale before arranging\n" +
                "Fill Gaps                    Fit smaller/thinner shells into free spaces\n" +
                "Space                        UV-space gap between arranged shells\n" +
                "Rotate presets               -90, +90, -45, +45 degrees\n" +
                "Generate Auto Seam            Minimal Seams with automatic standard-geometry recognition\n" +
                "Auto Seam Preview             Select proposed internal seam edges\n" +
                "Auto Seam Apply               Convert proposal to Peel/Pelt seams\n" +
                "Unfold icon                   Native LSCM solve from explicit seams\n" +
                "Optimize icon                 Gentle Unfold3D Optimize\n" +
                "Straighten UV icon            Rectangularize selected quad-grid UV patches\n" +
                "Straighten Shell icon         Rectangularize complete selected quad-grid shells\n\n" +
                "PROFESSIONAL AUTO SEAM - SINGLE TOPOLOGY-AWARE MINIMAL-SEAM MODE\n" +
                "Workflow: Generate -> Preview -> Apply -> Unfold. The seam workflow uses one automatic structural policy instead of user profiles. Hard-surface regions, rounded/tubular forms and freeform fallback are selected internally from geometry. Apply directly replaces the Peel/Pelt seam set without resetting the current UV mapping; then 3ds Max Unfold3D opens the UVs from those seams. True open mesh boundaries are never proposed as seams.\n\n" +
                "STRAIGHTEN\n" +
                "Straighten UV detects clean rectangular quad-grid topology, finds four logical borders, then rebuilds a straight U/V grid using 3D-proportional spacing while preserving UV area and center. Straighten Shell applies the same solver to complete selected shells. Non-grid topology is skipped unchanged.\n\n" +
                "ROTATION CENTER\n" +
                "Handled automatically: Island Center in Auto, Edge Center in Manual.\n\n" +
                "SELECTION SCOPE\n" +
                "With an active UV selection, only touched shells are processed.\n" +
                "With no active UV selection, Auto/Arrange process all UV shells.\n\n" +
                "Category: Unfold UV\n" +
                "Action name: Unfold UV\n" +
                "Created by akg_ai"
            ) title:"Unfold UV - Help"
        )

        on rol_RotateUV open do
        (
            setupBoundAlignIcons()
            setupCompactHIcon()
            setupV51Icons()
            setupGoldThemeIcons()
            setupV55SeamUnfoldIcons()
            setupV57CustomAngleIcon()
            local uiText = (dotNetClass "System.Drawing.Color").FromArgb 220 220 220
            local uiBack = (dotNetClass "System.Drawing.Color").FromArgb 68 68 68
            local smallFont = dotNetObject "System.Drawing.Font" "Segoe UI" 7.0
            lbl_optRotate.text = "Rotate"
            lbl_optRescale.text = "Rescale"
            lbl_optFillGaps.text = "Fill Gaps"
            for c in #(lbl_optRotate, lbl_optRescale, lbl_optFillGaps) do
            (
                c.textAlign = (dotNetClass "System.Drawing.ContentAlignment").MiddleLeft
                c.foreColor = uiText
                c.backColor = uiBack
                c.font = smallFont
            )
            lbl_status.textAlign = (dotNetClass "System.Drawing.ContentAlignment").MiddleLeft
            lbl_status.foreColor = uiText
            lbl_status.backColor = uiBack
            lbl_status.font = smallFont
            lbl_credit.text = "Credit : akg_ai"
            lbl_credit.textAlign = (dotNetClass "System.Drawing.ContentAlignment").MiddleRight
            lbl_credit.foreColor = (dotNetClass "System.Drawing.Color").FromArgb 145 145 145
            lbl_credit.backColor = (dotNetClass "System.Drawing.Color").FromArgb 68 68 68
            lbl_credit.font = dotNetObject "System.Drawing.Font" "Segoe UI" 6.5
            setStatus "Ready."
        )
    )

    -- V5.6 Stitch Tools. Exact same optional sidecar; no timer.
    rollout rol_UnfoldUV_Stitch "Unfold UV - Stitch Tools"
    (
        label lbl_help "UV Face: Auto Stitch    |    UV Edge: Native Stitch" pos:[12,6] width:264 height:15
        button btn_stitchProgressive "STEP" pos:[16,25] width:43 height:37 tooltip:"Progressive Stitch: select a UV face and click repeatedly to join the next adjacent UV shell. UV edge/vertex selection retains native Stitch."
        button btn_stitchMulti "MULTI" pos:[84,25] width:43 height:37 tooltip:"Multi-Stitch: one click joins several eligible neighboring UV shells in a single Undo step."
        button btn_stitchSource "SRC" pos:[152,25] width:43 height:37 tooltip:"Native stitch selected UV boundary edges/vertices towards source, bias 0.0."
        button btn_stitchTarget "TGT" pos:[220,25] width:43 height:37 tooltip:"Native stitch selected UV boundary edges/vertices towards target, bias 1.0."
        label lbl_stitchStep "Progressive" pos:[7,63] width:60 height:15 align:#center
        label lbl_stitchMulti "Multi-Stitch" pos:[76,63] width:61 height:15 align:#center
        label lbl_stitchSource "Source" pos:[147,63] width:52 height:15 align:#center
        label lbl_stitchTarget "Target" pos:[215,63] width:52 height:15 align:#center
        checkbox chk_stitchAlign "Align" pos:[13,87] width:66 height:16 checked:true tooltip:"Align shells before native stitching."
        spinner spn_stitchBias "Bias:" pos:[115,87] width:149 fieldWidth:55 range:[0.0,1.0,0.5] type:#float scale:0.05 tooltip:"0 = Source, 0.5 = Average, 1 = Target."

        label lbl_stitchScope "Scope" pos:[13,114] width:45 height:15
        dropdownList ddl_stitchScope "" pos:[65,109] width:210 items:#("Direct Neighbors", "All Connected") selection:1 tooltip:"Direct Neighbors: original shell plus its immediate neighbors only. All Connected: continue through connected geometry."
        button btn_stitchPreview "Preview Next" pos:[13,143] width:125 height:25 tooltip:"Find the next eligible geometric boundary without modifying UVs."
        button btn_stitchSetup "Stitch Settings" pos:[151,143] width:124 height:25 tooltip:"Native Autodesk Stitch dialog, requires UV border edge/vertex selection."
        spinner spn_maxJoins "Max joins:" pos:[13,181] width:157 fieldWidth:49 range:[1,100,25] type:#integer scale:1 tooltip:"Safety limit for Multi-Stitch; default 25, maximum 100."
        checkbox chk_confirmMulti "Confirm" pos:[198,182] width:76 height:17 checked:true tooltip:"Ask before Multi-Stitch alters UV mapping."

        groupBox grp_stitchResult "RESULT" pos:[8,213] width:269 height:63
        dotNetControl lbl_stitchStatus "System.Windows.Forms.Label" pos:[15,233] width:254 height:38

        on btn_stitchProgressive pressed do UnfoldUV_V56_Progressive chk_stitchAlign.checked spn_stitchBias.value
        on btn_stitchMulti pressed do UnfoldUV_V56_MultiStitch chk_stitchAlign.checked spn_stitchBias.value (ddl_stitchScope.selection == 2) spn_maxJoins.value chk_confirmMulti.checked
        on btn_stitchSource pressed do UnfoldUV_V51_NativeStitch chk_stitchAlign.checked 0.0 "to Source"
        on btn_stitchTarget pressed do UnfoldUV_V51_NativeStitch chk_stitchAlign.checked 1.0 "to Target"
        on btn_stitchPreview pressed do UnfoldUV_V56_Preview (ddl_stitchScope.selection == 2)
        on btn_stitchSetup pressed do UnfoldUV_V51_StitchDialog()
        on rol_UnfoldUV_Stitch open do
        (
            lbl_stitchStatus.text = "Ready. Select a UV face to begin."
            lbl_stitchStatus.autoSize = false
            lbl_stitchStatus.textAlign = (dotNetClass "System.Drawing.ContentAlignment").MiddleLeft
            lbl_stitchStatus.foreColor = (dotNetClass "System.Drawing.Color").FromArgb 230 230 230
            lbl_stitchStatus.backColor = (dotNetClass "System.Drawing.Color").FromArgb 68 68 68
            lbl_stitchStatus.font = dotNetObject "System.Drawing.Font" "Segoe UI" 8.0
            local iconFile = UnfoldUV_V51_FindAsset "UnfoldUV_V56_Stitch.png"
            local maskFile = UnfoldUV_V51_FindAsset "UnfoldUV_V56_Stitch_Mask.png"
            if iconFile != "" and maskFile != "" do
            (
                btn_stitchProgressive.images = #(iconFile, maskFile, 4, 1, 1, 1, 1, false, false)
                btn_stitchMulti.images = #(iconFile, maskFile, 4, 2, 2, 2, 2, false, false)
                btn_stitchSource.images = #(iconFile, maskFile, 4, 3, 3, 3, 3, false, false)
                btn_stitchTarget.images = #(iconFile, maskFile, 4, 4, 4, 4, 4, false, false)
            )
        )
    )

    -- V5.2 optional pixel/texel-density sidecar under ARRANGE.
    rollout rol_UnfoldUV_Density "Unfold UV - Pixel Density"
    (
        label lbl_densityHelp "Select UV shell(s) in the Edit UVWs window" pos:[9,6] width:259 height:14
        spinner spn_textureWidth "W:" pos:[10,27] width:121 fieldWidth:66 range:[16,32768,2048] type:#integer scale:1 tooltip:"Texture width in pixels."
        spinner spn_textureHeight "H:" pos:[145,27] width:121 fieldWidth:66 range:[16,32768,2048] type:#integer scale:1 tooltip:"Texture height in pixels."
        dropdownList ddl_densityUnit "Density unit:" pos:[10,54] width:111 items:#("px/cm", "px/m") selection:1 tooltip:"Pixels per centimeter or per meter, using 3ds Max System Units."
        spinner spn_targetDensity "Target:" pos:[145,59] width:121 fieldWidth:64 range:[0.001,100000.0,10.24] type:#float scale:0.1 tooltip:"Desired pixel density; applied to each selected shell independently."
        label lbl_measured "Measured: --" pos:[10,88] width:258 height:15
        button btn_densityGet "Get Density" pos:[10,110] width:121 height:24 tooltip:"Measure the selected UV shells; does not change their UVs."
        button btn_densityApply "Apply Density" pos:[145,110] width:121 height:24 tooltip:"Scale each selected UV shell to target pixels per physical unit (Undo enabled). Does not pack or move shells."
        label lbl_densityStatus "Ready. Select a UV shell." pos:[10,143] width:260 height:20

        on btn_densityGet pressed do
        (
            local info = UnfoldUV_V52_Measure spn_textureWidth.value spn_textureHeight.value ddl_densityUnit.selection
            if info != undefined then
            (
                local unitLabel = if ddl_densityUnit.selection == 2 then " px/m" else " px/cm"
                lbl_measured.text = "Measured: " + (formattedPrint info[1] format:".3f") + unitLabel + "  (" + (info[2] as string) + " shells)"
                spn_targetDensity.value = info[1]
                UnfoldUV_V52_DensityReport "Density measured."
            )
        )
        on btn_densityApply pressed do
        (
            local done = UnfoldUV_V52_Apply spn_targetDensity.value spn_textureWidth.value spn_textureHeight.value ddl_densityUnit.selection
            if done do
            (
                local info = UnfoldUV_V52_Measure spn_textureWidth.value spn_textureHeight.value ddl_densityUnit.selection
                if info != undefined do
                (
                    local unitLabel = if ddl_densityUnit.selection == 2 then " px/m" else " px/cm"
                    lbl_measured.text = "Measured: " + (formattedPrint info[1] format:".3f") + unitLabel + "  (" + (info[2] as string) + " shells)"
                )
            )
        )
    )

    -- Keep Unfold UV independent from the floating UV Editor.
    -- Parenting to the main 3ds Max window means closing Edit UVWs will not
    -- destroy this tool window.
    createDialog rol_RotateUV 116 594 \
        style:#(#style_titlebar, #style_sysmenu, #style_toolwindow) \
        parent:(windows.getMAXHWND()) lockWidth:true lockHeight:true

    -- Native 3ds Max CUI docking. The same compact tool can float or dock
    -- to the LEFT, RIGHT, TOP or BOTTOM by dragging it to a Max frame edge.
    try
    (
        cui.RegisterDialogBar rol_RotateUV \
            parent:(windows.getMAXHWND()) \
            style:#(#cui_dock_all, #cui_floatable, #cui_handles)
    )
    catch()

    RotateUV_MakeTopMost rol_RotateUV
)


-- Runtime loading is silent. The toolbar icon calls RotateUV_Open() on demand.
-- Existing older encrypted startup copies must be replaced or disabled separately.


-- Stage 3.1 interactive single-file test: installed .mse is never touched.
RotateUV_Open()
