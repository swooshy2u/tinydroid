"""Pack the Studio UI and the prepared Runtime.td as a single unsigned iPhone app."""
from pathlib import Path
from zipfile import ZipFile, ZIP_DEFLATED, ZIP_STORED
import plistlib, sys
app = Path(sys.argv[1])
out = Path(sys.argv[2])
root = Path(__file__).resolve().parents[2]
assets = Path(__file__).resolve().parent / 'Assets'
phone = dict(
    CFBundleDisplayName='TD Studio',CFBundleName='Tinydroid Studio',
    CFBundleIdentifier='io.tinydroid.studio', CFBundlePackageType='APPL',
    CFBundleInfoDictionaryVersion='6.0',CFBundleShortVersionString='1.1',CFBundleVersion='2',
    CFBundleExecutable='Studio',CFBundleDevelopmentRegion='ru',MinimumOSVersion='16.0',
    UIRequiredDeviceCapabilities=['arm64'],CFBundleSupportedPlatforms=['iPhoneOS'],UIDeviceFamily=[1],
    UILaunchScreen={},LSRequiresIPhoneOS=True,UISupportedInterfaceOrientations=['UIInterfaceOrientationPortrait'],
    CFBundleIcons={'CFBundlePrimaryIcon':{'CFBundleIconFiles':['AppIcon60x60'],'UIPrerenderedIcon':True}},
    CFBundleIconFiles=['AppIcon60x60@2x.png','AppIcon60x60@3x.png'])
prefix='Payload/Studio.app/'
with ZipFile(out,'w',ZIP_DEFLATED,compresslevel=7,strict_timestamps=False) as z:
    z.write(app/'Studio',prefix+'Studio')
    z.write(app/'Runtime.td',prefix+'Runtime.td',compress_type=ZIP_STORED)
    z.writestr(prefix+'Info.plist',plistlib.dumps(phone,fmt=plistlib.FMT_BINARY))
    z.writestr(prefix+'PkgInfo',b'APPL????')
    for name in ('InputProbe.apk','AppIcon60x60@2x.png','AppIcon60x60@3x.png'):
        z.write(assets/name,prefix+name)
    for name in ('LICENSE','NOTICE'): z.write(root/name,prefix+name)
with ZipFile(out) as z:
    assert z.testzip() is None
    assert z.getinfo(prefix+'Studio').external_attr >> 16 & 0o111
print(out,out.stat().st_size)
