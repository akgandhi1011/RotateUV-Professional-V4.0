#!/usr/bin/env python3
"""Execute deterministic geometry regressions against compiled C++ CLI.
Tests actual supplied OBJ plus synthetic 1/3/4/5/8/16/32-segment cases.
This does NOT simulate real RotateUV worker raw seam output.
"""
from pathlib import Path
import subprocess,sys,tempfile,shutil
TMP=tempfile.TemporaryDirectory(prefix="akg_autoseam_test_")
WORK=Path(TMP.name)
from generate_regression_meshes import generate
HERE=Path(__file__).resolve().parent
ROOT=HERE.parent
EXE=Path(sys.argv[1]).resolve() if len(sys.argv)>1 else ROOT/'tools'/'autoseam_loop_repair_cli'
SOURCE=Path(sys.argv[2]) if len(sys.argv)>2 else HERE/'test2_user.obj'


def call(args):
    p=subprocess.run([str(EXE),*map(str,args)],capture_output=True,text=True)
    if p.returncode:
        print(p.stderr)
        raise RuntimeError('CLI failed '+str(args))
    return p.stderr

# Known UV-cut benchmark from user file; checks exact 44 / 6 / 0 outcome.
if SOURCE.exists():
    output=WORK/'test2_uv_inferred.repaired.seams'
    log=call(['--from-vt',SOURCE,output]); print('provided OBJ: '+log.strip())
    assert 'seams 54 -> 44' in log,log
    assert 'islands 6 -> 6' in log,log
    assert 'seam endpoints 2 -> 0' in log,log
    assert 'upper ring 11/16 -> full' in log,log
    assert 'lower ring 11/16 -> full' in log,log
    assert sum(x.startswith('SEAM ') for x in output.read_text().splitlines())==44
    # Exercise the same in-place hook intended for the worker integration.
    infile=WORK/'test2_hook_inplace.seams'
    shutil.copyfile(HERE/'test2_uv_cut_reference.seams',infile)
    inlog=call(['--inplace',SOURCE,infile]);assert 'REPAIRED' in inlog,inlog
    assert infile.read_text()==(ROOT/'examples'/'test2.repaired.seams').read_text()
    second=call(['--inplace',SOURCE,infile]);assert 'UNCHANGED' in second,second
    print('worker-file postprocess hook: repaired and idempotent')

for segments in (1,3,4,5,8,16,32):
    for axis in (0,1,2):
      for rotate,triangulate in ((False,False),(True,False),(False,True),(True,True)):
        obj,raw=generate(segments,axis,rotate=rotate,triangulate=triangulate,outdir=WORK)
        out=WORK/f'{obj.stem}.repaired.seams'
        log=call([obj,raw,out]); success='REPAIRED' in log
        print(f'segments={segments:2} axis={axis} rot={int(rotate)} tri={int(triangulate)} {"PASS" if success else "UNCHANGED"}: '+log.splitlines()[1])
        if segments>=3:
            assert success,log
            assert ' -> 6' in log,log
            assert 'seam endpoints' in log,log
            assert 'seam endpoints 0 -> 0' in log or '-> 0' in log
            # Re-running on repaired seams should be a no-op.
            again=WORK/f'{obj.stem}.roundtrip.seams'
            log2=call([obj,out,again]);assert 'UNCHANGED' in log2,log2
            assert out.read_bytes()==again.read_bytes(),'Not idempotent'
        else:
            # Simple 1-segment chamfers may be unmodified because the four-long-
            # side feature evidence cannot be distinguished robustly.
            pass
# Verify completed odd-segment seam loops are preserved byte-for-byte.
for segments in (1,3,5,8,16,32):
    obj,raw=generate(segments,axis=1,outdir=WORK)
    nv=4*(segments+1)
    target=set()
    for level in (2,5):
        for k in range(nv):
            a=level*nv+k+1; b=level*nv+((k+1)%nv)+1
            target.add(tuple(sorted((a,b))))
    for corner in range(4):
        k=corner*(segments+1)+segments//2
        for level in (2,3,4):
            target.add(tuple(sorted((level*nv+k+1,(level+1)*nv+k+1))))
    clean=WORK/f'clean_{segments:02d}.seams'
    clean.write_text('COMPONENTS 1\nFAILED_COMPONENTS 0\nUNMATCHED_TRIANGLES 0\n'+''.join(f'SEAM {a} {b}\n' for a,b in sorted(target)))
    out=WORK/f'clean_{segments:02d}.roundtrip.seams'
    log=call([obj,clean,out]);assert 'UNCHANGED' in log, log
    assert clean.read_bytes()==out.read_bytes(),'Complete seam layout was altered'
    print('completed rings left unchanged:',segments)

# Non-manifold/open mesh must be refused even if same seam input is supplied.
obj,raw=generate(4,axis=1,outdir=WORK)
openmesh=WORK/'open_box_negative.obj'
lines=obj.read_text().splitlines()
openmesh.write_text('\n'.join(lines[:-1])+'\n')
out=WORK/'open_box_negative.repaired.seams'
log=call([openmesh,raw,out]);assert 'UNCHANGED' in log,log
assert out.read_text()==raw.read_text()
print('negative open/nonmanifold mesh protected')

# False-positive guard: circular cylindrical rings have no four dominant
# rectangular sides, and must never be converted into six-box cuts.
import math
N=32
cyl=WORK/'cylinder_negative.obj';cyseams=WORK/'cylinder_negative.seams'
with cyl.open('w') as o:
    for level in range(8):
        for j in range(N):
            th=2*math.pi*j/N
            o.write(f'v {math.cos(th):.7f} {level*.3:.7f} {math.sin(th):.7f}\n')
    o.write('f '+' '.join(str(i+1) for i in reversed(range(N)))+'\n')
    for level in range(7):
        for j in range(N):
            k=(j+1)%N
            o.write(f'f {level*N+j+1} {level*N+k+1} {(level+1)*N+k+1} {(level+1)*N+j+1}\n')
    o.write('f '+' '.join(str(7*N+i+1) for i in range(N))+'\n')
with cyseams.open('w') as o:
    o.write('COMPONENTS 1\n')
    for level in (2,5):
        for j in range(N):
            if j%4: o.write(f'SEAM {level*N+j+1} {level*N+(j+1)%N+1}\n')
    for j in (3,11,19,27):
        for level in (2,3,4):o.write(f'SEAM {level*N+j+1} {(level+1)*N+j+1}\n')
out=WORK/'cylinder_negative.repaired.seams'
log=call([cyl,cyseams,out]);assert 'UNCHANGED' in log,log
print('negative circular-cylinder mesh protected')
print('REGRESSION COMPLETE')
