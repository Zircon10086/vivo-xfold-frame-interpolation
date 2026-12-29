// Node only: exercise the real WebUI event handlers with simulated KSU and history.
const fs = require('node:fs');
const path = require('node:path');
const assert = require('node:assert/strict');
const vm = require('node:vm');
const web = path.join(__dirname,'../module/webroot');
const js = fs.readFileSync(path.join(web,'app.js'),'utf8');
const motion = fs.readFileSync(path.join(web,'motion.js'),'utf8');
const html = fs.readFileSync(path.join(web,'index.html'),'utf8');
const ids = [...html.matchAll(/id="([^"]+)"/g)].map(m => m[1]);
assert.equal(new Set(ids).size,ids.length);
for (const [,id] of (js+motion).matchAll(/(?:\$|text|action)\('([^']+)'/g)) assert(ids.includes(id),id);
assert(!/https?:\/\//.test(html));
const tick = () => new Promise(resolve => setImmediate(resolve));
const flush = async () => { for (let i=0;i<12;i++) await tick(); };
// The VM's timers are simulated. A missed dialog can leave the suite awaiting a
// Promise with no live Node handles; that must never look like a successful run.
let lastCommand;
function unfinished() {
  console.error('WebUI FAIL: unresolved Promise; last mock command:',lastCommand);
  process.exitCode=1;
}
function element() {
  const classes=new Set();
  return {attrs:{},setAttribute(k,v){this.attrs[k]=v;},getAttribute(k){return this.attrs[k];},style:{},dataset:{},parentElement:{dataset:{}},children:[],value:'',classList:{add(...a){a.forEach(c=>classes.add(c));},remove(...a){a.forEach(c=>classes.delete(c));},contains:c=>classes.has(c)},focus(){},
    querySelector(){return this.panel||(this.panel=element());},remove(){if(this.parent)this.parent.children=this.parent.children.filter(x=>x!==this);},
    appendChild(child){ child.parent=this;this.children.push(child); }, set textContent(v){this.valueText=String(v); this.children=[];},get textContent(){return (this.valueText||'')+this.children.map(c=>c.textContent).join('');}};
}
const base = {model:'X Fold3 Pro',profile:'xfold3pro',compat:'matched',gw_version:'250008',ini:'1',memc:'1',gw_observer:'no',frame_count:'1',gw_state:'mounted',gw_mode:'auto',nova_supported:'1',delay:4,
  main_user:'1',can_write:'1',activation:'ready',activation_reason:'verified',ini_mount:'own',ini_token:'a'.repeat(64),ini_bytes:'2048',ini_sha:'c'.repeat(64),declaration:'ready'};
const backup='/data/adb/vivo-xfold-fi-pd2337/backups/factory-test';
const v3status = {v3:'1',sr_path:'dimension',nova_memc:'1',nova_sr:'0',
  factory_state:'active',factory_token:'b'.repeat(64),factory_rows:'6',factory_revoke_rows:'0',factory_backup:backup};
function v3line(pkg='app.test', label='Test', flags='managed', t={}) {
  const cols=[pkg, label, t.mode || '60-120', flags, t.boost || '60-120', t.power || 'on', t.thermal || 'stock', t.hot || '-', t.cool || '-', t.sr || 'off', t.member || 'absent', t.link || 'unknown', t.monitor || 'unknown', t.enabled || (flags.includes('managed')?'on':'unknown')];
  return cols.join('\t');
}
async function start(profile={}, games='', overrides={}) {
  const nodes=Object.fromEntries(ids.map(id=>[id,element()]));
  for (const [id,el] of Object.entries(nodes)) {el.id=id;el.inert=false;}
  for (const [,id] of html.matchAll(/id="([^"]+)"[^>]*\bhidden/g)) nodes[id].hidden=true;
  for (const [,id] of html.matchAll(/id="([^"]+)"[^>]*\bchecked/g)) nodes[id].checked=true;
  const events={},calls=[],s={...base,...profile},timers=new Map(); let active=0;
  for (const key of overrides.omitStatus || []) delete s[key];
  const fields=keys=>keys.filter(k=>Object.hasOwn(s,k)).map(k=>k+'='+s[k]).join('\n');
  const rows=()=>games.split('\n').filter(Boolean);
  const isPreset=line=>line.split('\t')[3].split(/\s+/).includes('preset');
  let presets=[];
  const fire = ms => {
    const due=[...timers].filter(([,delay])=>delay===ms);
    for(const [fn] of due){timers.delete(fn);fn();} return due.length;
  };
  const patch = (pkg, fn) => {
    games = games.split('\n').filter(Boolean).map(l=>{ const c=l.split('\t'); if(c[0]===pkg) fn(c); return c.join('\t'); }).join('\n');
  };
  const ctx={document:{getElementById:id=>nodes[id],createElement:element,body:element()},
    setTimeout(fn,ms){if(!ms)return setImmediate(fn);timers.set(fn,ms);return fn;},clearTimeout:fn=>timers.delete(fn),addEventListener:(n,f)=>events[n]=f,
    history:{pushState(){},back(){events.popstate();}},ksu:{fullScreen(){},getPackagesInfo:()=>JSON.stringify(overrides.packagesInfo||[{packageName:'app.test',label:"O'Brien"},{package:'com.android.camera',appLabel:'相机'}]),
      exec(cmd,_,callback){
        const m=cmd.match(/^sh \/data\/adb\/modules\/vivo-xfold-frame-interpolation\/bin\/vivo-memc\.sh (.*) 2>&1$/);assert(m,cmd);
        lastCommand=m[1];calls.push(m[1]); assert.equal(++active,1,'commands overlapped');const [op,pkg]=m[1].split(' ');
        let result;
        if (typeof overrides[op]==='function') result=overrides[op](pkg, m[1], patch);
        else if (op in overrides) result=overrides[op];
        else if (op==='status' || op==='entry-status') result=[0,(op==='entry-status' ? 'entry_stop='+(overrides.entryStop||'idle')+'\n' : '')+fields(Object.keys(s))];
        else if (op==='ini-status') result=[0,fields(['ini_mount','ini_token','ini_bytes','ini_sha','declaration','activation','activation_reason'])];
        else if (op==='reapply-cap') {
          assert.equal(m[1],'reapply-cap '+s.ini_token);
          const ready=s.declaration==='ready';
          if (!ready) Object.assign(s,{ini:'1',declaration:'ready',ini_mount:'own',activation:'ready',activation_reason:'verified'});
          if (s.activation==='failed' || s.activation==='unknown' && s.activation_reason==='unverified') Object.assign(s,{activation:'ready',activation_reason:'verified'});
          result=[0,ready?'已声明插帧能力，无需软重启':'已补齐声明，已请求重载系统界面'];
        }
        else if (op==='factory-status') {
          if (s.factory_state==='active') {
            const originals=new Set(presets.map(line=>line.split('\t')[0]));
            s.factory_revoke_rows=String(rows().filter(line=>originals.has(line.split('\t')[0]) && line.split('\t')[3].split(/\s+/).includes('managed')).length);
          }
          result=[s.factory_state==='conflict'?1:0,fields(['factory_state','factory_token','factory_backup','factory_rows','factory_revoke_rows'])];
        }
        else if (op==='factory-prepare' || op==='factory-restore') {
          assert.equal(m[1],op+' '+s.factory_token+' --confirmed');
          if (op==='factory-prepare') {
            assert(['needs-confirm','restored'].includes(s.factory_state));
            presets=rows().filter(isPreset);
            games=rows().filter(line=>!isPreset(line)).join('\n');
            Object.assign(s,{factory_state:'active',factory_token:'d'.repeat(64),factory_rows:String(presets.length),factory_revoke_rows:'0',factory_backup:backup});
          } else {
            assert.equal(s.factory_state,'active');
            const original=new Set(presets.map(line=>line.split('\t')[0]));
            const revoke=rows().filter(line=>original.has(line.split('\t')[0]) && line.split('\t')[3].split(/\s+/).includes('managed')).length;
            games=rows().filter(line=>!original.has(line.split('\t')[0])).concat(presets).join('\n');
            Object.assign(s,{factory_state:'restored',factory_token:'e'.repeat(64),factory_rows:String(presets.length),factory_revoke_rows:String(revoke)});
          }
          result=[0,'factory=verified\naction='+op.slice('factory-'.length)+'\nbackup='+s.factory_backup];
        }
        else if (op==='games') result=[0,games];
        else if (op==='installed') result=[0,'app.test\ncom.android.camera\n;bad\n'];
        else if (op==='add'){
          if (s.v3==='1') games=rows().filter(line=>!line.startsWith(pkg+'\t')).concat(v3line(pkg,'Test')).join('\n');
          else games=`${pkg}\tTest\t60-120\tpower`;
          result=[0,s.profile!=='xfold2'?'frame_sync=verified count=1':'added'];
        }
        else if (op==='remove'){
          if (s.v3==='1') patch(pkg,c=>{ c[3]='extra'; c[4]='off'; c[5]='off'; });
          else games='';
          result=[0,'removed'];
        }
        else if (op==='remove-preset'){ games=''; result=[0,'removed']; }
        else if (op==='configure'){
          const a=m[1].split(' ');
          patch(pkg,c=>{ c[4]=a[2]; c[5]=a[3]; c[6]=a[4]; c[7]=a[5]; c[8]=a[6]; c[13]=a[7]; });
          result=[0,'frame_sync=verified count=1'];
        }
        else if (op==='member'){
          const a=m[1].split(' ');
          if (a[2]==='join') patch(pkg,c=>{ c[10]='owned'; c[11]='ok'; });
          else patch(pkg,c=>{ c[10]='absent'; c[11]='unknown'; });
          result=[0,a[2]==='join'?'已加入游戏魔盒':'已撤回游戏魔盒成员'];
        }
        else if (op==='sr'){
          const a=m[1].split(' ');
          patch(pkg,c=>{ c[9]=a[2]==='on'?'owned':'off'; });
          result=[0,a[2]==='on'?'已开启超分':'已关闭超分'];
        }
        else if (['prune','reset-gc','restart-gc'].includes(op)) result=[0,'ok'];
        else result=[1,'unexpected: '+op];
        if (['member','sr'].includes(op) && !result[0]) games=games.split('\n').filter(line=>{
          const f=line.split('\t');return f[3]!=='extra'||f[9]==='owned'||f[10]==='owned';
        }).join('\n');
        if (overrides.inline && ['configure','sr'].includes(op) && result[0]===0) {
          result=[0,result[1]+'\nsaved_row='+(games.split('\n').find(line=>line.startsWith(pkg+'\t'))||'')];
        }
        const send=()=>{active--;if(typeof ctx[callback]==='function') ctx[callback](...result);};
        if (op===overrides.hold) { overrides.release=send; } else queueMicrotask(send);
      }}};
  ctx.window=ctx;
  vm.runInNewContext(motion,ctx);vm.runInNewContext(js,ctx); await tick();
  return {n:nodes,calls,events,s,overrides,fire};
}
const game='app.test\tTest\t60-120\tpower';
const rowOf = (n,pkg) => n.gameList.children.find(c=>c.dataset.pkg===pkg);
const candOf = (n,pkg) => n.candidateList.children.find(c=>c.dataset.pkg===pkg);
const btn = (el,label) => el.children.find(c=>c.textContent===label);
async function confirmBoth({n,calls},scope) {
  await tick(); // queued status probe, then the first dialog
  assert.equal(n.mask.hidden,false);assert.match(n.dlgTitle.textContent,/1\/2/);assert.match(n.dlgBody.textContent,scope);
  const bodies=[n.dlgBody.textContent],before=calls.slice();
  n.dlgOk.onclick();await tick();assert.match(n.dlgTitle.textContent,/2\/2/);assert.deepEqual(calls,before);
  bodies.push(n.dlgBody.textContent);n.dlgOk.onclick();await tick();return bodies.join('\n');
}
module.exports={start,confirmBoth,flush,tick};
if (require.main===module) {
  process.once('beforeExit',unfinished);
  (async()=>{
  for(const profile of ['xfold2','xfold3pro','xfold6']) {
    const fold2=profile==='xfold2';
    const {n,calls,events}=await start({profile,model:fold2?'X Fold2':'X Fold3 Pro'});
     assert.deepEqual(calls,['entry-status','games']);assert.equal(n.frameArea.hidden,fold2);
    assert.equal(n.observerArea.hidden,false);assert.equal(n.stObserver.textContent,'未注册');
    assert.equal(n.srPathArea.hidden,true);assert.equal(n.joinRow.hidden,true);
    await n.importCard.onclick();assert.equal(n.candidateList.children.length,1);
    n.showSystem.checked=true;n.showSystem.onchange();assert.equal(n.candidateList.children.length,2);
    n.search.value='相机';n.search.oninput();assert.equal(n.candidateList.children.length,1);
    n.search.value='app.test';n.search.oninput();await n.candidateList.children[0].children[1].onclick();
    assert(calls.includes("add app.test 'O'\\''Brien'"));assert.equal(n.gameCount.textContent,'1');assert.match(n.toast.textContent,/已导入/);
    events.popstate();assert.equal(n.importSheet.hidden,true);
    const card=rowOf(n,'app.test');
    assert.equal(card.children.length,3);
    const sum=card.children[1].textContent;
    assert.match(sum,/提升/);assert.match(sum,/60→120/);assert.match(sum,/节能/);assert.match(sum,/开启（30→60）/);
    // No v3 metadata on the legacy routes. Don't clutter their cards with three unknown values.
    assert.doesNotMatch(sum,/超分|未知|成员|温控/);
    assert(!btn(card.children[2],'配置'));
    const remove=btn(card.children[2],'移除').onclick(); n.dlgOk.onclick();await remove;assert.equal(n.gameCount.textContent,'0');
     assert(!calls.some(op=>/^sync-frame(?: |$)/.test(op)));
     if (fold2) assert(!calls.some(op=>/^gw-/.test(op)));
  }
  const pre=await start({},game+' preset');
  const card=pre.n.gameList.children[0];
  assert.equal(card.children.length,3);
  assert.deepEqual(card.children[0].children.map(c=>c.textContent),['Test','app.test','原厂配置 · 尚未启用模块']);
  const del=btn(card.children[2],'移除');
  let request=del.onclick();pre.n.dlgOk.onclick();assert.match(pre.n.dlgBody.textContent,/厂商预置/);pre.n.dlgCancel.onclick();await request;assert.deepEqual(pre.calls,['entry-status','games']);
  request=del.onclick();pre.n.dlgOk.onclick();pre.n.dlgOk.onclick();await request;assert(pre.calls.includes('remove-preset app.test'));assert(!pre.calls.includes('remove app.test'));
  for(const [button,op] of [['btnResetGc','reset-gc --confirmed'],['btnPrune','prune --confirmed']]) {
    const {n,calls,events}=await start();
    let pending=n[button].onclick();n.dlgCancel.onclick();await pending;assert(!calls.includes(op));
    pending=n[button].onclick();n.dlgOk.onclick();assert.match(n.dlgTitle.textContent,/2\/2/);assert(!calls.includes(op));
    events.popstate();await pending;assert(!calls.includes(op));
    pending=n[button].onclick();n.dlgOk.onclick();n.dlgOk.onclick();await tick();assert.equal(calls.filter(x=>x===op).length,1);n.dlgOk.onclick();await pending;
  }
  const gw=await start({},game);assert(!('btnSync' in gw.n));
  const restart=gw.n.btnRestartGc.onclick();assert.equal(gw.n.mask.hidden,false);
  assert.equal(gw.n.dlgTitle.textContent,'重启游戏助手');gw.n.dlgOk.onclick();await restart;
  assert.deepEqual(gw.calls.slice(-2),['restart-gc','status']);assert.match(gw.n.toast.textContent,/核对侧栏/);
  assert.equal(gw.n.toast.hidden,false);await gw.n.btnRefresh.onclick();assert.equal(gw.n.toast.hidden,false);
  assert.equal(gw.fire(4200),1);assert.equal(gw.n.toast.hidden,true);
  for(const ini of ['1','unknown','0']) {
    const ready=await start({ini,ini_mount:ini==='0'?'unknown':'own'},game);assert(ready.n.btnReapply.disabled);
    await ready.n.btnReapply.onclick();
    assert.deepEqual(ready.calls,['entry-status','games']);
  }
  const missing={ini:'0',ini_mount:'none',declaration:'missing',activation:'unknown',activation_reason:'not_declared'};
  {
    const x=await start(missing,game);const {n,calls}=x;
    assert(!n.btnReapply.disabled);
    let p=n.btnReapply.onclick();await tick();assert.match(n.dlgTitle.textContent,/1\/2/);
    n.dlgCancel.onclick();await p;assert.deepEqual(calls,['entry-status','games','ini-status']);
    x.s.ini_token='f'.repeat(64); // must use the fresh probe, not the cached token
    p=n.btnReapply.onclick();await confirmBoth(x,/末尾追加/);await p;
    assert.deepEqual(calls.slice(3),['ini-status','reapply-cap '+x.s.ini_token,'status']);
    assert.match(n.toast.textContent,/已补齐声明/);assert(n.btnReapply.disabled && n.mask.hidden);
  }
  {
    const x=await start({ini_mount:'foreign',activation:'unknown',activation_reason:'external'},game);
    assert.deepEqual(x.calls,['entry-status','games','ini-status']);
    await confirmBoth(x,/不改写配置、不重启框架/);
    assert.deepEqual(x.calls.slice(3),['reapply-cap '+base.ini_token,'status']);
    assert.match(x.n.toast.textContent,/无需软重启/);assert.match(x.n.toast.textContent,/GameWatch 和游戏名单/);assert(x.n.mask.hidden && !x.n.btnRefresh.disabled && x.n.btnReapply.disabled);
  }
  {
    const x=await start(missing,game,{'reapply-cap':[0,'已补齐声明']});
    const p=x.n.btnReapply.onclick();await confirmBoth(x,/当前配置缺少/);
    assert.match(x.n.dlgBody.textContent,/未确认新增声明生效/);assert.equal(x.calls.at(-1),'status');
    x.n.dlgOk.onclick();await p;assert(!x.n.btnReapply.disabled);
  }
  assert(html.includes('class="bar"') && html.includes('class="card status-card"') && html.includes('class="card import-card"'));
  assert.match(html,/<input id="joinMember"[^>]*checked/);
  const css = fs.readFileSync(path.join(web,'style.css'),'utf8');
  assert.match(css,/--bg: #0d1014/);assert.match(css,/--accent: #ffb340/);assert.match(css,/--card: #161b22/);
  assert.match(html,/src="motion\.js"[\s\S]+src="app\.js"/);
  assert.doesNotMatch(js,/history\.(back|pushState)|\.animate\(|classicSheet/);
  assert.doesNotMatch(css,/classicSheet|cardIn|classic-float|classic-dim|classic-toast/);
  assert.match(css,/#gameList\.list \{[^}]*grid-template-columns: minmax\(0, 1fr\)/);
  assert.match(css,/@media \(min-width: 680px\)\s*\{\s*#gameList\.list \{[^}]*repeat\(2,/);
  assert.match(css,/@media \(prefers-color-scheme: light\)/);
  assert.doesNotMatch(html+js,/memberBtn|memberNote|saveCfg|saveHint|保存档位/);
  assert(css.includes('[hidden] { display: none !important; }'));
  assert(/\.game-summary \{[^}]*grid-template-columns: repeat\(2, minmax\(0, 1fr\)\)/.test(css));
  assert.match(css,/\.detail-sheet|\.detail-scroll/);
  assert.match(js,/游戏助手已停止/);assert.match(html,/重启游戏助手/);
  assert(!/gwArea|gwAuto|gwOn|gwOff|stGw|delayRange|stDelay|activation_pending|set-delay|可选省电|五秒|5 秒/.test(html+js));
  assert(!/btnSync|syncArea|syncHint|同步名单|runRaw\('sync-frame'\)/.test(html+js));
  const empty=await start({},'');assert.match(empty.n.gameList.children[0].textContent,/导入应用/);
  const inconsistent=await start({frame_count:'0'},game);
  assert.match(inconsistent.n.guide.textContent,/专表为空/);
  await inconsistent.n.btnRefresh.onclick();
  assert.deepEqual(inconsistent.calls,['entry-status','games','status','games']);
  {
    const x=await start({},game,{omitStatus:['main_user','can_write','activation','activation_reason']});
    assert(!x.n.importCard.disabled,'old status without new fields keeps compatible writes');
    assert.deepEqual(x.calls,['entry-status','games']);
  }
  const db=await start({frame_count:'pending'});assert(db.n.importCard.disabled);assert.deepEqual(db.calls,['entry-status']);
  for(const [result,reason] of [[[1,'','busy '+ 'x'.repeat(500)+'END'],/END/],[[0,'added\nframe_sync_warn=bad'],/frame_sync_warn/],[[0,'Runtime error: NOT NULL'],/NOT NULL/],[[0,'added'],/双库/]]) {
    const {n}=await start({},'',{add:result});await n.importCard.onclick();const done=n.candidateList.children[0].children[1].onclick();await tick();assert.match(n.dlgBody.textContent,reason);assert.equal(n.gameCount.textContent,'0');n.dlgOk.onclick();await done;
  }
  const failed=await start({profile:'xfold2'},'',{add:[0,'added']});await failed.n.importCard.onclick();const run=failed.n.candidateList.children[0].children[1].onclick();await tick();assert.match(failed.n.dlgBody.textContent,/重新读取/);failed.n.dlgOk.onclick();await run;
  const mismatch=await start({},game,{'entry-status':[1,'ERROR: 组件版本不匹配']});assert.equal(mismatch.n.importCard.disabled,true);assert.match(mismatch.n.dlgBody.textContent,/不匹配/);mismatch.n.dlgOk.onclick();

  // ---------- v3 (PD2337) protocol ----------
  {
    const {n,calls}=await start(v3status, v3line());
    assert.deepEqual(calls,['entry-status','games']);
    assert.equal(n.srPathArea.hidden,false); assert.match(n.stSrPath.textContent,/普通资格/);
    assert.equal(n.joinMember.checked,true); assert.equal(n.legacyFeedback.hidden,true);
    assert.match(n.stNova.textContent,/MEMC 开/); assert.match(n.stNova.textContent,/SR 关/);
    assert.equal(n.joinRow.hidden,false); assert(!n.linkPolicy.hidden);
    assert(html.includes('因系统应用限制，加入游戏魔盒后可能无法使用侧栏；不推荐导入系统相机，可能导致照片质量下降</p>'));
    assert.doesNotMatch(html+js,/禁止导入|禁止联动|仅支持相册联动|系统相机禁止/);
    const c=rowOf(n,'app.test'); const sum=c.children[1].textContent;
    assert.match(sum,/60→120/); assert.match(sum,/开启（30→60）/); assert.match(sum,/关闭/); assert.doesNotMatch(sum,/成员|未加入|只读/); assert.equal(c.children[1].children.length,4); assert.match(sum,/原厂策略/);
    assert(btn(c.children[2],'配置')); assert(btn(c.children[2],'移除'));
  }
  const open = ({n},pkg='app.test')=>btn(rowOf(n,pkg).children[2],'配置').onclick();
  const actions = x=>x.calls.filter(cmd=>/^(configure|sr|takeover|member|factory-prepare|factory-restore) /.test(cmd));
  const changed = async (x,ms=180)=>{assert.equal(x.fire(ms),1);await flush();};
  {
    const x=await start({...v3status,compat:'untested',gc_version:'1500802',gw_version:'250009'},v3line(),{inline:true});
    assert.equal(x.n.compat.textContent,'逐应用配置');assert.equal(x.n.stGc.textContent,'1500802');
    assert.equal(x.n.stVersion.textContent,'250009');assert(!x.n.joinRow.hidden);open(x);
    x.n.boost40120.onclick();await changed(x);x.n.srBtn.onclick();await changed(x);
    assert.deepEqual(actions(x),['configure app.test 40-120 on stock - - on','sr app.test on']);
    assert.equal(x.n.saveState.dataset.state,'saved');assert(x.n.mask.hidden);
  }
  for (const [flag,pattern] of [['stopped',/助手已停止/],['skipped',/已跳过/],['unknown',/无法确认/],['idle',/无需停止/],['failed',/未能确认/]]) {
    const x=await start(v3status,v3line(),{entryStop:flag});assert.match(x.n.toast.textContent,pattern);
    open(x);x.events.popstate();await x.n.btnRefresh.onclick();
    assert.deepEqual(x.calls,['entry-status','games','status','games']);
  }
  for (const inline of [false,true]) {
    const x=await start(v3status,v3line('app.test','Test','managed',{member:'existing',link:'ok'}),{inline});const {n}=x;
    open(x);assert.equal(n.fiOptions.hidden,false);assert.equal(n.srOptions.hidden,true);assert.equal(n.fiBtn.getAttribute('aria-checked'),'true');
    n.boost30120.onclick();n.boost40120.onclick();n.powerBtn.onclick();n.thermalRelaxed.onclick();
    assert.deepEqual(actions(x),[]);await changed(x);
    assert.deepEqual(actions(x),['configure app.test 40-120 off relaxed - - on']);
    assert.equal(n.saveState.dataset.state,'saved');assert.match(n.gameList.textContent,/40→120/);
    n.fiBtn.onclick();assert(n.fiOptions.hidden);await changed(x);assert.match(n.gameList.textContent,/已暂停/);
    assert.equal(n.fiBtn.getAttribute('aria-checked'),'false');assert(!n.srBtn.disabled);
    n.srBtn.onclick();assert(!n.srOptions.hidden);await changed(x);assert(n.fiOptions.hidden);
    n.fiBtn.onclick();assert(n.boost40120.classList.contains('active'));await changed(x);
    n.boostPowerOnly.onclick();assert(n.powerBtn.disabled);await changed(x);
    n.srBtn.onclick();await changed(x);assert(n.srOptions.hidden && !n.fiOptions.hidden);
    assert.deepEqual(actions(x).slice(1),['configure app.test 40-120 off relaxed - - off','sr app.test on',
      'configure app.test 40-120 off relaxed - - on','configure app.test off on relaxed - - on','sr app.test off']);
    assert.equal(x.calls.filter(k=>k==='games').length,inline?1:7);
    assert(!x.calls.includes('status'));assert(n.mask.hidden);assert(!n.fiBtn.disabled);
    n.srBtn.onclick();n.srBtn.onclick();await changed(x);assert.equal(actions(x).length,6);
    n.thermalCustom.onclick();
    for (const [h,c] of [['55','45'],['50','49'],['40','39'],['37','35'],['40','45'],['040','36'],['40','035'],['','36']]) {
      n.hotInput.value=h;n.coolInput.value=c;n.hotInput.oninput();await changed(x,430);
      assert.equal(n.saveState.dataset.state,'error');assert.equal(actions(x).length,6);
    }
    n.hotInput.value='40';n.coolInput.value='38';n.coolInput.oninput();await changed(x,430);
    assert.equal(actions(x).at(-1),'configure app.test off on custom 40 38 on');
    assert.equal(n.saveState.dataset.state,'saved');assert(!n.takeoverBtn.onclick || n.takeoverBtn.hidden);
    assert.equal(x.calls.filter(c=>c==='entry-status').length,1);
  }
  {
    const x=await start(v3status,v3line(),{hold:'configure',inline:true});open(x);
    x.n.boost40120.onclick();await changed(x);assert.equal(actions(x).length,1);
    assert(!x.n.fiBtn.disabled);x.n.boost4590.onclick();x.n.boost30120.onclick();x.n.srBtn.onclick();await changed(x);
    assert.equal(actions(x).length,1);x.overrides.hold=null;x.overrides.release();await flush();
    assert.deepEqual(actions(x),['configure app.test 40-120 on stock - - on','configure app.test 30-120 on stock - - on','sr app.test on']);
    assert(x.n.boost30120.classList.contains('active'));assert(!x.n.srOptions.hidden);assert.match(x.n.gameList.textContent,/30→120/);
  }
  {
    const x=await start(v3status,v3line()+'\n'+v3line('b.test','Other'),{inline:true});open(x);
    x.n.boost40120.onclick();x.events.popstate();await flush();assert(x.n.detailSheet.hidden);
    assert.deepEqual(actions(x),['configure app.test 40-120 on stock - - on']);assert.equal(x.fire(180),0);
    open(x,'b.test');assert(x.n.boost60120.classList.contains('active'));x.n.srBtn.onclick();x.events.pagehide();await flush();
    assert.equal(actions(x).at(-1),'sr b.test on');assert.equal(x.fire(180),0);
  }
  {
    const x=await start(v3status,v3line('app.test','Test','managed',{sr:'off',link:'conflict'}));open(x);
    assert.equal(x.n.fiBtn.disabled,true);assert.equal(x.n.srBtn.disabled,true);
    assert.equal(btn(rowOf(x.n,'app.test').children[2],'移除').disabled,true);
    x.n.fiBtn.onclick();x.n.srBtn.onclick();x.n.boost3060.onclick();assert.equal(x.fire(180),0);
    assert.equal(rowOf(x.n,'app.test').children[1].children.length,4);assert.match(x.n.gameList.textContent,/记录冲突/);
  }
  for (const [path,sr] of [['table','off'],['unknown','off'],['dimension','vendor'],['dimension','unknown']]) {
    const x=await start({...v3status,sr_path:path},v3line('app.test','Test','managed',{sr}));open(x);
    assert(x.n.srBtn.disabled && !x.n.srReason.hidden);assert(!x.n.fiBtn.disabled);x.n.srBtn.onclick();assert.deepEqual(actions(x),[]);
  }
  // The preset detail entry now opens global factory management, not a per-app takeover.
  const preset=v3line('app.test','Test','preset',{sr:'vendor',member:'existing',link:'ok'});
  const restored={...v3status,factory_state:'restored'};
  for (const [profile,button,kind] of [[missing,'btnReapply','ini'],[restored,'btnFactoryPrepare','factory']]) {
    const x=await start(profile);
    x.s[kind+'_token']='-'; // invalidated between the initial status and the confirmation probe
    const p=x.n[button].onclick();await tick();
    assert.match(x.n.dlgTitle.textContent,/未能确认结果/);x.n.dlgOk.onclick();await p;
    assert.deepEqual(x.calls,['entry-status','games',kind+'-status']);
  }
  {
    const x=await start({...v3status,factory_state:'needs-confirm',factory_backup:'-',factory_rows:'6'},
      [preset,v3line('other.test','Other','preset',{sr:'off'}),v3line('keep.test','Keep')].join('\n'));
    const {n,calls}=x;
    assert.deepEqual(calls,['entry-status','games']);assert(n.btnPrune.hidden && !n.factoryArea.hidden);
    assert.match(n.dlgTitle.textContent,/1\/2/);assert.match(n.dlgBody.textContent,/目标行数：6/);
    n.dlgCancel.onclick();await tick();assert.deepEqual(actions(x),[]);assert(!n.btnFactoryPrepare.disabled);
    let p=n.btnFactoryPrepare.onclick();await tick();n.dlgOk.onclick();assert.match(n.dlgTitle.textContent,/2\/2/);
    assert.match(n.dlgBody.textContent,/校验备份/);x.events.popstate();await p;assert.deepEqual(actions(x),[]);

    open(x);assert(!n.takeoverArea.hidden && !n.takeoverBtn.disabled);assert(n.fiBtn.disabled);
    const fresh='f'.repeat(64);x.s.factory_token=fresh;
    p=n.takeoverBtn.onclick();await tick();assert(n.detailSheet.hidden);assert.deepEqual(actions(x),[]);
    await confirmBoth(x,/全部原厂插帧、节能和超分/);
    const prepare='factory-prepare '+fresh+' --confirmed';
    assert.deepEqual(calls.slice(-4),['factory-status',prepare,'status','games']);
    assert.equal(n.dlgTitle.textContent,'处理完成');assert(n.dlgBody.textContent.includes(backup));
    assert.deepEqual(n.gameList.children.map(c=>c.dataset.pkg),['keep.test']);
    n.dlgOk.onclick();await p;assert(n.btnFactoryPrepare.hidden && !n.btnFactoryRestore.hidden && !n.btnFactoryRestore.disabled);

    // Import an overlapping app; restore must return its preset without losing unrelated imports.
    n.joinMember.checked=false;await n.importCard.onclick();await candOf(n,'app.test').children[1].onclick();x.events.popstate();
    open(x);assert(!n.fiBtn.disabled && !n.fiOptions.hidden && n.takeoverArea.hidden && n.takeoverBtn.hidden);x.events.popstate();
    const restore='factory-restore '+x.s.factory_token+' --confirmed';
    p=n.btnFactoryRestore.onclick();const restorePrompt=await confirmBoth(x,/撤回与原厂范围重叠/);
    assert.deepEqual(calls.slice(-4),['factory-status',restore,'status','games']);
    assert.equal(n.dlgTitle.textContent,'处理完成');assert(n.dlgBody.textContent.includes(backup));
    assert.match(n.dlgBody.textContent,/数据库核对不代表游戏缓存已刷新/);assert.match(n.dlgBody.textContent,/重启游戏助手/);
    assert.match(restorePrompt,/恢复目标行数：2/);assert.match(restorePrompt,/撤销 1 条重叠模块记录/);
    n.dlgOk.onclick();await p;assert(n.btnFactoryRestore.hidden && !n.btnFactoryPrepare.hidden && !n.btnFactoryPrepare.disabled);
    assert.equal(n.gameCount.textContent,'3');assert(rowOf(n,'keep.test'));
    assert.match(rowOf(n,'app.test').textContent,/原厂记录/);assert.match(rowOf(n,'other.test').textContent,/原厂配置/);
    assert.deepEqual(actions(x),[prepare,restore]);assert(n.mask.hidden);
    assert.equal(calls.filter(c=>c.startsWith('factory-prepare ')).length,1,'restore must not auto-reprepare');
    p=n.btnFactoryPrepare.onclick();await confirmBoth(x,/全部原厂插帧/);
    assert.equal(calls.filter(c=>c.startsWith('factory-prepare ')).length,2,'restored state should allow manual re-enable');
    assert.equal(n.dlgTitle.textContent,'处理完成');n.dlgOk.onclick();await p;
  }
  for (const [failure,why] of [[[1,'ERROR: 备份失败'],/备份失败/],
      [[0,'factory=verified\naction=prepare\nbackup='+backup],/未确认原厂配置处理结果/]]) {
    const x=await start(restored,preset,{'factory-prepare':failure});const {n}=x;
    const p=n.btnFactoryPrepare.onclick();await confirmBoth(x,/全部原厂插帧/);
    assert.deepEqual(x.calls.slice(-4),['factory-status','factory-prepare '+restored.factory_token+' --confirmed','status','games']);
    assert.match(n.dlgBody.textContent,why);n.dlgOk.onclick();await p;open(x);assert(n.fiBtn.disabled);assert.equal(actions(x).length,1);
  }
  {
    const x=await start(restored,preset,{'factory-prepare':()=>{
      x.s.factory_state='refilled';x.s.factory_token='-';
      return [1,'ERROR: factory 状态或 token 已变化，请刷新 WebUI 后重新确认'];
    }});
    const p=x.n.btnFactoryPrepare.onclick();await confirmBoth(x,/全部原厂插帧/);
    assert.deepEqual(x.calls.slice(-2),['status','games']);assert.equal(actions(x).length,1);
    assert.match(x.n.dlgBody.textContent,/已变化/);assert.match(x.n.factoryInfo.textContent,/保留现有备份/);
    x.n.dlgOk.onclick();await p;assert(x.n.btnFactoryPrepare.hidden && x.n.btnFactoryRestore.hidden);
    assert(x.n.btnResetGc.disabled && x.n.btnPrune.disabled && !x.n.btnRestartGc.disabled);
    const del=btn(rowOf(x.n,'app.test').children[2],'移除');assert(del.disabled);
    await del.onclick();await x.n.btnResetGc.onclick();assert(x.n.mask.hidden);assert.equal(actions(x).length,1);
  }
  {
    const x=await start(restored,preset,{'factory-status':()=>{
      x.s.factory_state='conflict';x.s.factory_reason='plan';x.s.factory_token='-';
      return [1,'factory_state=conflict\nfactory_reason=plan'];
    }});
    const p=x.n.btnFactoryPrepare.onclick();await flush();
    assert.deepEqual(x.calls.slice(-3),['factory-status','status','games']);assert.deepEqual(actions(x),[]);
    assert.match(x.n.factoryInfo.textContent,/备份恢复计划/);
    x.n.dlgOk.onclick();await p;assert(x.n.importCard.disabled);
  }
  for (const factory_state of ['active','needs-confirm','restored']) {
    const x=await start({...v3status,factory_state,factory_rows:'0'});
    assert(x.n.btnFactoryPrepare.hidden && x.n.btnFactoryRestore.hidden && x.n.mask.hidden);
    assert.deepEqual(x.calls,['entry-status','games']);
  }
  for (const [op,result,pattern] of [
    ['configure',[0,'frame_sync=verified count=1'],/档位与回读不一致/],['configure',[1,'ERROR: 保存失败'],/保存失败/],
    ['configure',[0,'frame_sync=verified count=1\nsaved_row='+v3line('other.app')],/回读不匹配/],
    ['sr',[0,'ok'],/超分资格与回读不一致/],['sr',[1,'ERROR: 超分回执失败'],/超分回执失败/]]) {
    const x=await start(v3status,v3line(),{[op]:result});open(x);
    (op==='sr'?x.n.srBtn:x.n.boost40120).onclick();await changed(x);assert(!x.n.mask.hidden);assert.match(x.n.dlgBody.textContent,pattern);
    x.n.dlgOk.onclick();await flush();assert.equal(actions(x).length,1);
    assert.equal(x.n.saveState.dataset.state,'error');assert(x.n.boost60120.classList.contains('active'));assert(x.n.srOptions.hidden);
  }
  {
    const x=await start(v3status,v3line('app.test','Test','managed',{monitor:'active',sr:'owned',member:'owned'}));
    assert.equal(rowOf(x.n,'app.test').children[1].children.length,4);assert.doesNotMatch(x.n.gameList.textContent,/成员/);open(x);
    assert(!x.n.srOptions.hidden);assert.match(html,/若原始分辨率较高，开启超分可能导致清晰度下降。/);
    x.n.srBtn.onclick();assert(x.n.srOptions.hidden);await changed(x);assert(!x.n.fiBtn.disabled);
  }
  // User identity and per-device write channel fail closed; non-main users never request lists.
  for (const identity of ['0','unknown']) {
    const x=await start({...v3status,main_user:identity,can_write:'0',factory_state:'needs-confirm'},v3line());
    assert.deepEqual(x.calls,['entry-status']);
    assert.match(x.n.capBadge.textContent,/非主用户|不可写/);
    assert(x.n.accessNote.textContent.length>0 && !x.n.accessNote.hidden);
    assert(x.n.importCard.disabled && x.n.btnRestartGc.disabled && x.n.btnResetGc.disabled);
    assert(x.n.btnFactoryPrepare.disabled);assert(x.n.mask.hidden);
    await x.n.importCard.onclick();await x.n.btnRestartGc.onclick();await x.n.btnFactoryPrepare.onclick();
    assert.deepEqual(x.calls,['entry-status']);assert(x.n.mask.hidden);
  }
  {
    const x=await start({...v3status,main_user:'1',can_write:'0'},v3line());
    assert.deepEqual(x.calls,['entry-status','games']);
    assert(x.n.importCard.disabled && x.n.btnRestartGc.disabled);
    assert(btn(rowOf(x.n,'app.test').children[2],'配置').disabled);
    await x.n.btnRestartGc.onclick();await x.n.importCard.onclick();
    assert.deepEqual(x.calls,['entry-status','games']);assert(x.n.mask.hidden);
  }
  {
    const empty=await start({...v3status,factory_state:'empty',factory_token:'-',factory_rows:'0'});
    assert(!empty.n.factoryArea.hidden && empty.n.btnFactoryPrepare.hidden && empty.n.btnFactoryRestore.hidden);
    assert.match(empty.n.factoryInfo.textContent,/没有可处理的原厂规则/);
    assert(!empty.calls.includes('factory-prepare'));
    const refill=await start({...v3status,factory_state:'refilled',factory_rows:'3'},'',{installed:[0,'app.test\n']});
    assert(refill.n.btnFactoryPrepare.hidden && refill.n.btnFactoryRestore.hidden);
    assert.match(refill.n.factoryInfo.textContent,/保留现有备份/);assert.match(refill.n.factoryInfo.textContent,/普通无冲突目标/);
    await refill.n.importCard.onclick();await candOf(refill.n,'app.test').children[1].onclick();
    assert(refill.calls.some(c=>c.startsWith('add app.test ')));
    assert.equal(refill.calls.filter(c=>c.startsWith('factory-prepare ')).length,0);
  }
  for (const [state,reason] of [['pending','hal_wait'],['unknown','ownership_unknown']]) {
    const x=await start({...base,activation:state,activation_reason:reason},game);
    assert(x.n.btnReapply.disabled);await x.n.btnReapply.onclick();
    assert.deepEqual(x.calls,['entry-status','games']);assert(x.n.mask.hidden);
    assert.match(x.n.capBadge.textContent,/激活中|未确认/);
  }
  {
    const x=await start({...base,activation:'unknown',activation_reason:'unverified'},game);
    assert(!x.n.btnReapply.disabled);assert.equal(x.n.btnReapply.textContent,'确认能力激活');
    const p=x.n.btnReapply.onclick();await confirmBoth(x,/没有可核验的激活回执/);
    await p;assert.equal(x.s.activation,'ready');assert.equal(x.calls.at(-2),'reapply-cap '+base.ini_token);
    assert.match(x.n.toast.textContent,/能力激活已回读确认/);
  }
  {
    const x=await start({...base,activation:'failed',activation_reason:'hal_timeout'},game);
    const {n,calls}=x;assert(!n.btnReapply.disabled);assert.equal(n.btnReapply.textContent,'重试能力激活');
    assert.match(n.capBadge.className,/badge-bad/);assert.match(n.guide.textContent,/HAL 激活超时/);
    x.s.ini_token='f'.repeat(64); // ini-status must replace the cached status token
    const p=n.btnReapply.onclick();await confirmBoth(x,/可能立即软重启/);
    assert.match(n.dlgBody.textContent,/当前应用会中断/);assert.match(n.dlgBody.textContent,/请保存工作/);
    assert.doesNotMatch(n.dlgBody.textContent,/[a-f0-9]{64}/i);
    await p;
    assert.deepEqual(calls.slice(2),['ini-status','reapply-cap '+'f'.repeat(64),'status']);
    assert.equal(x.s.activation,'ready');assert(n.btnReapply.disabled);assert.match(n.toast.textContent,/能力激活已回读确认/);
  }
  {
    const x=await start({...base,activation:'failed',activation_reason:'interrupted'},game);
    let p=x.n.btnReapply.onclick();await tick();x.n.dlgOk.onclick();x.n.dlgCancel.onclick();await p;
    assert(!x.calls.some(c=>c.startsWith('reapply-cap ')));
    x.s.ini_mount='unknown';x.s.activation='unknown';x.s.activation_reason='ownership_unknown';
    p=x.n.btnReapply.onclick();await tick();assert.match(x.n.dlgBody.textContent,/已变化/);
    x.n.dlgOk.onclick();await p;assert(x.n.btnReapply.disabled && !x.calls.some(c=>c.startsWith('reapply-cap ')));
  }
  {
    const x=await start({...base,activation:'failed',activation_reason:'zygote_timeout'},game,{'reapply-cap':[0,'activated']});
    const p=x.n.btnReapply.onclick();await confirmBoth(x,/Zygote 激活超时/);
    assert.match(x.n.dlgBody.textContent,/能力激活仍失败/);assert.equal(x.s.activation,'failed');
    x.n.dlgOk.onclick();await p;assert(!x.n.btnReapply.disabled);
  }
  {
    const x=await start({...v3status,factory_rows:'2',factory_revoke_rows:'1'},preset,{'factory-status':[0,'factory_state=active\nfactory_token='+v3status.factory_token+'\nfactory_rows=2\nfactory_backup='+backup]});
    const p=x.n.btnFactoryRestore.onclick();await flush();
    assert.match(x.n.dlgBody.textContent,/原厂配置状态已变化/);
    assert(!x.calls.some(c=>c.startsWith('factory-restore ')));
    x.n.dlgOk.onclick();await p;
  }
  // ---------- v3 import: default checkbox, linkage, partial failure, system rules ----------
  const inst=[0,'app.test\ncom.vivo.gallery\ncom.android.camera\ncom.vivo.other\n'];
  const conflict={...v3status,factory_state:'conflict',factory_token:'-'};
  for (const profile of [conflict,{...conflict,factory_reason:'identity'},{...conflict,factory_reason:'digest'},
                         {...conflict,factory_reason:'oem_rows'},{...conflict,factory_reason:'plan'}]) {
    const {n,calls}=await start(profile);
    assert(n.btnFactoryPrepare.hidden && n.btnFactoryRestore.hidden);
    if (profile.factory_reason) assert(n.factoryInfo.textContent.includes(profile.factory_reason));
    assert(n.importCard.disabled); await n.importCard.onclick();
    assert.deepEqual(calls,['entry-status','games']);
  }
  {
    const {n,calls}=await start(v3status, '', {installed:inst});
    n.joinMember.checked=true;
    await n.importCard.onclick();
    await candOf(n,'app.test').children[1].onclick();
    const ai=calls.findIndex(x=>x.startsWith('add app.test'));
    const mi=calls.indexOf('member app.test join');
    assert(ai>=0 && mi>ai);
    assert(calls.some(x=>x==='status') && calls.filter(x=>x==='games').length>=2);
    assert.match(n.toast.textContent,/数据库名单已核对/);assert.match(n.toast.textContent,/离开游戏后/);assert.match(n.toast.textContent,/重启游戏助手/);
    assert.match(n.toast.textContent,/不代表游戏缓存已刷新/);assert(!calls.includes('restart-gc'));
    assert.doesNotMatch(rowOf(n,'app.test').children[1].textContent,/成员/);
  }
  {
    const x=await start(v3status,preset,{installed:[0,'app.test\n']});
    await x.n.importCard.onclick();
    const candidate=candOf(x.n,'app.test');
    assert.equal(candidate.children[1].textContent,'原厂预置 · 尚未导入模块');
    assert(candidate.children.every(c=>typeof c.onclick!=='function'));
  }
  {
    const x=await start(v3status,'',{installed:[0,'app.test\n'],hold:'add'});
    await x.n.importCard.onclick();
    const p=candOf(x.n,'app.test').children[1].onclick();await flush();
    assert.equal(x.calls.at(-1).split(' ')[0],'add');
    assert.equal(x.fire(30000),1);
    x.overrides.hold=null;x.overrides.release();await flush();
    assert.match(x.n.dlgBody.textContent,/等待管理器超过 30 秒/);
    assert.match(x.n.dlgBody.textContent,/勿重复操作/);
    assert.doesNotMatch(x.n.toast.textContent,/已导入/);
    x.n.dlgOk.onclick();await p;
  }
  {
    const {n,calls}=await start(v3status, '', {installed:inst});
    n.joinMember.checked=false;
    await n.importCard.onclick();
    await candOf(n,'app.test').children[1].onclick();
    assert(calls.some(x=>x.startsWith('add app.test'))); assert(!calls.some(x=>x.startsWith('member ')));
  }
  {
    const {n,calls}=await start(v3status, '', {installed:inst, member:[1,'ERROR: 成员写入失败']});
    n.joinMember.checked=true;
    await n.importCard.onclick();
    const p=candOf(n,'app.test').children[1].onclick(); await flush();
    assert.match(n.dlgBody.textContent,/插帧已导入，成员未确认/);
    assert(calls.some(x=>x.startsWith('add app.test'))); assert(calls.includes('member app.test join'));
    assert(calls.filter(x=>x==='games').length>=2); assert(calls.includes('status'));
    assert.equal(n.gameCount.textContent,'1');
    n.dlgOk.onclick(); await p;
    assert.equal(n.mask.hidden,true);
  }
  {
    const {n,calls}=await start(v3status, '', {installed:inst, member:[0,'已加入游戏魔盒']});
    n.joinMember.checked=true;
    await n.importCard.onclick();
    const p=candOf(n,'app.test').children[1].onclick(); await flush();
    assert.match(n.dlgBody.textContent,/插帧已导入，成员未确认/);
    n.dlgOk.onclick(); await p;
  }
  {
    const {n,calls}=await start(v3status, '', {installed:inst});
    n.joinMember.checked=true;
    await n.importCard.onclick();
    n.showSystem.checked=true; n.showSystem.onchange();
    const cam=candOf(n,'com.android.camera');
    assert.equal(cam.children[1].textContent,'导入');assert.equal(typeof cam.children[1].onclick,'function');
    await candOf(n,'com.vivo.gallery').children[1].onclick();
    assert(calls.some(x=>x.startsWith('add com.vivo.gallery'))); assert(calls.includes('member com.vivo.gallery join'));
  }
  {
    const {n,calls}=await start(v3status, '', {installed:inst});
    n.joinMember.checked=true;
    await n.importCard.onclick();
    n.showSystem.checked=true; n.showSystem.onchange();
    const other=candOf(n,'com.vivo.other');
    const importing=other.children[1].onclick();n.joinMember.checked=false;await importing;
    assert(calls.some(x=>x.startsWith('add com.vivo.other'))); assert(calls.includes('member com.vivo.other join'));
  }
  // ---------- v3 remove keeps extra, extra-only independent revoke / reimport ----------
  {
    const line=v3line('app.test','Test','managed',{sr:'owned',member:'owned',link:'ok'});
    const {n,calls}=await start(v3status, line);
    const del=btn(rowOf(n,'app.test').children[2],'移除');
    let p=del.onclick(); n.dlgOk.onclick(); await p;
    assert(calls.includes('remove app.test')); assert(!calls.some(x=>x.startsWith('remove-preset')));
    assert.equal(n.mask.hidden,true); assert.match(n.toast.textContent,/保留/);
    assert.equal(n.gameCount.textContent,'1');
    const c=rowOf(n,'app.test');
    assert.doesNotMatch(c.children[1].textContent,/成员/); assert.match(c.children[1].textContent,/普通资格·模块/);
    assert(btn(c.children[2],'配置')); assert(!btn(c.children[2],'移除'));
    btn(c.children[2],'配置').onclick();
    assert.equal(n.detailFI.hidden,true);
  }
  {
    const x=await start(v3status,v3line('app.test','Test','extra',{sr:'owned',member:'existing'}),{inline:true});
    open(x);assert(x.n.detailFI.hidden && !x.n.srOptions.hidden);x.n.srBtn.onclick();await changed(x);
    assert.deepEqual(actions(x),['sr app.test off']);assert.equal(x.n.gameCount.textContent,'0');assert(x.n.detailSheet.hidden);
  }
  {
    const line=v3line('app.test','Test','extra',{sr:'off',member:'owned',link:'ok'});
    const {n,calls}=await start(v3status, line);
    n.joinMember.checked=false;
    await n.importCard.onclick();
    const row=candOf(n,'app.test');
    assert.equal(row.children[1].textContent,'重新导入');
    await row.children[1].onclick();
    assert(calls.some(x=>x.startsWith('add app.test')));
    assert(btn(rowOf(n,'app.test').children[2],'移除'));
  }
  {
    const fn=(pkg,_c,patch)=>{ patch(pkg,c=>{c[10]='owned';c[11]='ok';}); return [1,'ERROR: 成员命令失败']; };
    const {n,calls}=await start(v3status, '', {installed:inst, member:fn});
    n.joinMember.checked=true;
    await n.importCard.onclick();
    const p=candOf(n,'app.test').children[1].onclick();await flush();assert.match(n.dlgBody.textContent,/成员命令失败/);n.dlgOk.onclick();await p;
    assert(calls.includes('member app.test join')); assert.equal(n.mask.hidden,true);
  }
  {
    const line=v3line('com.android.camera','相机','extra',{sr:'off',member:'owned',link:'ok'});
    const {n}=await start(v3status, line, {installed:[0,'app.test\ncom.android.camera\n']});
    n.showSystem.checked=true; await n.importCard.onclick();
    const cam=candOf(n,'com.android.camera');
    assert.equal(cam.children[1].textContent,'重新导入');
    assert.equal(typeof cam.children[1].onclick,'function');
    assert(!btn(rowOf(n,'com.android.camera').children[2],'移除'));
  }
  for (const join of [true,false]) {
    const x=await start(v3status,'',{installed:inst,packagesInfo:join?[{packageName:'com.android.camera',isSystem:true,label:'相机'}]:[]});
    const {n,calls}=x;n.joinMember.checked=join;await n.importCard.onclick();
    assert(!candOf(n,'com.android.camera'));n.showSystem.checked=true;n.showSystem.onchange();
    const cam=candOf(n,'com.android.camera');assert.equal(cam.children[1].textContent,'导入');
    await cam.children[1].onclick();assert(calls.some(c=>c.startsWith('add com.android.camera')));
    assert.equal(calls.includes('member com.android.camera join'),join);
    x.events.popstate();await flush();open(x,'com.android.camera');
    assert(!n.fiBtn.disabled && !n.srBtn.disabled && n.takeoverArea.hidden);
  }
  {
    const x=await start(restored,v3line('com.android.camera','相机','preset',{sr:'vendor'}));
    const bar=x.n.gameList.children[0].children[2];assert(!btn(bar,'移除') && !btn(bar,'配置'));
  }
  console.log('WebUI PASS: legacy compatibility, user/write guards, activation retry, factory prepare/restore/re-enable, stale and conflicting states, cache guidance, timeout, responsive summaries, autosave and readback');
  })().catch(e=>{console.error(e);process.exitCode=1;}).finally(()=>process.off('beforeExit',unfinished));
}
