"""Public synthetic fixtures plus optional local private-device differential tests."""
import io
import subprocess
import tempfile
import unittest
import zipfile
from pathlib import Path
from test_pd2337 import ROOT, build


def encode(data):
    return bytes((((~b & 255) >> (i % 8)) | ((~b & 255) << (8 - i % 8))) & 255 for i,b in enumerate(data))


def synthetic(version, model='PD2266', value='unchanged', duplicate=False):
    zbuf=io.BytesIO()
    block=f'<list name="key_interpolated_fps_list">\n            <item name="nova" model="{model}" value="0"/>\n        </list>'
    xml='<configs><localSettings>'+block*(2 if duplicate else 1)+'</localSettings></configs>'
    with zipfile.ZipFile(zbuf,'w') as z:
        z.comment=('{"version":%d}'%version).encode()
        for name,data in [('com_vivo_gw_namelist.xml',encode(xml.encode())),('other.xml',value.encode())]:
            i=zipfile.ZipInfo(name);i.extra=bytes.fromhex('020002000600');z.writestr(i,data,compress_type=zipfile.ZIP_DEFLATED)
    return zbuf.getvalue()


class Generator(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp=tempfile.TemporaryDirectory();cls.work=Path(cls.tmp.name);build.compile_java(cls.work)

    @classmethod
    def tearDownClass(cls): cls.tmp.cleanup()

    def generate(self, *, asset=None, model='PD2337', mode='auto', sources=(), ok=True):
        if asset is None: asset=synthetic(6226)
        with tempfile.TemporaryDirectory() as tmp:
            d=Path(tmp); dst=d/'result.zip';apk=d/'app.apk'
            with zipfile.ZipFile(apk,'w') as z: z.writestr('assets/vge_configs_6226.zip',asset)
            files=[d/'local.zip',d/'shared.zip',d/'provider.zip']
            for f,data in zip(files,sources): f.write_bytes(data)
            r=subprocess.run([build.JAVA,'-cp',self.work,'GwConfig',model,mode,apk,*files,dst],capture_output=True,timeout=12)
            self.assertEqual(r.returncode==0,ok,r.stderr)
            if not ok:self.assertFalse(dst.exists())
            self.assertFalse(list(d.glob('gw-*.zip')))
            return r.stdout.decode().strip(),dst.read_bytes() if dst.exists() else None

    def test_priority_and_metadata(self):
        result,data=self.generate(sources=(synthetic(6300),synthetic(7100),synthetic(9000,value='newest')))
        self.assertEqual(result,'generated:9000')
        with zipfile.ZipFile(io.BytesIO(data)) as z:
            self.assertEqual(z.comment,b'{"version":10086}');self.assertEqual(z.read('other.xml'),b'newest')
            self.assertEqual(z.getinfo('com_vivo_gw_namelist.xml').extra.hex(),'020002000600')

    def test_equal_or_higher_source(self):
        for v in (10086,10087,999999):self.generate(sources=(synthetic(v),),ok=False)
        self.generate(sources=(synthetic(6226,value='different'),),ok=False)

    def test_native_auto_vs_explicit(self):
        for model in ('PD2266','PD2337','PD2545'):
            cfg=synthetic(6226,model)
            self.assertEqual(self.generate(asset=cfg,model=model),('native:6226',None))
            _,data=self.generate(asset=cfg,model=model,mode='pin')
            with zipfile.ZipFile(io.BytesIO(data)) as z, zipfile.ZipFile(io.BytesIO(cfg)) as src:
                self.assertEqual(z.comment,b'{"version":10086}');self.assertTrue(all(z.read(k)==src.read(k) for k in z.namelist()))

    def test_invalid_format(self):
        self.generate(model='PD2507',ok=False);self.generate(asset=synthetic(6226,duplicate=True),ok=False)
        self.generate(asset=synthetic(6226,model='*'),ok=False);self.generate(sources=(b'invalid',),ok=False)

    def test_only_local_model(self):
        _,data=self.generate(model='PD2545')
        with zipfile.ZipFile(io.BytesIO(data)) as z:
            raw=z.read('com_vivo_gw_namelist.xml')
            xml=bytes((~((b << (i%8)) | (b >> (8-i%8))))&255 for i,b in enumerate(raw))
            self.assertEqual(xml.count(b'PD2545'),1);self.assertNotIn(b'PD2337',xml)

    @unittest.skipUnless(all(f.is_file() for f in (ROOT/'fixtures/vge_configs_6226.zip',ROOT/'dist/vivo-xfold-frame-interpolation-v1.9.7.zip',ROOT.parent/'device-gamewatch/vge_configs_provider.zip')),'private fixtures not included')
    def test_real_pro_vs_verified_6227(self):
        cfg=(ROOT/'fixtures/vge_configs_6226.zip').read_bytes()
        result,data=self.generate(asset=cfg,sources=(cfg,(ROOT.parent/'device-gamewatch/vge_configs_provider.zip').read_bytes()))
        self.assertEqual(result,'generated:6226')
        with zipfile.ZipFile(ROOT/'dist/vivo-xfold-frame-interpolation-v1.9.7.zip') as pkg: old=pkg.read('gw/pd2337-6227.zip')
        with zipfile.ZipFile(io.BytesIO(old)) as a,zipfile.ZipFile(io.BytesIO(data)) as b:
            self.assertEqual(a.namelist(),b.namelist());self.assertEqual(len(b.namelist()),22)
            for k in a.namelist():
                self.assertEqual(a.read(k),b.read(k));self.assertEqual(a.getinfo(k).extra,b.getinfo(k).extra)

if __name__=='__main__':unittest.main(verbosity=2)
