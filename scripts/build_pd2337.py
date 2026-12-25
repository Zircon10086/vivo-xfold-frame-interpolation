"""Build the unified module without bundling any GameWatch archive or prebuilt helper."""
import hashlib
import io
import os
import subprocess
import tempfile
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MODULE = ROOT / 'module'
VERSION = 'v3.0.1'
CODE = '30'
PACK = ROOT / 'dist' / 'v3' / f'vivo-xfold-frame-interpolation-{CODE}-{VERSION}.zip'
FILES = '''module.prop customize.sh service.sh hotinstall.sh post-fs-data.sh uninstall.sh
bin/vivo-memc.sh bin/gw-config.sh bin/delay.sh bin/apply.sh bin/gen-ini.sh bin/lists.sh
bin/v3-apps.sh bin/v3-sr.sh bin/v3-member.sh bin/v3-takeover.sh
profiles/device.sh profiles/pd2266-db.sh profiles/pd2337-db.sh profiles/pd2266/FrameInterConfigList.xml
webroot/motion.js webroot/app.js webroot/index.html webroot/style.css'''.split()
SDK = Path(os.getenv('ANDROID_SDK_ROOT') or os.getenv('ANDROID_HOME') or '.')
JDK = os.getenv('JAVA_HOME')
JAVA = Path(JDK) / 'bin' / ('java.exe' if os.name=='nt' else 'java') if JDK else 'java'
JAVAC = Path(JDK) / 'bin' / ('javac.exe' if os.name=='nt' else 'javac') if JDK else 'javac'


def check(condition, reason):
    if not condition:
        raise ValueError(reason)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def compile_java(out):
    subprocess.run([JAVAC,'--release','8','-Xlint:-options','-g:none','-encoding','UTF-8','-d',out,ROOT/'helper/GwConfig.java'],check=True)


def dex():
    with tempfile.TemporaryDirectory() as directory:
        out=Path(directory)
        compile_java(out)
        platform = SDK / 'platforms' / os.getenv('XFOLD_PLATFORM','android-37.2') / 'android.jar'
        check(platform.is_file() and (SDK/'build-tools/36.0.0/lib/d8.jar').is_file(),
              'Check ANDROID_SDK_ROOT, XFOLD_PLATFORM and Build Tools 36.0.0')
        subprocess.run([JAVA,'-cp',SDK/'build-tools/36.0.0/lib/d8.jar','com.android.tools.r8.D8',
                        '--lib',platform,'--min-api','26','--output',out,out/'GwConfig.class'],check=True)
        blob=(out/'classes.dex').read_bytes()
        check(blob.startswith(b'dex\n') and b'LGwConfig;' in blob, 'bad helper')
        return blob


def build():
    entries={k:(MODULE/k).read_bytes() for k in FILES}
    prop=dict(line.split('=',1) for line in entries['module.prop'].decode().splitlines())
    check(prop['version']==VERSION and prop['versionCode']==CODE,'unexpected module version')
    check(prop['id']=='vivo-xfold-frame-interpolation','module id changed')
    check((VERSION + ' profile=').encode() in entries['customize.sh'],'installer version mismatch')
    html=entries['webroot/index.html']
    check(html.index(b'src="motion.js"') < html.index(b'src="app.js"'),'UI components must load before app')
    for k,v in entries.items():
        check(not v.startswith(b'\xef\xbb\xbf') and (not k.endswith('.sh') or b'\r' not in v),f'bad encoding: {k}')
    check(b'frame_inter_support_game' not in entries['profiles/pd2266-db.sh'],'cross-profile call in Fold2')
    check(b'pd2266' not in entries['profiles/pd2337-db.sh'],'cross-profile call in Pro')
    check(sha(entries['profiles/pd2266/FrameInterConfigList.xml'])=='58a40561e5ff0d4f68b0414e2494c45f38657b73a2496831ce5ab56cc8bca18f','unexpected Fold2 resource')
    entries['bin/gw-config.dex']=dex()
    output=io.BytesIO()
    with zipfile.ZipFile(output,'w') as z:
        for key,value in sorted(entries.items()):
            info=zipfile.ZipInfo(key,(2026,12,19,0,0,0));info.create_system=3
            info.external_attr=(0o100755 if key.endswith('.sh') else 0o100444 if key.endswith('.dex') else 0o100644)<<16
            z.writestr(info,value,compress_type=zipfile.ZIP_DEFLATED)
    with zipfile.ZipFile(output) as z:
        check(z.testzip() is None and set(z.namelist())==entries.keys(),'bad module')
        check(all(z.read(k)==v for k,v in entries.items()),'module content mismatch')
        check(not any(k.endswith(('.apk','.zip','.db')) for k in z.namelist()),'private data in release')
    PACK.parent.mkdir(parents=True,exist_ok=True)
    blob=output.getvalue()
    if PACK.exists() and PACK.read_bytes()!=blob:
        raise FileExistsError('refusing to overwrite a different build; review changes first')
    if not PACK.exists():
        with PACK.open('xb') as f: f.write(blob)
    check(PACK.read_bytes()==blob,'final verification failed')
    print(f'{PACK.name}: {len(entries)} entries, {len(blob)} bytes, sha256={sha(blob)}')
    print('helper:',sha(entries['bin/gw-config.dex']))


if __name__=='__main__':
    build()
