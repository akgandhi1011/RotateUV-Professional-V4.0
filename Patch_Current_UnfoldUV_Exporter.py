#!/usr/bin/env python3
"""Patch ONLY the OBJ exporter in an editable Unfold UV .ms. Never overwrite source.

No Windows EXE, C++ header, GitHub workflow or UI changes are made.
The exporter is from the repository's V4.1 native-polygon test script.
"""
from pathlib import Path
import re
import sys

START = re.compile(rb"^[ \t]*fn[ \t]+nativeAutoSeamExportOBJ[ \t]+outPath[ \t]*=", re.I | re.M)
END = re.compile(rb"^[ \t]*fn[ \t]+nativeAutoSeamReadResult[ \t]+resultPath[ \t]*=", re.I | re.M)


def patch(source_file, target_file=None):
    source = Path(source_file).resolve()
    if source.suffix.lower() != '.ms':
        raise ValueError('Only an editable .ms is supported, not .mse/.mcr/.mzp')
    original = source.read_bytes()
    starts, ends = list(START.finditer(original)), list(END.finditer(original))
    if len(starts) != 1 or len(ends) != 1:
        raise ValueError('Could not uniquely locate Native AutoSeam exporter and reader; source left unchanged')
    a,b = starts[0].start(), ends[0].start()
    if b <= a or b-a > 30000:
        raise ValueError('Unexpected function boundaries; source left unchanged')
    fragment = (Path(__file__).resolve().parent/'native_polygon_exporter.msfrag').read_bytes()
    # Keep the original source's line-ending convention.
    if original.count(b'\r\n') > original.count(b'\n') * 0.45:
        fragment = fragment.replace(b'\r\n', b'\n').replace(b'\n', b'\r\n')
    else:
        fragment = fragment.replace(b'\r\n', b'\n')
    if b'nativeAutoSeamExportOBJ' not in fragment or b'polygonLoops' not in fragment:
        raise ValueError('Native exporter fragment invalid')
    if target_file is None:
        target = source.with_name(source.stem+'_NATIVE_POLYGON_TEST.ms')
    else:
        target = Path(target_file).resolve()
    if target == source:
        raise ValueError('Refusing to overwrite original')
    if target.exists():
        raise ValueError('Output already exists: '+str(target))
    out = original[:a] + fragment + original[b:]
    assert out[:a] == original[:a] and out[-(len(original)-b):] == original[b:]
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_bytes(out)
    print('PATCH OK - source untouched:', source)
    print('New editable .ms:', target)
    print('Changes: nativeAutoSeamExportOBJ function only; user interface, seam mapper, Apply, Unfold preserved.')
    print('IMPORTANT: Do not use an older EXE beside the .ms; check the selected worker path.')
    return target


if __name__ == '__main__':
    try:
        if len(sys.argv) >= 2:
            src = sys.argv[1]
            dest = sys.argv[2] if len(sys.argv) >= 3 else None
        else:
            from tkinter import Tk, filedialog
            root=Tk()
            root.withdraw()
            src=filedialog.askopenfilename(title='Select your LATEST editable Unfold UV .ms (not .mse)',filetypes=[('MAXScript source','*.ms')])
            if not src:
                raise ValueError('No source selected')
            dest=None
            root.destroy()
        patch(src,dest)
    except Exception as e:
        print('NOT PATCHED:', type(e).__name__+':', e)
        sys.exit(1)
