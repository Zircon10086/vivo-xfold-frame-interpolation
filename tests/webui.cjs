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
function element() {
  const classes=new Set();
  return {attrs:{},setAttribute(k,v){this.attrs[k]=v;},getAttribute(k){return this.attrs[k];},style:{},dataset:{},parentElement:{dataset:{}},children:[],value:'',classList:{add(...a){a.forEach(c=>classes.add(c));},remove(...a){a.forEach(c=>classes.delete(c));},contains:c=>classes.has(c)},focus(){},
    querySelector(){return this.panel||(this.panel=element());},remove(){if(this.parent)this.parent.children=this.parent.children.filter(x=>x!==this);},
    appendChild(child){ child.parent=this;this.children.push(child); }, set textContent(v){this.valueText=String(v); this.children=[];},get textContent(){return (this.valueText||'')+this.children.map(c=>c.textContent).join('');}};
}
const base = {model:'X Fold3 Pro',profile:'xfold3pro',compat:'matched',gw_version:'250008',ini:'1',memc:'1',gw_observer:'no',frame_count:'1',gw_state:'mounted',gw_mode:'auto',nova_supported:'1',delay:4};
  const v3status = {v3:'1',sr_path:'dimension',nova_memc:'1',nova_sr:'0'};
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
        calls.push(m[1]); assert.equal(++active,1,'commands overlapped');const [op,pkg]=m[1].split(' ');
        let result;
        if (typeof overrides[op]==='function') result=overrides[op](pkg, m[1], patch);
        else if (op in overrides) result=overrides[op];
        else if (op==='status' || op==='entry-status') result=[0,(op==='entry-status' ? 'entry_stop='+(overrides.entryStop||'idle')+'\n' : '')+Object.entries(s).map(([k,v])=>k+'='+v).join('\n')];
        else if (op==='games') result=[0,games];
        else if (op==='installed') result=[0,'app.test\ncom.android.camera\n;bad\n'];
        else if (op==='add'){
          if (s.v3==='1') games=v3line(pkg, 'Test');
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
        else if (op==='takeover'){
          assert.equal(m[1],'takeover '+pkg+' --confirmed '+games.split('\n').find(r=>r.startsWith(pkg+'\t')).split('\t')[9]);
          let sr;
          patch(pkg,c=>{assert.equal(c[3],'preset');sr=c[9]==='vendor'?'owned':'off';c.splice(2,12,'60-120','managed','60-120','on','stock','-','-',sr,c[10],'ok','unknown','on');});
          result=[0,'takeover=verified\nbackup=/data/adb/vivo-xfold-fi-pd2337/backups/takeover-test\nsr='+sr];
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
        else if (['prune','reset-gc','restart-gc','reapply-cap'].includes(op)) result=[0,'ok'];
        else result=[1,'unexpected: '+op];
        if (['member','sr'].includes(op) && !result[0]) games=games.split('\n').filter(line=>{
          const f=line.split('\t');return f[3]!=='extra'||f[9]==='owned'||f[10]==='owned';
        }).join('\n');
        if (overrides.inline && ['configure','sr'].includes(op) && result[0]===0) {
          result=[0,result[1]+'\nsaved_row='+(games.split('\n').find(line=>line.startsWith(pkg+'\t'))||'')];
        }
        const send=()=>{active--;ctx[callback](...result);};
        if (op===overrides.hold) { overrides.release=send; } else queueMicrotask(send);
      }}};
  ctx.window=ctx;
  vm.runInNewContext(motion,ctx);vm.runInNewContext(js,ctx); await tick();
  return {n:nodes,calls,events,s,overrides,fire};
}
const game='app.test\tTest\t60-120\tpower';
const rowOf = (n,pkg) => n.gameList.children.find(c=>c.children[0] && c.children[0].children.some(x=>x.textContent===pkg)) || n.gameList.children[0];
const candOf = (n,pkg) => n.candidateList.children.find(r=>r.children[0] && r.children[0].children.some(x=>x.textContent===pkg));
const btn = (el,label) => el.children.find(c=>c.textContent===label);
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
  for(const ini of ['1','unknown']) {
    const ready=await start({ini},game);assert(ready.n.btnReapply.disabled);
    await ready.n.btnReapply.onclick();
    assert(!ready.calls.includes('reapply-cap'));
  }
  const absent=await start({ini:'0'},game,{ 'reapply-cap':[0,'已声明插帧能力，无需软重启'] });
  assert(!absent.n.btnReapply.disabled);
  const reapply=absent.n.btnReapply.onclick();if(!absent.n.mask.hidden) absent.n.dlgOk.onclick();await reapply;
  assert(absent.calls.includes('reapply-cap'));assert.match(absent.n.toast.textContent,/无需软重启/);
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
  const actions = x=>x.calls.filter(cmd=>/^(configure|sr|takeover|member) /.test(cmd));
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
  for (const sr of ['vendor','off']) {
    const x=await start(v3status,v3line('app.test','Test','preset',{sr,member:'existing',link:'ok'}));const {n}=x;open(x);
    assert(!n.takeoverArea.hidden && !n.takeoverBtn.disabled);assert(n.fiBtn.disabled);
    let p=n.takeoverBtn.onclick();assert.match(n.dlgTitle.textContent,/1\/2/);n.dlgCancel.onclick();await p;assert.deepEqual(actions(x),[]);
    p=n.takeoverBtn.onclick();n.dlgOk.onclick();assert.match(n.dlgTitle.textContent,/2\/2/);assert.match(n.dlgBody.textContent,/不提供恢复/);
    x.events.popstate();await p;assert.deepEqual(actions(x),[]);
    p=n.takeoverBtn.onclick();n.dlgOk.onclick();assert.deepEqual(actions(x),[]);n.dlgOk.onclick();await p;
    assert.deepEqual(actions(x),['takeover app.test --confirmed '+sr]);assert(n.takeoverArea.hidden && n.takeoverBtn.hidden);
    assert(!n.fiBtn.disabled && !n.fiOptions.hidden);assert.equal(n.srOptions.hidden,sr==='off');assert.match(n.toast.textContent,/备份/);
  }
  for (const failure of [[1,'ERROR: 备份失败'],[0,'takeover=verified\nbackup=/tmp/bak\nsr=owned']]) {
    const x=await start(v3status,v3line('app.test','Test','preset',{sr:'vendor'}),{takeover:failure});open(x);const {n}=x;
    const p=n.takeoverBtn.onclick();n.dlgOk.onclick();n.dlgOk.onclick();await flush();
    assert.match(n.dlgBody.textContent,/备份失败|接管回读未确认/);n.dlgOk.onclick();await p;assert(n.fiBtn.disabled);assert.equal(actions(x).length,1);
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
  // ---------- v3 import: default checkbox, linkage, partial failure, system rules ----------
  const inst=[0,'app.test\ncom.vivo.gallery\ncom.android.camera\ncom.vivo.other\n'];
  {
    const {n,calls}=await start(v3status, '', {installed:inst});
    n.joinMember.checked=true;
    await n.importCard.onclick();
    await candOf(n,'app.test').children[1].onclick();
    const ai=calls.findIndex(x=>x.startsWith('add app.test'));
    const mi=calls.indexOf('member app.test join');
    assert(ai>=0 && mi>ai);
    assert(calls.some(x=>x==='status') && calls.filter(x=>x==='games').length>=2);
    assert.match(n.toast.textContent,/已核对魔盒名单/);
    assert.doesNotMatch(rowOf(n,'app.test').children[1].textContent,/成员/);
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
    const x=await start(v3status,v3line('com.android.camera','相机','preset',{sr:'vendor'}));
    const bar=x.n.gameList.children[0].children[2];assert(!btn(bar,'移除') && !btn(bar,'配置'));
  }
  console.log('WebUI PASS: startup once, responsive 2x2 summaries, themes, coalesced writes, in-flight changes, closed-page flush, ownership, confirmation, recovery and readback');
})().catch(e=>{console.error(e);process.exitCode=1;});
