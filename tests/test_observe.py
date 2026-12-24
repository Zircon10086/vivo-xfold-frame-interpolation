"""No device required. A global bit alone must not identify a foreground game."""
from pathlib import Path
import sys
import unittest

sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'scripts'))
from observe_game import DEFAULT_PACKAGE, parse_sample, request_status


class Observer(unittest.TestCase):
    def test_pid_and_watcher(self):
        self.assertEqual(DEFAULT_PACKAGE,'co.impactstd.K4')
        lines=['target=12270','after=12270','front=yes','request=1:9:12270:60:120',
               'end_request=1:9:12270:60:120','memc=1','sr=1','aux=null','watch=12073',
               'settings/system/gamecube_frame_interpolation: pid=28429 uid=1000',
               'settings/system/gamecube_frame_interpolation_for_sr: pid=12073 uid=1000']
        self.assertEqual(parse_sample(lines)[3:7],('match','1','1','null'))
        self.assertEqual(parse_sample(lines)[-1],'no')
        self.assertEqual(parse_sample(lines+['settings/system/gamecube_frame_interpolation: pid=12073 uid=1000'])[-1],'yes')
        for changed in ('front=no','front=unknown','after=123','end_request=0:-1:12270:0:0'):
            self.assertEqual(parse_sample(lines+[changed])[3],'unconfirmed')

    def test_requests(self):
        for request,expected in [('0:-1:12270:0:0','off'),('1:9:1227:60:120','other'),
                                 ('null','unknown'),('1:9:0:60:120','unknown'),('1:9:12270:60','unknown'),
                                 ('{"pid":12270,"open":1,"frames":[{"targetFrame":120}]}','match'),
                                 ('{"pid":12270,"open":1,"frames":[]}','unknown'),('{invalid','unknown')]:
            with self.subTest(request=request):
                self.assertEqual(request_status(request,['12270']),expected)
