"""Create a compressed fixed prefix for Studio from an unsigned build of Tinydroid."""
import sys, zipfile, pathlib, struct
app, image, out = map(pathlib.Path,sys.argv[1:])
root = pathlib.Path(__file__).resolve().parents[2]
prefix='Payload/Tinydroid.app/'
assert (image/'system/framework/tinydroid.dex').is_file()
assert (app/'Tinydroid').read_bytes()[:8] == struct.pack('<II',0xfeedfacf,0x100000c)
with zipfile.ZipFile(out,'w',zipfile.ZIP_DEFLATED,compresslevel=6,strict_timestamps=False) as z:
    z.write(app/'Tinydroid',prefix+'Tinydroid')
    z.writestr(prefix+'PkgInfo',b'APPL????')
    for n in ['LICENSE','NOTICE']: z.write(root/n, prefix+n)
    z.write(root/'ios/Hardware/apple.dex', prefix+'image/system/framework/apple.dex')
    for f in sorted(image.rglob('*')):
        if f == image/'system/framework/apple.dex': continue
        assert f.resolve().is_relative_to(image.resolve())
        if f.is_file(): z.write(f, prefix+'image/'+str(f.relative_to(image)))
with zipfile.ZipFile(out) as z:
    assert z.testzip() is None and z.getinfo(prefix+'Tinydroid').external_attr>>16 & 0o111
    print(out,len(z.namelist()),out.stat().st_size)
