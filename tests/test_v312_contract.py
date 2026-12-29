"""Play real SQLite-backed CLI responses through the WebUI, without a device."""
import json
from pathlib import Path
import subprocess
import unittest

import test_v3_factory as fixture
from test_unified import ENTRY_MOCK


class FactoryProtocol(unittest.TestCase):
    def test_dialogs_and_real_backend_roundtrip(self):
        f = fixture.Factory(); f.setUp(); self.addCleanup(f.doCleanups)
        f.t.prelude = f.t.prelude.replace('17.3.9.2', '17.3.10.0')
        f.t.prelude += '\n' + ENTRY_MOCK[ENTRY_MOCK.index('settings(){'):] + r'''
cmd(){ if [ "$1" = settings ]; then shift; settings "$@"; else for last do :; done; echo "$last/.Main"; fi; }
ps(){ :; }
'''
        trace = []

        def cli(*args):
            out = f.run_cli(*args, GC_CODE='1500802', GW_CODE='250008')
            trace.append([' '.join(args), out])
            return f.fields(out)

        first = cli('entry-status'); cli('games')
        self.assertEqual((first['factory_state'], first['main_user'], first['can_write']),
                         ('needs-confirm', '1', '1'))
        for phase, action in [('active', 'prepare'), ('restored', 'restore'), ('active', 'prepare')]:
            confirm = first if len(trace) == 2 else cli('factory-status')
            self.assertEqual(confirm['factory_rows'], '17')
            result = cli('factory-' + action, confirm['factory_token'], '--confirmed')
            self.assertEqual(result['factory'], 'verified')
            self.assertEqual(cli('status')['factory_state'], phase)
            cli('games')
        script = r'''
const assert=require('node:assert/strict');
const {start,tick,flush,confirmBoth}=require('./webui.cjs');
const trace=JSON.parse(require('node:fs').readFileSync(0,'utf8'));
let done=false;
process.once('beforeExit',()=>{if(!done)process.exitCode=1;});
(async()=>{
  const dispatch=(_,command)=>{
    const [expected,output]=trace.shift();
    assert.equal(command,expected);
    return [0,output];
  };
  const x=await start({},'',Object.fromEntries(trace.map(([cmd])=>[cmd.split(' ')[0],dispatch])));
  for (const [action,next] of [[null,'btnFactoryRestore'],['btnFactoryRestore','btnFactoryPrepare'],['btnFactoryPrepare','btnFactoryRestore']]) {
    if(action) { assert(!x.n[action].hidden && !x.n[action].disabled); x.n[action].onclick(); }
    await confirmBoth(x,/17/);await flush();
    assert.equal(x.n.dlgTitle.textContent,'处理完成',x.n.dlgBody.textContent);
    x.n.dlgOk.onclick();await flush();
    assert(!x.n[next].hidden && !x.n[next].disabled);
  }
  assert.equal(trace.length,0);done=true;console.log('CLI-WebUI PASS');
})().catch(e=>{console.error(e);process.exitCode=1;});
'''
        r = subprocess.run(['node', '-e', script], cwd=Path(__file__).parent,
                           input=json.dumps(trace).encode(), capture_output=True, timeout=20)
        self.assertEqual(r.returncode, 0, r.stderr.decode('utf8', 'replace'))
        self.assertIn(b'CLI-WebUI PASS', r.stdout)
