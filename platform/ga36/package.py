"""Zips out/stage (HOME root layout) for goodluckOS: executable bits for the launcher, entries and binaries, LF only.
usage: python package.py STAGE OUT.zip   -- refuses game data (.bze/.xa) or user files in the stage."""
import os, sys, zipfile
stage, out = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(out, 'w', zipfile.ZIP_DEFLATED) as z:
    for root, dirs, files in os.walk(stage):
        for f in sorted(files):
            p = os.path.join(root, f); rel = os.path.relpath(p, stage).replace(os.sep, '/')
            low = rel.lower()
            if low.endswith(('.bze', '.xa', '.dat', '.pc')) or '/user/' in low:
                sys.exit(f'refusing game/user file in package: {rel}')
            exe = f.endswith('.sh') or f == 'bbtime' or '.so' in f
            zi = zipfile.ZipInfo(rel, date_time=(2026, 11, 27, 0, 0, 0))
            zi.external_attr = (0o100755 if exe else 0o100644) << 16
            zi.compress_type = zipfile.ZIP_DEFLATED
            data = open(p, 'rb').read()
            if f.endswith(('.sh', '.puppy', '.ini', '.conf')): data = data.replace(b'\r\n', b'\n')
            z.writestr(zi, data)
print(out, os.path.getsize(out))
