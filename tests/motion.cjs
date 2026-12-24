// Deterministic completion/cancellation order tests; browser rendering is checked separately.
'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const src = fs.readFileSync(path.join(__dirname,'../module/webroot/motion.js'),'utf8');

function fixture() {
  const events={}, nodes={}, timers=new Map(), media={matches:false}, classes=new Set();
  let backs=0, pushes=0, t=0;
  const history={ state:null, states:[null], pushState(s){ pushes++;this.states.push(s);this.state=s; }, back(){ backs++; } };
  const doc={hidden:false,getElementById:id=>nodes[id],body:{classList:{add:k=>classes.add(k),remove:k=>classes.delete(k)}}};
  for (const id of ['home','mask','panel','dlgTitle','dlgBody','dlgCancel','dlgOk','sheet','close','source','toast','card']) {
    nodes[id]={id,style:{},hidden:true,isConnected:true,querySelector(){return nodes.panel;},
      focus(){doc.activeElement=this;}, remove(){this.isConnected=false;},
      animate(frames,opts){
        this.count=(this.count||0)+1;
        this.anim={frames,opts,cancelled:false,cancel(){this.cancelled=true;},finish(){this.onfinish?.();}};
        return this.anim;
      }};
  }
  nodes.source.focus();
  const ctx={document:doc,history,matchMedia:()=>media,addEventListener:(k,cb)=>events[k]=cb,
    getComputedStyle:()=>({opacity:'0.37',transform:'matrix(1,0,0,1,0,11)'}),
    setTimeout(cb,ms){timers.set(++t,{cb,ms});return t;},clearTimeout(id){timers.delete(id);}};
  ctx.window=ctx;
  vm.runInNewContext(src,ctx);
  return {ui:ctx.XFoldUI,n:nodes,media,doc,history,classes,timers,
    backCount:()=>backs,pushCount:()=>pushes,
    pop(){history.states.pop();history.state=history.states.at(-1);events.popstate({state:history.state});},
    esc(){events.keydown({key:'Escape'});},
    tick(ms){for (const [id,job] of [...timers]) if(job.ms<=ms && timers.delete(id)) job.cb();}};
}

(async()=>{
  {
    const f=fixture(), {n,ui}=f;let closed=0;
    const layer=ui.page(n.sheet,n.close,()=>closed++);
    assert.equal(layer.open(),true);assert.equal(n.home.inert,true);assert.equal(layer.open(),false);
    const stale=n.sheet.anim.onfinish;
    const complete=layer.close();n.close.onclick();f.esc();
    assert.equal(f.backCount(),1);assert.equal(n.sheet.anim.frames[0].opacity,'0.37');
    assert.equal(n.sheet.anim.frames.at(-1).opacity,0);assert.equal(n.sheet.hidden,false);
    assert.equal(n.sheet.inert,true);assert(f.classes.has('locked'));
    stale();n.sheet.anim.finish();assert.equal(n.sheet.hidden,false);assert.equal(n.sheet.anim.cancelled,false);
    f.pop();await complete;assert.equal(closed,1);assert.equal(n.sheet.hidden,true);assert.equal(n.sheet.anim.cancelled,true);
    assert.equal(f.doc.activeElement,n.source);assert.equal(n.home.inert,false);assert(!f.classes.has('locked'));
    assert(layer.open());stale();assert.equal(n.sheet.hidden,false);assert.equal(n.sheet.anim.cancelled,false);
    f.pop();n.sheet.anim.finish();assert.equal(closed,2);assert.equal(f.backCount(),1);assert.equal(f.timers.size,0);
  }
  {
    const f=fixture(),{n,ui}=f;
    ui.page(n.sheet,n.close).open();n.sheet.anim.finish();
    const choice=ui.ask('确认范围','第一步','撤销','仅本次新增');
    assert.equal(n.sheet.inert,true);assert.equal(f.doc.activeElement,n.dlgCancel);
    n.dlgOk.onclick();assert.match(n.dlgTitle.textContent,/2\/2/);assert.equal(f.pushCount(),2);
    f.esc();n.dlgOk.onclick();assert.equal(f.backCount(),1);f.pop();
    n.mask.anim.finish();assert.equal(n.mask.hidden,false);assert.equal(n.sheet.inert,true);
    n.panel.anim.finish();assert.equal(await choice,false);assert.equal(n.mask.hidden,true);
    assert.equal(n.sheet.inert,false);assert.equal(n.sheet.hidden,false);assert.equal(f.doc.activeElement,n.close);
    f.pop();n.sheet.anim.finish();assert.equal(n.home.inert,false);assert.equal(f.timers.size,0);
  }
  {
    const f=fixture(),{n,ui}=f;
    const choice=ui.ask('X','Y','确定');n.dlgOk.onclick();n.dlgCancel.onclick();f.pop();
    f.tick(249);assert(!n.mask.hidden);f.tick(250);assert.equal(await choice,true);assert(n.mask.hidden);
    assert.equal(f.timers.size,0);assert.equal(f.backCount(),1);
  }
  {
    const f=fixture(),{n,ui}=f;
    const layer=ui.page(n.sheet,n.close);layer.open();layer.close();
    const error=ui.ask('读取失败','请稍后重试');assert(n.mask.hidden);
    n.sheet.anim.finish();f.pop();await Promise.resolve();assert(!n.mask.hidden);
    assert.equal(n.dlgTitle.textContent,'读取失败');f.pop();f.tick(500);assert.equal(await error,false);
    assert.equal(f.timers.size,0);
  }
  {
    const f=fixture(),{n,ui}=f;
    ui.toast('A');f.tick(4200);const old=n.toast.anim.onfinish;
    ui.toast('B');old();assert.equal(n.toast.hidden,false);assert.equal(n.toast.textContent,'B');
    f.tick(4200);n.toast.anim.finish();assert(n.toast.hidden);
    ui.card.enter(n.card);const p=ui.card.leave(n.card);assert.equal(p,ui.card.leave(n.card));
    assert(n.card.inert&&n.card.isConnected);n.card.anim.finish();await p;assert(!n.card.isConnected);
    assert.equal(f.timers.size,0);
  }
  {
    const f=fixture(),{n,ui}=f;f.media.matches=true;
    const layer=ui.page(n.sheet,n.close);assert(layer.open());assert(!n.sheet.anim);f.pop();assert(n.sheet.hidden);
    f.history.pushState=()=>{throw new Error('unsupported');};
    const answer=ui.ask('message','text');n.dlgOk.onclick();assert.equal(await answer,true);
    assert.equal(f.backCount(),0);assert(!n.mask.anim);assert.equal(f.timers.size,0);
  }
  console.log('Motion PASS: reversal, held exit, duplicate dismissal, focus/scroll, nested back, delayed errors, orphan timers, toast and card cancellation, reduced motion.');
})().catch(e=>{console.error(e);process.exitCode=1;});
