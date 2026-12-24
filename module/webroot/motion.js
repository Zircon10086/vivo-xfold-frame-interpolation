/* Classic WebUI primitives. No KSU access: all data and decisions belong to the caller. */
(function () {
  'use strict';
  const $ = id => document.getElementById(id);
  const reduce = window.matchMedia?.('(prefers-reduced-motion: reduce)');
  const active = new WeakMap();
  const stack = [];
  const top = () => stack[stack.length - 1];
  let serial = 0, navigating = null, toastTimer;

  // [in ms, out ms, hidden transform, resting transform]. Only composite opacity/transform.
  const presets = {
    mask:   [180, 160],
    dialog: [210, 160, 'translateY(10px) scale(.965)', 'none'],
    page:   [230, 190, 'translateY(100%)', 'none'],
    card:   [190, 140, 'translateY(7px) scale(.99)', 'none'],
    toast:  [200, 180, 'translate(-50%, 14px)', 'translate(-50%, 0)']
  };

  function play(el, kind, entering, done) {
    const old = active.get(el);
    const [a,b,from,to] = presets[kind];
    const hidden = from ? {opacity:0,transform:from} : {opacity:0};
    const visible = to ? {opacity:1,transform:to} : {opacity:1};
    let start = entering ? hidden : visible;
    if (old) {
      // Reverse mid-entrance without jumping to the fully open position.
      const css = window.getComputedStyle?.(el);
      if (css) start = from ? {opacity:css.opacity,transform:css.transform} : {opacity:css.opacity};
      old.cancel();
    }
    if (!el.animate || reduce?.matches || document.hidden) { done?.(); return; }
    const duration = entering ? a : b;
    let animation, timer;
    const end = (notify = true) => {
      if (active.get(el) !== handle) return;
      active.delete(el);
      clearTimeout(timer);
      animation.onfinish = animation.oncancel = null;
      // Keep the last exit frame until BOTH the parent and child are done.
      // A deferred history.back() must not expose a full-opacity flash.
      if (notify && !entering && done) done(() => animation.cancel());
      else animation.cancel();
    };
    const handle = {cancel: () => end(false)};
    try {
      animation = el.animate([start, entering ? visible : hidden], {
        duration, easing:entering ? 'cubic-bezier(.2,.76,.24,1)' : 'cubic-bezier(.42,0,.86,.5)', fill:'both'
      });
    } catch (_) { done?.(); return; }
    active.set(el,handle);
    animation.onfinish = animation.oncancel = () => end();
    // Backgrounded or older WebViews sometimes drop completion events.
    timer = setTimeout(() => end(), duration + 90);
  }

  function sync() {
    const layer = top();
    $('home').inert = !!layer;
    for (const item of stack) item.el.inert = item !== layer || item.closing;
    if (layer) document.body.classList.add('locked');
    else document.body.classList.remove('locked');
  }

  // A modal may cover a page. Only the top layer can be dismissed. Each owns
  // one history entry, including a destructive prompt with two confirmation steps.
  function open(el, kind, onClose, focus) {
    if (stack.some(l => l.el === el) || top()?.closing || (kind==='page' && top())) return false;
    const item = {el,kind,onClose,focus:document.activeElement,closing:false,token:++serial};
    item.closed=new Promise(resolve=>{item.resolve=resolve;});
    try { history.pushState({vivo:el.id,xfLayer:item.token},''); item.pushed=true; } catch (_) {}
    stack.push(item);
    el.hidden=false;
    sync();
    play(el,kind==='page'?'page':'mask',true);
    if (kind==='dialog') play(el.querySelector('.dialog'),'dialog',true);
    focus?.focus({preventScroll:true});
    return true;
  }

  function dismiss(el, result=false, back=false) {
    const item=top();
    if (!item || item.el!==el || item.closing) return;
    item.closing=true;
    sync();
    const hasHistory = !back && item.pushed && (!('state' in history) || history.state?.xfLayer===item.token);
    let remaining=(item.kind==='dialog'?2:1)+(hasHistory?1:0);
    const release=[];
    function finish(cleanup) {
      if (cleanup) release.push(cleanup);
      if (--remaining) return;
      el.hidden=true; el.inert=false;
      for (const cancel of release) cancel();
      stack.pop(); sync();
      if (item.focus?.isConnected!==false) item.focus?.focus({preventScroll:true});
      item.onClose?.(result);
      if (item.moreBack && top()) dismiss(top().el,false,true);
      item.resolve();
    }
    if (hasHistory) {
      const acknowledge = () => {
        if (navigating!==acknowledge) return;
        navigating=null;clearTimeout(timer);finish();
      };
      navigating=acknowledge;
      const timer=setTimeout(acknowledge,300);
      try { history.back(); } catch (_) { acknowledge(); }
    }
    if (item.kind==='dialog') play(el.querySelector('.dialog'),'dialog',false,finish);
    play(el,item.kind==='page'?'page':'mask',false,finish);
  }

  window.addEventListener('popstate', event => {
    if (navigating) { navigating(); return; }
    const item=top();
    if (!item || event?.state?.xfLayer===item.token) return;
    if (item.closing) { item.moreBack=true; return; }
    dismiss(item.el,false,true);
  });
  window.addEventListener('keydown', event => {
    if (event.key!=='Escape' || !top() || event.repeat) return;
    event.preventDefault?.();
    dismiss(top().el);
  });

  function ask(title, body, action, second) {
    const mask=$('mask'), ok=$('dlgOk'), cancel=$('dlgCancel');
    // A failed request can finish just as the user dismisses a sheet. Never
    // swallow the error, but don't queue a second destructive confirmation.
    if (!action && top()?.closing) return top().closed.then(()=>ask(title,body));
    if (top()?.closing || stack.some(l=>l.el===mask)) return Promise.resolve(false);
    return new Promise(resolve => {
      let final=false;
      function render() {
        $('dlgTitle').textContent=second ? (final?'最后确认 · 2/2':'确认范围 · 1/2') : title;
        $('dlgBody').textContent=second ? title+'\n\n'+(final?second:body) : body;
        $('dlgBody').scrollTop=0;
        ok.textContent=second&&!final?'继续确认':action||'知道了';
        ok.style.order=final?'-1':'0';
        ok.className=final?'btn btn-danger':'btn';
        cancel.hidden=!action;
      }
      render();
      if (!open(mask,'dialog',value=>{
        ok.onclick=cancel.onclick=null;
        resolve(value);
      },action?cancel:ok)) { resolve(false); return; }
      cancel.onclick=()=>dismiss(mask);
      ok.onclick=()=>{
        if (top()?.closing) return;
        if (second&&!final) { final=true;render();cancel.focus();return; }
        dismiss(mask,true);
      };
    });
  }

  function page(el, button, onClose) {
    const close=()=>{
      const item=top();
      if (item?.el!==el) return;
      dismiss(el);
      return item.closed;
    };
    button.onclick=close;
    return {open:()=>open(el,'page',onClose,button),close};
  }
  function toast(msg) {
    const box=$('toast');
    clearTimeout(toastTimer);
    if (!msg) { active.get(box)?.cancel(); box.hidden=true; return; }
    box.textContent=msg;box.hidden=false;
    play(box,'toast',true);
    toastTimer=setTimeout(()=>play(box,'toast',false,cancel=>{box.hidden=true;cancel?.();}),4200);
  }
  const card = {
    enter(el) { play(el,'card',true); },
    leave(el) {
      if (active.get(el)?.leaving) return active.get(el).leaving;
      el.inert=true;
      const leaving=new Promise(resolve=>play(el,'card',false,cancel=>{el.remove();cancel?.();resolve();}));
      const handle=active.get(el);
      if (handle) handle.leaving=leaving;
      return leaving;
    }
  };
  window.XFoldUI=Object.freeze({ask,page,card,toast});
})();
