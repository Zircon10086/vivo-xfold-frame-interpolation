// Node only: exercise the real WebUI event handlers with simulated KSU and history.
const fs = require('node:fs');
const path = require('node:path');
const assert = require('node:assert/strict');
const vm = require('node:vm');
const web = path.join(__dirname,'../module/webroot');
const js = fs.readFileSync(path.join(web,'app.js'),'utf8');
const html = fs.readFileSync(path.join(web,'index.html'),'utf8');
const ids = [...html.matchAll(/id="([^"]+)"/g)].map(m => m[1]);
assert.equal(new Set(ids).size,ids.length);
for (const [,id] of js.matchAll(/(?:\$|text|action)\('([^']+)'/g)) assert(ids.includes(id),id);
assert(!/https?:\/\//.test(html));
const tick = () => new Promise(resolve => setImmediate(resolve));
function element() {
  const classes=new Set();
  return {style:{},dataset:{},parentElement:{dataset:{}},children:[],value:'',classList:{add(...a){a.forEach(c=>classes.add(c));},remove(...a){a.forEach(c=>classes.delete(c));},contains:c=>classes.has(c)},focus(){},
    appendChild(child){ this.children.push(child); }, set textContent(v){this.valueText=String(v); this.children=[];},get textContent(){return this.valueText||'';}};
}
const base = {model:'X Fold3 Pro',profile:'xfold3pro',compat:'matched',gw_version:'250008',ini:'1',memc:'1',gw_observer:'no',frame_count:'1',gw_state:'mounted',gw_mode:'auto',nova_supported:'1',delay:4};
async function start(profile={}, games='', overrides={}) {
  const nodes=Object.fromEntries(ids.map(id=>[id,element()]));
  for (const [,id] of html.matchAll(/id="([^"]+)"[^>]*\bhidden/g)) nodes[id].hidden=true;
  const events={},calls=[],s={...base,...profile},timers=new Map(); let active=0;
  const fire = ms => {
    const due=[...timers].filter(([,delay])=>delay===ms);
    for(const [fn] of due){timers.delete(fn);fn();} return due.length;
  };
  const ctx={document:{getElementById:id=>nodes[id],createElement:element,body:element()},
    setTimeout(fn,ms){if(!ms)return setImmediate(fn);timers.set(fn,ms);return fn;},clearTimeout:fn=>timers.delete(fn),addEventListener:(n,f)=>events[n]=f,
    history:{pushState(){},back(){events.popstate();}},ksu:{fullScreen(){},getPackagesInfo:()=>JSON.stringify([{packageName:'app.test',label:"O'Brien"},{package:'com.android.camera',appLabel:'相机'}]),
      exec(cmd,_,callback){
        const m=cmd.match(/^sh \/data\/adb\/modules\/vivo-xfold-frame-interpolation\/bin\/vivo-memc\.sh (.*) 2>&1$/);assert(m,cmd);
        calls.push(m[1]); assert.equal(++active,1,'commands overlapped');const [op,pkg]=m[1].split(' ');
        let result;
        if (op in overrides) result=overrides[op];
        else if (op==='status') result=[0,Object.entries(s).map(([k,v])=>k+'='+v).join('\n')];
        else if (op==='games') result=[0,games];
        else if (op==='installed') result=[0,'app.test\ncom.android.camera\n;bad\n'];
        else if (op==='add'){games=`${pkg}\tTest\t60-120\tpower`;result=[0,s.profile!=='xfold2'?'frame_sync=verified count=1':'added'];}
        else if (op==='remove'||op==='remove-preset'){games='';result=[0,'removed'];}
        else if (op==='sync-frame') result=[0,'frame_sync=verified count=1'];
        else if (['prune','reset-gc','restart-gc','reapply-cap'].includes(op)) result=[0,'ok'];
        else result=[1,'unexpected: '+op];
        queueMicrotask(()=>{active--;ctx[callback](...result);});
      }}};
  ctx.window=ctx;
  vm.runInNewContext(js,ctx); await tick();
  return {n:nodes,calls,events,s,overrides,fire};
}
const game='app.test\tTest\t60-120\tpower';
(async()=>{
  for(const profile of ['xfold2','xfold3pro','xfold6']) {
    const fold2=profile==='xfold2';
    const {n,calls,events}=await start({profile,model:fold2?'X Fold2':'X Fold3 Pro'});
    assert.deepEqual(calls,['status','games']);assert.equal(n.syncArea.hidden,fold2);
    assert.equal(n.observerArea.hidden,false);assert.equal(n.stObserver.textContent,'未注册');
    await n.importCard.onclick();assert.equal(n.candidateList.children.length,1);
    n.showSystem.checked=true;n.showSystem.onchange();assert.equal(n.candidateList.children.length,2);
    n.search.value='相机';n.search.oninput();assert.equal(n.candidateList.children.length,1);
    n.search.value='app.test';n.search.oninput();await n.candidateList.children[0].children[1].onclick();
    assert(calls.includes("add app.test 'O'\\''Brien'"));assert.equal(n.gameCount.textContent,'1');assert.match(n.toast.textContent,/已导入/);
    events.popstate();assert.equal(n.importSheet.hidden,true);
    const remove=n.gameList.children[0].children[1].onclick(); n.dlgOk.onclick();await remove;assert.equal(n.gameCount.textContent,'0');
     if (fold2) assert(!calls.some(op=>/^(gw-|sync-frame)/.test(op)));
  }
  const pre=await start({},game+' preset');
  const card=pre.n.gameList.children[0];
  assert.equal(card.children.length,2);assert.equal(card.children[1].textContent,'移除');
  assert.deepEqual(card.children[0].children.map(c=>c.textContent),['Test','app.test']);
  const del=pre.n.gameList.children[0].children[1];
  let request=del.onclick();pre.n.dlgOk.onclick();assert.match(pre.n.dlgBody.textContent,/厂商预置/);pre.n.dlgCancel.onclick();await request;assert.deepEqual(pre.calls,['status','games']);
  request=del.onclick();pre.n.dlgOk.onclick();pre.n.dlgOk.onclick();await request;assert(pre.calls.includes('remove-preset app.test'));assert(!pre.calls.includes('remove app.test'));
  for(const [button,op] of [['btnResetGc','reset-gc --confirmed'],['btnPrune','prune --confirmed']]) {
    const {n,calls,events}=await start();
    let pending=n[button].onclick();n.dlgCancel.onclick();await pending;assert(!calls.includes(op));
    pending=n[button].onclick();n.dlgOk.onclick();assert.match(n.dlgTitle.textContent,/2\/2/);assert(!calls.includes(op));
    events.popstate();await pending;assert(!calls.includes(op));
    pending=n[button].onclick();n.dlgOk.onclick();n.dlgOk.onclick();await tick();assert.equal(calls.filter(x=>x===op).length,1);n.dlgOk.onclick();await pending;
  }
  const gw=await start({},game);await gw.n.btnSync.onclick();assert(gw.calls.includes('sync-frame'));
  const restart=gw.n.btnRestartGc.onclick();assert.equal(gw.n.mask.hidden,false);
  assert.equal(gw.n.dlgTitle.textContent,'重启游戏助手');gw.n.dlgOk.onclick();await restart;
  assert.deepEqual(gw.calls.slice(-2),['restart-gc','status']);assert.match(gw.n.toast.textContent,/自动拉起/);
  assert(gw.n.toast.classList.contains('show'));assert.equal(gw.fire(4200),1);assert(gw.n.toast.classList.contains('out'));
  await gw.n.btnRefresh.onclick();assert.equal(gw.fire(260),0);assert.equal(gw.n.toast.hidden,false);
  assert.equal(gw.fire(4200),1);assert.equal(gw.fire(260),1);assert.equal(gw.n.toast.hidden,true);
  for(const ini of ['1','unknown']) {
    const ready=await start({ini},game);assert(ready.n.btnReapply.disabled);
    await ready.n.btnReapply.onclick();
    assert(!ready.calls.includes('reapply-cap'));
  }
  const absent=await start({ini:'0'},game,{ 'reapply-cap':[0,'已声明插帧能力，无需软重启'] });
  assert(!absent.n.btnReapply.disabled);
  const reapply=absent.n.btnReapply.onclick();absent.n.dlgOk.onclick();await reapply;
  assert(absent.calls.includes('reapply-cap'));assert.match(absent.n.toast.textContent,/无需软重启/);
  assert(html.includes('class="bar"') && html.includes('class="card status-card"') && html.includes('class="card import-card"'));
  const css = fs.readFileSync(path.join(web,'style.css'),'utf8');
  const classic = Buffer.from(css.replace(/\r\n/g,'\n'),'utf8').subarray(0,9880);
  assert.equal(require('node:crypto').createHash('sha256').update(classic).digest('hex'),
    'ca88c4ebd12668c7d7c61acdff847bedbe22968170b359eeed3b43db70ceade5');
  assert(css.includes('classic-dim') && css.includes('classic-float') && css.includes('classic-toast-in') && css.includes('classic-toast-out'));
  assert.match(css,/#gameList\.list \{[^}]*repeat\(2,/);
  assert(css.includes('[hidden] { display: none !important; }'));
  assert.match(js,/游戏助手已停止/);assert.match(html,/重启游戏助手/);
  assert(!/gwArea|gwAuto|gwOn|gwOff|stGw|delayRange|stDelay|activation_pending|set-delay|可选省电|五秒|5 秒/.test(html+js));
  const db=await start({frame_count:'pending'});assert(db.n.importCard.disabled);assert.deepEqual(db.calls,['status']);
  for(const [result,reason] of [[[1,'','busy '+ 'x'.repeat(500)+'END'],/END/],[[0,'added\nframe_sync_warn=bad'],/frame_sync_warn/],[[0,'Runtime error: NOT NULL'],/NOT NULL/],[[0,'added'],/双库/]]) {
    const {n}=await start({},'',{add:result});await n.importCard.onclick();const done=n.candidateList.children[0].children[1].onclick();await tick();assert.match(n.dlgBody.textContent,reason);assert.equal(n.gameCount.textContent,'0');n.dlgOk.onclick();await done;
  }
  const failed=await start({profile:'xfold2'},'',{add:[0,'added']});await failed.n.importCard.onclick();const run=failed.n.candidateList.children[0].children[1].onclick();await tick();assert.match(failed.n.dlgBody.textContent,/重新读取/);failed.n.dlgOk.onclick();await run;
  const mismatch=await start({},game,{status:[1,'ERROR: 组件版本不匹配']});assert.equal(mismatch.n.importCard.disabled,true);assert.match(mismatch.n.dlgBody.textContent,/不匹配/);mismatch.n.dlgOk.onclick();
  console.log('WebUI PASS: profiles, compact cards, modal history, confirmations, toast transitions, automatic GW, sync and errors');
})().catch(e=>{console.error(e);process.exitCode=1;});
