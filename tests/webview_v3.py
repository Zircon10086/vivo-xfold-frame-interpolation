#!/usr/bin/env python3
"""Real WebView2 layout check for the v3 WebUI.

Loads the actual module/webroot/index.html, style.css and app.js inside a hidden
pywebview (Edge WebView2) window, in a fixed-width iframe, with a stateful ksu
mock following tests/webui.cjs. Checks 320/360/393/679/680/720/884 px widths in
light and dark themes for overflow, touch targets, summary grids, configuration
readbacks, factory prepare/restore, INI confirmation and import. No ADB, network,
Git or user windows are touched. A watchdog exits the process if WebView2 hangs.
"""
import json
import os
import sys
import threading
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
WEBROOT = ROOT / "module" / "webroot"
WIDTHS = [320, 360, 393, 679, 680, 720, 884]
WATCHDOG_SECONDS = 240

def _hard_exit(code, message=None):
    if message:
        print(message, flush=True)
    os._exit(code)


MOCK_JS = r"""
(function () {
  'use strict';
  var calls = [];
  window.__mockCalls = calls;
  var firstBoot = parent.__mockScenario === 'first-boot';
  var factoryToken = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
  var iniToken = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
  var status = {
    model: 'X Fold3 Pro', profile: 'xfold3pro', ic: 'NT72327_IC3.0_V3.5', compat: 'matched',
    gw_version: '250008', ini: '1', memc: '1', req: '1:9:12270:60:120', eff: '120',
    gc_pid: '5451', gc_version: '1500702', gw_observer: 'no',
    frame_count: '2', gw_state: 'mounted', gw_mode: 'auto', nova_supported: '1',
    delay: 4, v3: '1', sr_path: 'dimension', nova_memc: '1', nova_sr: '0',
    ini_mount: 'own', ini_token: iniToken, ini_bytes: '2048',
    ini_sha: 'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc',
    declaration: 'ready', activation: 'ready', activation_reason: 'verified', main_user: '1', can_write: '1',
    factory_state: 'active', factory_token: factoryToken,
    factory_rows: '6', factory_revoke_rows: '0', factory_backup: '/data/adb/vivo-xfold-fi-pd2337/backups/factory-test'
  };
  var longLabel = '超长应用名称测试-用于检查横向溢出与截断行为';
  var games = [
    ['co.impactstd.K4', 'polytone', '60-120', 'managed', '60-120', 'on', 'custom', '50', '45', 'owned', 'existing', 'ok', 'unknown', 'on'],
    ['com.example.verylongpackagename.application', longLabel, '30-60', firstBoot ? 'preset' : 'managed', '30-60', 'off', 'relaxed', '-', '-', firstBoot ? 'vendor' : 'off', 'existing', 'ok', 'unknown', firstBoot ? 'unknown' : 'on']
  ];
  if (firstBoot) {
    status.ini = '1'; status.ini_mount = 'foreign'; status.declaration = 'ready';
    status.activation = 'unknown'; status.activation_reason = 'external';
    status.factory_state = 'needs-confirm'; status.factory_backup = '';
  }
  var originalFactoryPreset = firstBoot ? games[1].slice() : null;
  window.__mockStatus = status;
  window.__mockIniWrites = 0;
  function fields(keys) { return keys.map(function (k) { return k + '=' + status[k]; }).join('\n'); }
  function addOverlapModule() {
    if (!originalFactoryPreset || games.some(function (r) { return r[0] === originalFactoryPreset[0]; })) return;
    var row = originalFactoryPreset.slice();
    row[3] = 'managed'; row[9] = 'owned'; row[11] = 'ok'; row[13] = 'on';
    games.push(row);
  }
  window.__seedOverlapModule = addOverlapModule;
  window.__setMockIni = function (values) { Object.assign(status, values); };
  var packagesInfo = [
    { packageName: 'app.test', label: "O'Brien" },
    { package: 'com.android.camera', appLabel: '相机' },
    { packageName: 'com.example.verylongpackagename.application', label: longLabel },
    { packageName: 'com.example.other', label: '另一个应用' }
  ];
  window.ksu = {
    fullScreen: function () {},
    getPackagesInfo: function () { return JSON.stringify(packagesInfo); },
    exec: function (cmd, opts, cb) {
      var m = String(cmd).match(/^sh \/data\/adb\/modules\/vivo-xfold-frame-interpolation\/bin\/vivo-memc\.sh (.*) 2>&1$/);
      var out = '', err = 1;
      if (m) {
        var args = m[1];
        calls.push(args);
        var words = args.split(' '), op = words[0];
        var row = games.find(function (r) { return r[0] === words[1]; });
        if (args === 'entry-status' || args === 'status') {
          out = (args === 'entry-status' ? 'entry_stop=stopped\n' : '') +
            Object.keys(status).map(function (k) { return k + '=' + status[k]; }).join('\n');
          err = 0;
        } else if (args === 'factory-status') {
          if (status.factory_state === 'active' && originalFactoryPreset) {
            status.factory_revoke_rows = String(games.filter(function (r) {
              return r[0] === originalFactoryPreset[0] && r[3].split(/\s+/).includes('managed');
            }).length);
          }
          out = fields(['factory_state','factory_token','factory_rows','factory_revoke_rows','factory_backup']); err = 0;
        } else if (args === 'ini-status') {
          out = fields(['ini_mount','ini_token','ini_bytes','ini_sha','declaration','ini','activation','activation_reason']); err = 0;
        } else if (op === 'games') {
          out = games.map(function (r) { return r.join('\t'); }).join('\n');
          err = 0;
        } else if (op === 'installed') {
          out = ['app.test', 'com.android.camera', 'com.example.verylongpackagename.application', 'com.example.other'].join('\n');
          err = 0;
        } else if (op === 'configure' && row && row[3] === 'managed' && words.length === 8 && /^(on|off)$/.test(words[7])) {
          row.splice(4, 5, ...words.slice(2, 7));
          row[13] = words[7];
          err = 0; out = 'frame_sync=verified count=1';
        } else if (op === 'sr' && row && row[9] !== 'vendor' && words.length === 3 && /^(on|off)$/.test(words[2])) {
          row[9] = words[2] === 'on' ? 'owned' : 'off';
          err = 0; out = row[9] === 'owned' ? '已登记普通超分资格' : '已撤回普通超分资格';
        } else if (op === 'factory-prepare' && words.length === 3 && words[1] === factoryToken && words[2] === '--confirmed' && ['needs-confirm','restored'].includes(status.factory_state)) {
          games = games.filter(function (r) { return !r[3].split(/\s+/).includes('preset'); });
          status.factory_state = 'active'; status.factory_rows = String(originalFactoryPreset ? 1 : 0); status.factory_revoke_rows='0';
          status.factory_backup = '/data/adb/vivo-xfold-fi-pd2337/backups/factory-test';
          err = 0; out = 'factory=verified\naction=prepare\nbackup=' + status.factory_backup;
        } else if (op === 'factory-restore' && words.length === 3 && words[1] === factoryToken && words[2] === '--confirmed' && status.factory_state === 'active' && originalFactoryPreset) {
          games = games.filter(function (r) { return !(r[0] === originalFactoryPreset[0] && r[3].split(/\s+/).includes('managed')); });
          games.push(originalFactoryPreset.slice());
          status.factory_state = 'restored'; status.factory_rows='1'; status.factory_revoke_rows='1';
          err = 0; out = 'factory=verified\naction=restore\nbackup=' + status.factory_backup;
        } else if (op === 'reapply-cap' && words.length === 2 && words[1] === iniToken && status.ini_mount === 'foreign' && status.declaration === 'missing') {
          status.ini = '1'; status.ini_mount='own'; status.declaration = 'ready'; status.activation='ready'; status.activation_reason='verified'; window.__mockIniWrites++;
          err = 0; out = 'capability=verified\ndeclaration=ready';
        } else if (op === 'reapply-cap' && words.length === 2 && words[1] === iniToken && status.ini_mount === 'foreign' && status.ini === '1' && status.declaration === 'ready') {
          err = 0; out = 'capability=verified\ndeclaration=ready\nwrite=none';
        }
        if (!err && (op === 'configure' || op === 'sr') && window.__inlineAck) out += '\nsaved_row=' + row.join('\t');
      }
      queueMicrotask(function () { if (typeof window[cb] === 'function') window[cb](String(err), out, ''); });
    }
  };
})();
"""

HOST_JS = r"""
(function () {
  'use strict';
  var frame = document.getElementById('frame');
  // Hidden WebView2 can round every polling timeout up to one second. Let the
  // existing Python control loop wake test waits; leave the app's timers alone.
  var wakeAt=0, wake=null;
  function sleep(ms) {
    if (window.__sampleMotion) return new Promise(resolve=>setTimeout(resolve,ms));
    return new Promise(resolve=>{ wakeAt=performance.now()+ms; wake=resolve; });
  }
  window.testDone = function () {
    if (wake && performance.now()>=wakeAt) {
      var done=wake; wake=null; done();
    }
    return window.__done === true;
  };

  function round(n) { return Math.round(n * 10) / 10; }

  function overflow(doc, win, scope) {
    var de = doc.documentElement;
    var cw = win.innerWidth;
    var offenders = [];
    var all = (scope || doc).querySelectorAll('*');
    for (var i = 0; i < all.length; i++) {
      var el = all[i];
      if (!(el instanceof win.HTMLElement)) continue;
      if (el.closest('[hidden]')) continue;
      var cs = win.getComputedStyle(el);
      if (cs.display === 'none' || cs.visibility === 'hidden') continue;
      var r = el.getBoundingClientRect();
      if (r.width <= 0 || r.height <= 0) continue;
      if (r.right > cw + 0.5 || r.left < -0.5) {
        offenders.push({
          tag: el.tagName.toLowerCase(), id: el.id || '',
          cls: String(el.className || '').slice(0, 80),
          left: round(r.left), right: round(r.right), width: round(r.width)
        });
      }
    }
    return {
      clientWidth: cw, docScrollWidth: de.scrollWidth, docClientWidth: de.clientWidth,
      bodyScrollWidth: doc.body.scrollWidth, overflowX: de.scrollWidth > de.clientWidth + 0.5,
      offenderCount: offenders.length, offenders: offenders.slice(0, 8)
    };
  }

  function control(doc, win, id) {
    var el = doc.getElementById(id);
    if (!el) return { id: id, found: false };
    var r = el.getBoundingClientRect();
    var cs = win.getComputedStyle(el);
    return {
      id: id, found: true, hidden: !!el.hidden, disabled: !!el.disabled,
      display: cs.display, visibility: cs.visibility,
      w: round(r.width), h: round(r.height), left: round(r.left), right: round(r.right),
      top: round(r.top), bottom: round(r.bottom),
      hasBox: r.width > 0 && r.height > 0 && cs.display !== 'none' && cs.visibility !== 'hidden',
      inViewportX: r.left >= -0.5 && r.right <= win.innerWidth + 0.5
    };
  }

  function onScreen(doc, win, id) {
    var el = doc.getElementById(id);
    if (!el) return { id: id, found: false, visible: false };
    el.scrollIntoView({ block: 'center', inline: 'nearest' });
    var r = el.getBoundingClientRect();
    var cs = win.getComputedStyle(el);
    var box = r.width > 0 && r.height > 0 && cs.display !== 'none' && cs.visibility !== 'hidden';
    var inside = r.left >= -0.5 && r.right <= win.innerWidth + 0.5 &&
                 r.top >= -0.5 && r.bottom <= win.innerHeight + 0.5;
    var cx = Math.min(win.innerWidth - 1, Math.max(0, r.left + r.width / 2));
    var cy = Math.min(win.innerHeight - 1, Math.max(0, r.top + r.height / 2));
    var hit = doc.elementFromPoint(cx, cy);
    var hitOk = !!(hit && box && (hit === el || el.contains(hit) || hit.contains(el)));
    return {
      id: id, found: true, visible: box && inside && hitOk, box: box, inside: inside,
      hitOk: hitOk, w: round(r.width), h: round(r.height),
      left: round(r.left), right: round(r.right), top: round(r.top), bottom: round(r.bottom),
      scrollY: round(win.scrollY), innerHeight: round(win.innerHeight)
    };
  }

  async function waitFor(fn, ms, label) {
    window.__phase=label;
    var start = Date.now();
    while (Date.now() - start < ms) {
      try { if (fn()) return true; } catch (e) {}
      await sleep(30);
    }
    throw new Error('timeout waiting for ' + label);
  }

  // Compare actual rendered foreground/background pairs, not theme token names.
  function contrast(win, el) {
    function components(css) { return css.match(/[\d.]+/g).map(Number); }
    function luminance(rgb) {
      var c = rgb.slice(0,3).map(function (x) {
        x /= 255;
        return x <= 0.04045 ? x / 12.92 : Math.pow((x + 0.055) / 1.055, 2.4);
      });
      return 0.2126*c[0] + 0.7152*c[1] + 0.0722*c[2];
    }
    var fg = components(win.getComputedStyle(el).color), bg;
    for (var node = el; node; node = node.parentElement) {
      bg = components(win.getComputedStyle(node).backgroundColor);
      if (bg.length === 3 || bg[3] === 1) break;
    }
    var a = luminance(fg), b = luminance(bg);
    return (Math.max(a,b)+.05)/(Math.min(a,b)+.05);
  }

  async function runTest(width, theme) {
    var fail = [];
    function need(cond, msg) { if (!cond) fail.push(msg); }
    window.__mockScenario = !window.__sampleMotion && width === 320 && theme === 'light' ? 'first-boot' : '';

    frame.style.width = width + 'px';
    document.documentElement.style.colorScheme = frame.style.colorScheme = theme;
    frame.setAttribute('width', String(width));
    frame.removeAttribute('srcdoc');
    await sleep(10);
    var loaded = new Promise(function (resolve) { frame.onload = resolve; });
    frame.srcdoc = window.__DOC;
    await loaded;
    var win = frame.contentWindow;
    var doc = frame.contentDocument;
    if (!window.__sampleMotion) {
      var noAnim = frame.contentDocument.createElement('style');
      noAnim.textContent = '*,*::before,*::after{animation:none!important;transition:none!important}';
      frame.contentDocument.head.appendChild(noAnim);
    }
    await waitFor(function () {
      var w = frame.contentWindow;
      var d = frame.contentDocument;
      return w && d && w.__mockCalls && w.__mockCalls.indexOf('games') >= 0 &&
        d.querySelectorAll('#gameList > .game').length === 2 &&
        d.getElementById('gameCount') && d.getElementById('gameCount').textContent === '2' &&
        (parent.__mockScenario === 'first-boot' || !d.getElementById('importCard').disabled);
    }, 8000, 'app ready');
    if (parent.__mockScenario === 'first-boot') {
      await waitFor(()=>!byId('mask').hidden && byId('dlgBody').textContent.includes('当前文件已有完整声明'),3000,'foreign ready INI startup confirmation');
      need(byId('dlgBody').textContent.includes('不改写配置、不重启框架') && byId('dlgBody').textContent.includes('GameWatch 和游戏名单') && byId('dlgBody').textContent.includes('2048 字节'), 'foreign ready prompt should explain no-op and preserve file details');
      byId('dlgOk').click();
      await waitFor(()=>!byId('mask').hidden && /2\/2/.test(byId('dlgTitle').textContent),3000,'foreign ready INI second confirmation');
      byId('dlgOk').click();
      await waitFor(()=>!byId('mask').hidden && byId('dlgBody').textContent.includes('全部原厂插帧、节能和超分规则'),3000,'factory startup confirmation');
      need(win.__mockCalls.filter(c=>c.startsWith('reapply-cap ')).length===1 && win.__mockIniWrites===0 && win.__mockStatus.ini==='1' && win.__mockStatus.declaration==='ready', 'confirmed foreign ready INI should call reapply-cap without writing');
      byId('dlgCancel').click();
      await waitFor(()=>byId('mask').hidden && !byId('importCard').disabled,3000,'startup confirmations cancelled');
      need(!win.__mockCalls.some(c=>c.startsWith('factory-prepare ')), 'cancelled factory startup confirmation performed a write');
    }
    await sleep(450);

    var cw = win.innerWidth;
    var result = { width: width, theme: theme, failures: fail };
    // Exercise both response formats at every width, without synthetic client-side state patches.
    win.__inlineAck = theme === 'dark';

    // A hidden WebView may throttle wall-clock animations. The separate --motion
    // mode seeks real Web Animations effects and reads the engine's computed styles.
    if (window.__sampleMotion) {
      const $=sel=>doc.querySelector(sel), samples={};
      const mask=$('#mask'), dialog=$('.dialog'), detail=$('#detailSheet'), sheet=$('#importSheet');
      function sample(el,tag) {
        const a=el.getAnimations()[0];
        if (!a || el.hidden) throw Error('no visible exit for '+tag);
        a.pause();const dur=a.effect.getTiming().duration;
        const points=[0,.5,.95].map(step=>{
          a.currentTime=dur*step;
          const cs=win.getComputedStyle(el);
          return [Number(cs.opacity),cs.transform];
        });
        need(points[0][0]>points[1][0] && points[1][0]>points[2][0] && points[2][0]<.25, tag+' missing fade');
        need(tag==='mask'||points[0][1]!==points[1][1], tag+' missing transform');
        samples[tag]={duration:dur,opacity:points.map(p=>p[0]),midpoint:points[1][1]};
        a.finish();
      }
      function finishEntry(el) { for(const a of el.getAnimations()) a.finish(); }
      async function settled(el) {
        await waitFor(()=>el.hidden,3800,'still visible '+el.id);
        need(!$('#home').inert && !doc.body.classList.contains('locked'),'still locked');
      }
      $('#btnRestartGc').click();finishEntry(mask);finishEntry(dialog);await sleep(60);
      $('#dlgCancel').click();sample(dialog,'dialog');sample(mask,'mask');await settled(mask);
      need(!win.__mockCalls.includes('restart-gc'),'cancel sent a command');
      $('#importCard').click();finishEntry(sheet);await sleep(85);$('#sheetClose').click();sample(sheet,'import');await settled(sheet);
      const conf=$('#gameList .game-actions button');conf.focus();conf.click();finishEntry(detail);await sleep(75);
      win.dispatchEvent(new win.KeyboardEvent('keydown',{key:'Escape'}));sample(detail,'detail');await settled(detail);
      need(doc.activeElement===conf,'focus not restored');
      const test=doc.createElement('div');doc.body.appendChild(test);win.XFoldUI.card.enter(test);finishEntry(test);await sleep(60);
      win.XFoldUI.card.leave(test);sample(test,'card');await waitFor(()=>!test.isConnected,3000,'card still connected');
      return {pass:!fail.length,width:width,failures:fail,curves:samples};
    }

    function byId(id) { return doc.getElementById(id); }
    function readable(scope) {
      var worst = Infinity;
      scope.querySelectorAll('*').forEach(function (el) {
        if (!el.offsetWidth || !el.offsetHeight || el.closest('[hidden]')) return;
        if (!Array.from(el.childNodes).some(n => n.nodeType === 3 && n.textContent.trim()) && !el.matches('input:not([type=checkbox])')) return;
        var ratio=contrast(win,el);
        need(ratio>=4.5, 'low contrast '+(el.id||el.className)+' '+ratio.toFixed(2));
        worst=Math.min(worst, ratio);
      });
      return round(worst);
    }
    function switchState(kind, on) {
      var button = byId(kind+'Btn'), options = byId(kind+'Options');
      return button.getAttribute('role') === 'switch' && button.getAttribute('aria-checked') === String(on) &&
        button.textContent.trim() === (on ? '已开启' : '已关闭') && options.hidden === !on && (!!options.offsetHeight === on);
    }
    function readback(calls, index) {
      return index>=0 && (win.__inlineAck || calls.indexOf('games', index+1)>index) && byId('job').hidden && byId('mask').hidden;
    }
    async function clickChange(id, op, changed) {
      var before = win.__mockCalls.length;
      var button=byId(id);
      await waitFor(()=>!button.disabled && byId('job').hidden, 3000, 'enabled '+id);
      button.click();
      await waitFor(()=>!byId('mask').hidden || win.__mockCalls.slice(before).some(c=>c.startsWith(op+' ')), 3200, 'write '+id);
      if (!byId('mask').hidden) throw new Error(id+' unexpected dialog: '+byId('dlgBody').textContent);
      await waitFor(()=>{
        var calls=win.__mockCalls.slice(before), index=calls.findIndex(c=>c.startsWith(op+' '));
        return readback(calls,index) && !button.disabled && changed();
      },4000,'successful readback for '+id);
      var writes=win.__mockCalls.slice(before).filter(c=>c.startsWith(op+' '));
      need(writes.length===1,'expected a single '+op+' write: '+JSON.stringify(writes));
      return writes[0];
    }
    need(win.__mockCalls[0]==='entry-status' && win.__mockCalls.filter(s=>s==='entry-status').length===1,'entry-status should only be called once');
    var refreshStart=win.__mockCalls.length;
    byId('btnRefresh').click();
    await waitFor(()=>win.__mockCalls.slice(refreshStart).includes('games') && !byId('btnRefresh').disabled, 4000, 'manual refresh');
    need(win.__mockCalls[refreshStart]==='status' && !win.__mockCalls.slice(refreshStart).includes('entry-status'), 'manual refresh should not stop the assistant');
    // Use WebView2's media queries, inherited by embedded documents via the iframe color scheme.
    need(win.matchMedia('(prefers-color-scheme: '+theme+')').matches, 'iframe media query did not select '+theme);
    var rootStyle=win.getComputedStyle(doc.documentElement);
    need(rootStyle.colorScheme.includes('light') && rootStyle.colorScheme.includes('dark'),'missing system color-scheme');
    var pageBg=win.getComputedStyle(doc.body).backgroundColor;
    need(pageBg===(theme==='light' ? 'rgb(243, 245, 248)' : 'rgb(13, 16, 20)'), 'unexpected '+theme+' background: '+pageBg);
    result.contrast={home:readable(byId('home'))};

    // ---------- Home: responsive application grid + compact 2x2 summary ----------
    var homeOverflow = overflow(doc, win);
    need(!homeOverflow.overflowX, 'home horizontal overflow: scrollWidth=' + homeOverflow.docScrollWidth + ' clientWidth=' + homeOverflow.docClientWidth);
    need(homeOverflow.offenderCount === 0, 'home overflow elements: ' + JSON.stringify(homeOverflow.offenders.slice(0, 3)));
    need(homeOverflow.clientWidth === width, 'iframe width mismatch: innerWidth=' + homeOverflow.clientWidth + ' expected=' + width);

    var cards = Array.prototype.slice.call(doc.querySelectorAll('#gameList > .game'));
    var cardInfo = cards.map(function (c) {
      var r = c.getBoundingClientRect();
      var sum = c.querySelector('.game-summary');
      var info = c.querySelector('.game-info');
      var actions = c.querySelector('.game-actions');
      var sr = sum ? sum.getBoundingClientRect() : null;
      var ir = info ? info.getBoundingClientRect() : null;
      var ar = actions ? actions.getBoundingClientRect() : null;
      var items = sum ? Array.prototype.slice.call(sum.querySelectorAll('.sum-item')) : [];
      var itemOverflow = items.some(function (it) {
        var r2 = it.getBoundingClientRect();
        return r2.left < r.left - 0.5 || r2.right > r.right + 0.5 || r2.left < -0.5 || r2.right > cw + 0.5;
      });
      return {
        left: round(r.left), right: round(r.right), width: round(r.width), top: round(r.top), bottom: round(r.bottom),
        summaryCount: items.length, summaryText: sum ? sum.textContent.replace(/\s+/g, ' ').trim() : '',
        summaryLabels: items.map(it=>it.querySelector('em')?.textContent).join('/'),
        summaryRows: new Set(items.map(it=>round(it.getBoundingClientRect().top))).size,
        summaryCols: new Set(items.map(it=>round(it.getBoundingClientRect().left))).size,
        summaryWidth: sr ? round(sr.width) : 0,
        stacked: !!(ir && sr && ar && sr.top >= ir.bottom - 1 && ar.top >= sr.bottom - 1),
        itemOverflow: itemOverflow,
        actions: actions ? Array.prototype.slice.call(actions.querySelectorAll('.btn')).map(function (b) { return b.textContent; }) : []
      };
    });
    need(cards.length === 2, 'expected 2 game cards, got ' + cards.length);
    cards.forEach(function (c, i) {
      var r = c.getBoundingClientRect();
      need(r.left >= -0.5 && r.right <= cw + 0.5, 'card ' + i + ' overflows: left=' + round(r.left) + ' right=' + round(r.right));
      need(cardInfo[i].stacked, 'card ' + i + ' is not vertically stacked info/summary/actions');
      need(cardInfo[i].summaryCount === 4 && cardInfo[i].summaryRows === 2 && cardInfo[i].summaryCols === 2,
        'card ' + i + ' requires exactly four items in a 2x2 grid: '+JSON.stringify(cardInfo[i]));
      need(cardInfo[i].summaryLabels==='提升/节能/超分/温控','unexpected summary labels: '+cardInfo[i].summaryLabels);
      need(!cardInfo[i].itemOverflow, 'card ' + i + ' summary item overflows card/viewport');
    });
    if (cards.length === 2) {
      const [a,b] = cardInfo;
      const twoUp = Math.abs(a.top-b.top)<1 && b.left>a.right && Math.abs(a.width-b.width)<1 && Math.abs(a.bottom-b.bottom)<1;
      const oneUp = Math.abs(a.left-b.left)<1 && b.top>a.bottom;
      need(width>=680 ? twoUp : oneUp, 'wrong application columns at '+width+'px: '+JSON.stringify(cardInfo));
    }
    need(/60→120/.test(cardInfo[0].summaryText) && /50\s*\/\s*45/.test(cardInfo[0].summaryText),
      'summary text missing expected values: ' + cardInfo[0].summaryText);
    result.home = {
      overflow: homeOverflow,
      gameCount: doc.getElementById('gameCount').textContent,
      cards: cardInfo,
      metrics: {
        innerWidth: win.innerWidth, innerHeight: win.innerHeight, scrollY: win.scrollY,
        bodyScrollHeight: doc.body.scrollHeight,
        sheetTop: round(doc.getElementById('detailSheet').getBoundingClientRect().top),
        frameRect: (function () { var r = frame.getBoundingClientRect(); return { top: round(r.top), height: round(r.height) }; })()
      },
      controls: ['importCard', 'btnRefresh', 'btnRestartGc', 'btnReapply', 'btnFactoryPrepare', 'btnFactoryRestore', 'btnPrune', 'btnResetGc'].map(function (id) { return control(doc, win, id); })
    };
    result.home.controls.forEach(function (c) {
      need(c.found && (c.hidden || c.hasBox && c.inViewportX), 'home control not visible/within width: ' + JSON.stringify(c));
    });
    need(byId('btnPrune').hidden, 'legacy prune button should be replaced on factory-capable v3');
    need(byId('btnFactoryRestore').hidden === (win.__mockStatus.factory_state !== 'active') && byId('btnFactoryRestore').disabled === (win.__mockStatus.factory_state !== 'active'), 'factory restore visibility/availability does not match state');
    need(byId('btnFactoryPrepare').hidden === !['needs-confirm','restored'].includes(win.__mockStatus.factory_state), 'factory prepare visibility does not match state');
    // First card action buttons should be real visible buttons in the viewport width.
    var firstActions = cards[0].querySelectorAll('.game-actions .btn');
    result.home.actions = Array.prototype.slice.call(firstActions).map(function (b) {
      var r = b.getBoundingClientRect();
      return { text: b.textContent, left: round(r.left), right: round(r.right), w: round(r.width), h: round(r.height) };
    });
    need(firstActions.length === 2 && /配置/.test(firstActions[0].textContent) && /移除/.test(firstActions[1].textContent),
      'first card action buttons mismatch: ' + JSON.stringify(result.home.actions));
    Array.prototype.forEach.call(firstActions, function (b) {
      var r = b.getBoundingClientRect();
      need(r.width >= 44 && r.height >= 44 && r.right <= cw + 0.5 && r.left >= -0.5, 'game action button small or out of bounds: ' + b.textContent);
    });

    // ---------- Detail sheet ----------
    firstActions[0].click();
    await waitFor(function () { return !doc.getElementById('detailSheet').hidden; }, 3000, 'detail sheet open');
    await sleep(400);
    var detailOverflow = overflow(doc, win, doc.getElementById('detailSheet'));
    need(!detailOverflow.overflowX, 'detail horizontal overflow: scrollWidth=' + detailOverflow.docScrollWidth + ' clientWidth=' + detailOverflow.docClientWidth);
    need(detailOverflow.offenderCount === 0, 'detail overflow elements: ' + JSON.stringify(detailOverflow.offenders.slice(0, 3)));
    var note = byId('comboQualityNote');
    need(!note.hidden && note.offsetHeight && note.textContent === '若原始分辨率较高，开启超分可能导致清晰度下降。','wrong or hidden SR hint');
    need(switchState('fi',true) && switchState('sr',true), 'both feature switches should start enabled');
    need(byId('saveState').getAttribute('aria-live')==='polite','autosave feedback is missing');
    need(!doc.querySelector('#saveCfg,#saveHint,#memberBtn,#memberNote,#boostOff'), 'old controls still present');
    need(byId('takeoverArea').hidden && byId('takeoverBtn').hidden,'managed card should not offer takeover');
    result.contrast.detail=readable(byId('detailSheet'));
    var detailIds = ['detailClose', 'fiBtn', 'boostPowerOnly', 'boost60120', 'boost3060', 'boost30120', 'boost40120', 'boost4590', 'powerBtn', 'thermalStock', 'thermalRelaxed', 'thermalCustom', 'srBtn', 'comboQualityNote', 'saveState'];
    var detailControls = detailIds.map(function (id) { return onScreen(doc, win, id); });
    result.detail = {
      overflow: detailOverflow,
      name: doc.getElementById('detailName').textContent,
      pkg: doc.getElementById('detailPkg').textContent,
      count: doc.getElementById('detailCount').textContent,
      controls: detailControls
    };
    detailControls.forEach(function (c) {
      need(c.found && c.visible, 'detail control not actually visible: ' + JSON.stringify(c));
      if (byId(c.id)?.tagName==='BUTTON') need(c.w>=44 && c.h>=44, 'small touch target: '+c.id);
    });
    for (const kind of ['fi','sr']) {
      var box=byId(kind+'Btn').getBoundingClientRect();
      var heading=byId(kind+'Btn').previousElementSibling.getBoundingClientRect();
      need(box.left>heading.right && Math.abs(box.top+box.height/2-heading.top-heading.height/2)<1,kind+' title and switch are not aligned');
    }

    // ---------- Thermal custom ----------
    var customVisible = !doc.getElementById('customRow').hidden;
    var hot = doc.getElementById('hotInput');
    var cool = doc.getElementById('coolInput');
    need(customVisible, 'customRow not shown for the saved custom strategy');
    need(hot.value === '50' && cool.value === '45', 'custom defaults mismatch: hot=' + hot.value + ' cool=' + cool.value);
    need(!hot.disabled && !cool.disabled, 'custom inputs disabled');
    var customOverflow = overflow(doc, win, doc.getElementById('detailSheet'));
    need(!customOverflow.overflowX, 'custom thermal horizontal overflow: scrollWidth=' + customOverflow.docScrollWidth + ' clientWidth=' + customOverflow.docClientWidth);
    need(customOverflow.offenderCount === 0, 'custom thermal overflow elements: ' + JSON.stringify(customOverflow.offenders.slice(0, 3)));
    var customControls = ['customRow', 'hotInput', 'coolInput', 'customHint'].map(function (id) { return onScreen(doc, win, id); });
    customControls.forEach(function (c) {
      need(c.found && c.visible, 'custom control not actually visible: ' + JSON.stringify(c));
    });
    // Invalid input must not reach the backend, even after the autosave debounce.
    var inputStart=win.__mockCalls.length;
    hot.value = '60';
    hot.dispatchEvent(new win.Event('input', { bubbles: true }));
    await sleep(850);
    var blockedOnBad=!win.__mockCalls.slice(inputStart).some(c=>c.startsWith('configure '));
    need(blockedOnBad, 'out-of-range hot=60 was saved');
    hot.value = '49';
    hot.dispatchEvent(new win.Event('input', { bubbles: true }));
    hot.dispatchEvent(new win.Event('change', { bubbles: true }));
    await waitFor(()=>{
      var calls=win.__mockCalls.slice(inputStart), idx=calls.indexOf('configure co.impactstd.K4 60-120 on custom 49 45 on');
      return readback(calls,idx) && !hot.disabled && /49\s*\/\s*45/.test(byId('gameList').textContent);
    },4000,'custom autosave and readback');
    need(hot.value==='49' && cool.value==='45' && !cool.disabled, 'custom temperatures were not retained');
    need(win.__mockCalls.slice(inputStart).filter(c=>c.startsWith('configure ')).length===1, 'duplicate writes for one temperature edit');
    result.custom = {
      overflow: customOverflow,
      customVisible: customVisible,
      hotValue: hot.value, coolValue: cool.value,
      hotDisabled: hot.disabled, coolDisabled: cool.disabled,
      blockedOnBad: blockedOnBad,
      hint: doc.getElementById('customHint').textContent,
      controls: customControls.map(function (c) { return { id: c.id, visible: c.visible, left: c.left, right: c.right, w: c.w, h: c.h }; })
    };

    var rapidStart=win.__mockCalls.length;
    byId('boost30120').click();
    byId('boost40120').click();
    await waitFor(()=>{
      var calls=win.__mockCalls.slice(rapidStart), idx=calls.indexOf('configure co.impactstd.K4 40-120 on custom 49 45 on');
      return readback(calls,idx) && byId('gameList').textContent.includes('40→120');
    },4000,'coalesced rapid tier change');
    need(win.__mockCalls.slice(rapidStart).filter(c=>c.startsWith('configure ')).length===1,'rapid tier changes were not coalesced');
    need(note.offsetHeight>0,'SR hint disappeared after FI tier change');
    var fiOff=await clickChange('fiBtn','configure',()=>switchState('fi',false));
    need(fiOff.endsWith(' off') && switchState('sr',true) && note.offsetHeight, 'disabling FI affected SR');
    need(byId('fiReason').parentElement===byId('detailFI') && byId('fiOptions').offsetHeight===0, 'FI options not collapsed correctly');
    result.contrast.fiOff=readable(byId('detailSheet'));
    var fiOn=await clickChange('fiBtn','configure',()=>switchState('fi',true));
    need(fiOn.endsWith(' on') && switchState('sr',true), 'enabling FI affected SR');
    var only=await clickChange('boostPowerOnly','configure',()=>byId('boostPowerOnly').classList.contains('active'));
    need(only.startsWith('configure co.impactstd.K4 off on ') && only.endsWith(' on'), 'power-only lost or disabled the master switch');
    var srOff=await clickChange('srBtn','sr',()=>switchState('sr',false));
    need(srOff==='sr co.impactstd.K4 off' && note.offsetHeight===0 && switchState('fi',true), 'disabling SR affected FI or did not hide the note');
    need(byId('srReason').parentElement===byId('detailExtra'),'SR reason is inside the collapsed area');
    result.contrast.srOff=readable(byId('detailSheet'));
    var srOn=await clickChange('srBtn','sr',()=>switchState('sr',true));
    need(srOn==='sr co.impactstd.K4 on' && note.offsetHeight && switchState('fi',true), 'SR hint did not return or FI was toggled');
    var changes=win.__mockCalls.slice(inputStart);
    need(changes.filter(c=>c==='games').length===(win.__inlineAck ? 0 : changes.filter(c=>/^(configure|sr) /.test(c)).length), 'unexpected readback count '+JSON.stringify(changes));

    doc.getElementById('detailClose').click();
    await waitFor(function () { return doc.getElementById('detailSheet').hidden; }, 3000, 'detail sheet close');
    await sleep(120);

    // ---------- Global factory workflow: cancel startup, prepare, then restore ----------
    if (parent.__mockScenario === 'first-boot') {
      async function twoStage(cancelFinal, label) {
        await waitFor(()=>!byId('mask').hidden && /1\/2/.test(byId('dlgTitle').textContent),3000,label+' first confirmation');
        var first=byId('dlgBody').textContent;
        byId('dlgOk').click();
        await waitFor(()=>!byId('mask').hidden && /2\/2/.test(byId('dlgTitle').textContent),3000,label+' second confirmation');
        var second=byId('dlgBody').textContent;
        if (cancelFinal) byId('dlgCancel').click(); else byId('dlgOk').click();
        return first+'\n'+second;
      }
      async function dismissReceipt() {
        await waitFor(()=>!byId('mask').hidden && byId('dlgCancel').hidden && byId('dlgTitle').textContent==='处理完成',3000,'factory receipt');
        byId('dlgOk').click();
        await waitFor(()=>byId('mask').hidden && byId('job').hidden,3000,'factory receipt dismissed');
      }

      // Foreign/missing capability: cancellation at either confirmation stage is read-only.
      win.__setMockIni({ini:'0',ini_mount:'foreign',declaration:'missing',activation:'unknown',activation_reason:'not_declared'});
      var missingRefresh=win.__mockCalls.length;
      byId('btnRefresh').click();
      await waitFor(()=>win.__mockCalls.slice(missingRefresh).includes('games') && byId('job').hidden && !byId('btnRefresh').disabled,3000,'switch foreign ready fixture to missing');
      var iniStart=win.__mockCalls.length;
      need(byId('btnReapply').offsetHeight>0 && !byId('btnReapply').disabled, 'foreign missing INI should offer confirmed reapply');
      byId('btnReapply').click();
      await waitFor(()=>!byId('mask').hidden && byId('dlgBody').textContent.includes('2048 字节'),3000,'INI scope details');
      need(byId('dlgBody').textContent.includes('当前可见完整文件') && byId('dlgBody').textContent.includes('cccccccccccccccc'), 'INI prompt omits full-file preservation or digest');
      byId('dlgCancel').click();
      await waitFor(()=>byId('mask').hidden && byId('job').hidden,3000,'cancel INI first stage');
      byId('btnReapply').click();
      await twoStage(true,'INI reapply');
      await waitFor(()=>byId('mask').hidden && byId('job').hidden,3000,'cancel INI second stage');
      need(!win.__mockCalls.slice(iniStart).some(c=>c.startsWith('reapply-cap ')), 'cancelled INI confirmation wrote config');

      byId('btnReapply').click();
      await twoStage(false,'INI reapply');
      await waitFor(()=>byId('mask').hidden && byId('job').hidden && win.__mockStatus.ini==='1' && win.__mockStatus.declaration==='ready',4000,'INI capability readback');
      need(win.__mockCalls.slice(iniStart).filter(c=>c.startsWith('reapply-cap ')).join(' ')==='reapply-cap '+win.__mockStatus.ini_token, 'reapply-cap command mismatch or duplicate');
      need(win.__mockIniWrites===1, 'missing declaration should be appended exactly once');
      need(byId('btnReapply').disabled, 'ready declaration should suppress further INI writes');
      var readyWrites=win.__mockCalls.filter(c=>c.startsWith('reapply-cap ')).length;
      win.__setMockIni({ini:'0',ini_mount:'unknown',declaration:'unknown'});
      var unknownRefresh=win.__mockCalls.length;
      byId('btnRefresh').click();
      await waitFor(()=>win.__mockCalls.slice(unknownRefresh).includes('games') && !byId('btnRefresh').disabled,3000,'unknown INI refresh');
      need(byId('btnReapply').disabled, 'unknown mount must disable reapply');
      byId('btnReapply').click();
      need(win.__mockCalls.filter(c=>c.startsWith('reapply-cap ')).length===readyWrites && win.__mockIniWrites===1, 'unknown mount attempted reapply or changed INI');
      win.__setMockIni({ini:'1',ini_mount:'own',declaration:'ready'});
      var readyRefresh=win.__mockCalls.length;
      byId('btnRefresh').click();
      await waitFor(()=>win.__mockCalls.slice(readyRefresh).includes('games') && byId('job').hidden && !byId('btnRefresh').disabled,3000,'restore ready INI fixture');

      // The bottom action has its own two-stage scope check and remains cancellable.
      var beforeFactoryCancel=win.__mockCalls.length;
      if (byId('btnFactoryPrepare').hidden || byId('btnFactoryPrepare').disabled) throw new Error('factory prepare button unavailable: state='+win.__mockStatus.factory_state+' token='+win.__mockStatus.factory_token+' pending='+byId('job').textContent+' calls='+JSON.stringify(win.__mockCalls.slice(-5)));
      byId('btnFactoryPrepare').click();
      await twoStage(true,'factory prepare');
      await waitFor(()=>byId('mask').hidden && byId('job').hidden,3000,'cancel factory prepare');
      need(!win.__mockCalls.slice(beforeFactoryCancel).some(c=>c.startsWith('factory-prepare ')), 'cancelled factory scope wrote config');
      byId('btnFactoryPrepare').click();
      await twoStage(true,'factory prepare');
      await waitFor(()=>byId('mask').hidden && byId('job').hidden,3000,'cancel factory final confirmation');
      need(!win.__mockCalls.slice(beforeFactoryCancel).some(c=>c.startsWith('factory-prepare ')), 'factory second-stage cancellation wrote config');

      // Legacy per-game entry closes the detail before invoking global prepare.
      var preset=doc.querySelector('#gameList [data-pkg="com.example.verylongpackagename.application"]');
      var conf=preset && Array.from(preset.querySelectorAll('.game-actions button')).find(b=>b.textContent==='配置');
      if (!conf) throw new Error('missing factory preset configuration action');
      conf.click();
      await waitFor(()=>!byId('detailSheet').hidden && !byId('takeoverArea').hidden && !byId('takeoverBtn').hidden,3000,'global prepare entry shown from preset');
      await sleep(180);
      var takeover=onScreen(doc,win,'takeoverBtn');
      need(takeover.visible && takeover.h>=44 && !byId('takeoverBtn').disabled && byId('takeoverBtn').textContent==='备份原厂并启用模块配置','invalid global prepare entry');
      result.contrast.preset=readable(byId('detailSheet'));
      var beforePrepare=win.__mockCalls.length;
      byId('takeoverBtn').click();
      await waitFor(()=>byId('detailSheet').hidden && !byId('mask').hidden,3000,'detail closes before global confirmation');
      need(!win.__mockCalls.slice(beforePrepare).some(c=>c.startsWith('factory-prepare ')), 'prepare started before range confirmations');
      result.contrast.confirm=readable(byId('mask'));
      var preparePrompt=await twoStage(false,'factory prepare');
      need(/备份\/清理目标行数：6/.test(preparePrompt),'prepare confirmation omitted exact factory row count');
      await waitFor(()=>!byId('mask').hidden && byId('dlgTitle').textContent==='处理完成' && win.__mockStatus.factory_state==='active' && byId('gameList').children.length===1,4000,'factory prepare readback');
      need(win.__mockCalls.slice(beforePrepare).filter(c=>c.startsWith('factory-prepare ')).join(' ')==='factory-prepare '+win.__mockStatus.factory_token+' --confirmed', 'factory prepare command mismatch or duplicate');
      need(!byId('btnFactoryRestore').hidden && byId('btnFactoryPrepare').hidden, 'active factory state visibility mismatch');
      await dismissReceipt();
      need(!byId('btnFactoryRestore').disabled, 'active factory state should enable restore after the job completes');

      // Simulate a later import overlapping an original preset and restore it.
      win.__seedOverlapModule();
      var overlapRefresh=win.__mockCalls.length;
      byId('btnRefresh').click();
      await waitFor(()=>win.__mockCalls.slice(overlapRefresh).includes('games') && !byId('btnRefresh').disabled && byId('gameList').children.length===2,3000,'overlapping module fixture');
      var beforeRestore=win.__mockCalls.length;
      byId('btnFactoryRestore').click();
      var restorePrompt=await twoStage(false,'factory restore');
      need(/恢复目标行数：1/.test(restorePrompt) && /撤销 1 条重叠模块记录/.test(restorePrompt),'restore confirmation omitted factory rows or module record count');
      await waitFor(()=>!byId('mask').hidden && byId('dlgTitle').textContent==='处理完成' && win.__mockStatus.factory_state==='restored' && byId('gameList').children.length===2,4000,'factory restore readback');
      need(/数据库核对不代表游戏缓存已刷新/.test(byId('dlgBody').textContent) && /重启游戏助手/.test(byId('dlgBody').textContent),'restore receipt omitted cache refresh instructions');
      need(win.__mockCalls.slice(beforeRestore).filter(c=>c.startsWith('factory-restore ')).join(' ')==='factory-restore '+win.__mockStatus.factory_token+' --confirmed', 'factory restore command mismatch or duplicate');
      need(byId('btnFactoryRestore').hidden && byId('btnFactoryRestore').disabled && byId('btnFactoryPrepare').offsetHeight>0, 'restored factory state buttons mismatch');
      var restoredRows=Array.from(byId('gameList').children);
      need(restoredRows.some(r=>r.dataset.pkg==='co.impactstd.K4') && restoredRows.some(r=>r.dataset.pkg==='com.example.verylongpackagename.application' && r.textContent.includes('原厂配置 · 尚未启用模块')), 'restore failed to keep module-only row or restore factory preset');
      need(win.__mockCalls.filter(c=>c.startsWith('factory-prepare ')).length===1 && win.__mockCalls.filter(c=>c.startsWith('factory-restore ')).length===1, 'factory workflow repeated a write or auto-reprepared');
      await dismissReceipt();
      byId('importCard').click();
      await waitFor(()=>doc.querySelector('#candidateList [data-pkg="com.example.verylongpackagename.application"]'),3000,'restored preset candidate');
      var candidate=doc.querySelector('#candidateList [data-pkg="com.example.verylongpackagename.application"]');
      need(candidate.textContent.includes('原厂预置') && !candidate.textContent.includes('已导入'), 'preset incorrectly marked imported');
      byId('sheetClose').click();
      await waitFor(()=>byId('importSheet').hidden,3000,'restored preset candidate closed');
      byId('btnFactoryPrepare').click();
      var repeat=await twoStage(false,'manual re-enable after restore');
      need(/备份\/清理目标行数：1/.test(repeat),'wrong restored target count');
      await dismissReceipt();
      need(win.__mockStatus.factory_state==='active' && win.__mockCalls.filter(c=>c.startsWith('factory-prepare ')).length===2, 'manual re-enable failed');
    } else {
      need(win.__mockStatus.factory_state==='active', 'default factory mock should start active');
      need(!Array.from(doc.querySelectorAll('#gameList > .game')).some(el=>el.querySelector('.tag')?.textContent.includes('原厂配置')), 'active mock contains an impossible factory preset row');
      need(byId('takeoverArea').hidden && byId('takeoverBtn').hidden, 'active module-only detail exposed preset takeover');
    }

    // ---------- Import sheet ----------
    doc.getElementById('importCard').click();
    await waitFor(function () {
      return !doc.getElementById('importSheet').hidden && doc.querySelectorAll('#candidateList .cand').length >= 3;
    }, 5000, 'import sheet candidates');
    await sleep(400);
    result.contrast.import=readable(byId('importSheet'));
    need(byId('joinMember').checked, 'default join option not checked');
    var importOverflow = overflow(doc, win, doc.getElementById('importSheet'));
    need(!importOverflow.overflowX, 'import horizontal overflow: scrollWidth=' + importOverflow.docScrollWidth + ' clientWidth=' + importOverflow.docClientWidth);
    need(importOverflow.offenderCount === 0, 'import overflow elements: ' + JSON.stringify(importOverflow.offenders.slice(0, 3)));
    var importControls = ['sheetClose', 'sheetTitle', 'sheetCount', 'search', 'showSystem', 'joinMember', 'linkPolicy', 'candidateList'].map(function (id) { return onScreen(doc, win, id); });
    importControls.forEach(function (c) {
      need(c.found && c.visible, 'import control not actually visible: ' + JSON.stringify(c));
    });
    var cands = Array.prototype.slice.call(doc.querySelectorAll('#candidateList .cand'));
    var candInfo = cands.map(function (c) {
      var r = c.getBoundingClientRect();
      var btn = c.querySelector('.btn');
      var br = btn ? btn.getBoundingClientRect() : null;
      return {
        text: c.textContent.replace(/\s+/g, ' ').trim().slice(0, 80),
        left: round(r.left), right: round(r.right),
        button: btn ? { text: btn.textContent, left: round(br.left), right: round(br.right), w: round(br.width), h: round(br.height) } : null
      };
    });
    candInfo.forEach(function (c, i) {
      need(c.left >= -0.5 && c.right <= cw + 0.5, 'candidate ' + i + ' overflows: ' + JSON.stringify(c));
      if (c.button) need(c.button.w > 0 && c.button.left >= -0.5 && c.button.right <= cw + 0.5, 'candidate ' + i + ' button out of bounds');
    });
    // Search and system toggle work inside the real page.
    byId('showSystem').click();
    await waitFor(()=>doc.querySelector('#candidateList [data-pkg="com.android.camera"]'),2000,'system apps filter');
    var camera=doc.querySelector('#candidateList [data-pkg="com.android.camera"]');
    need(camera.querySelector('button')?.textContent==='导入' && !camera.querySelector('button').disabled, 'camera must be importable');
    need(byId('linkPolicy').offsetHeight>0 && byId('linkPolicy').textContent==='因系统应用限制，加入游戏魔盒后可能无法使用侧栏；不推荐导入系统相机，可能导致照片质量下降', 'import warning hidden or mismatched');
    result.contrast.system=readable(byId('importSheet'));
    byId('showSystem').click();
    var search = doc.getElementById('search');
    search.value = '另一个应用';
    search.dispatchEvent(new win.Event('input', { bubbles: true }));
    await sleep(60);
    var filteredCount = doc.querySelectorAll('#candidateList .cand').length;
    need(filteredCount === 1, 'search filter expected 1 candidate, got ' + filteredCount);
    search.value = '';
    search.dispatchEvent(new win.Event('input', { bubbles: true }));
    await sleep(60);
    result.import = {
      overflow: importOverflow,
      controls: importControls.map(function (c) { return { id: c.id, visible: c.visible, left: c.left, right: c.right, w: c.w, h: c.h }; }),
      candidates: candInfo,
      filteredCount: filteredCount,
      count: doc.getElementById('sheetCount').textContent,
      calls: (win.__mockCalls || []).slice()
    };
    doc.getElementById('sheetClose').click();
    await waitFor(function () { return doc.getElementById('importSheet').hidden; }, 3000, 'import sheet close');
    need(!doc.getElementById('home').inert && !doc.body.classList.contains('locked'), 'home still blocked');
    need(win.__mockCalls.filter(cmd=>cmd==='entry-status').length===1 && !win.__mockCalls.includes('restart-gc'), 'unexpected second assistant stop');

    result.pass = fail.length === 0;
    frame.removeAttribute('srcdoc');
    return result;
  }

  window.__done = false;
  window.__result = null;
  window.__error = null;
  window.startTest = function (width, theme) {
    window.__done = false;
    window.__result = null;
    window.__error = null;
    runTest(width, theme).then(function (r) { window.__result = r; window.__done = true; })
      .catch(function (e) { window.__error = String((e && e.stack) || e); window.__done = true; });
    return 'started';
  };
})();
"""


def build_host_html(html, css, js):
    if "</script>" in js or "</script>" in css:
        raise RuntimeError("webroot asset contains </script>; cannot inline safely")
    doc = html
    link = '<link rel="stylesheet" href="style.css">'
    script = '<script src="app.js"></script>'
    motion = '<script src="motion.js"></script>'
    if motion not in doc or doc.find(motion) > doc.find(script):
        raise RuntimeError('missing motion component or wrong script order')
    doc = doc.replace(motion, '<script>\n' + (WEBROOT / 'motion.js').read_text('utf8') + '\n</script>', 1)
    if link not in doc or script not in doc:
        raise RuntimeError("index.html changed: stylesheet/script tags not found")
    doc = doc.replace(link, "<style>\n" + css + "\n</style>", 1)
    doc = doc.replace(script, "<script>\n" + MOCK_JS + "\n</script>\n<script>\n" + js + "\n</script>", 1)
    doc_json = json.dumps(doc, ensure_ascii=False).replace("<", "\\u003c")
    return (
        "<!doctype html><html><head><meta charset='utf-8'>"
        "<style>html,body{margin:0;padding:0;background:#000}iframe{display:block;border:0;height:900px}</style>"
        "</head><body><iframe id='frame' width='320' height='900'></iframe>"
        "<script>window.__DOC = " + doc_json + ";</script>"
        "<script>" + HOST_JS + "</script></body></html>"
    )


def main():
    try:
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    except Exception:
        pass
    timeout = WATCHDOG_SECONDS
    for arg in sys.argv[1:]:
        if arg.startswith("--timeout="):
            timeout = float(arg.split("=", 1)[1])
        elif arg.startswith("--widths="):
            WIDTHS[:] = [int(x) for x in arg.split("=", 1)[1].split(",") if x]
    print("webview_v3: reading module/webroot assets", flush=True)
    html = (WEBROOT / "index.html").read_text(encoding="utf-8")
    css = (WEBROOT / "style.css").read_text(encoding="utf-8")
    js = (WEBROOT / "app.js").read_text(encoding="utf-8")
    motion_mode = '--motion' in sys.argv
    # The window is hidden. Let the debounce/confirmation timers run at their
    # normal cadence, independently of the host's visibility throttling.
    os.environ['WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS'] = ('--disable-background-timer-throttling '
        '--disable-renderer-backgrounding --disable-backgrounding-occluded-windows')
    if motion_mode:
        if not any(arg.startswith('--widths=') for arg in sys.argv):
            WIDTHS[:] = [393]
    themes = ['dark'] if motion_mode else ['light', 'dark']
    matrix = [(w, theme) for w in WIDTHS for theme in themes]
    if not matrix:
        raise ValueError('at least one viewport width required')
    host = build_host_html(html, css, js)
    if motion_mode:
        host = host.replace('<script>window.__DOC = ', '<script>window.__sampleMotion=true;window.__DOC = ', 1)
        host = host.replace('var calls = [];', "var calls = [];Object.defineProperty(document,'hidden',{configurable:true,get:()=>false});", 1)

    watchdog = threading.Timer(timeout, _hard_exit, (2, "webview_v3: TIMEOUT after %.0fs, exiting" % timeout))
    watchdog.daemon = True
    watchdog.start()

    try:
        import webview
    except Exception as e:
        watchdog.cancel()
        print("webview_v3: FAIL pywebview import failed: %r" % (e,), flush=True)
        return 2

    try:
        window = webview.create_window(
            "v3-webui-layout-test",
            html=host,
            width=1280,
            height=1000,
            hidden=True,
            resizable=False,
            text_select=False,
            confirm_close=False,
        )
    except Exception as e:
        watchdog.cancel()
        print("webview_v3: FAIL create_window failed: %r" % (e,), flush=True)
        return 2

    results = []
    errors = []

    def finish():
        watchdog.cancel()
        sys.stdout.flush()
        if errors:
            for e in errors:
                print("webview_v3: FAIL " + e, flush=True)
            sys.stdout.flush()
            os._exit(1)
        if len(results) != len(matrix):
            print("webview_v3: FAIL incomplete run: %d/%d cases" % (len(results), len(matrix)), flush=True)
            sys.stdout.flush()
            os._exit(1)
        failed = [r for r in results if not r.get("pass")]
        print("\nwebview_v3: %s (%d/%d viewport/theme cases passed)" % (
            "PASS" if not failed else "FAIL", len(results) - len(failed), len(results)), flush=True)
        if failed:
            for r in failed:
                print("  width %d %s failures: %s" % (r.get("width"), r.get('theme'), "; ".join(r.get("failures", []))), flush=True)
            sys.stdout.flush()
            os._exit(1)
        sys.stdout.flush()
        os._exit(0)

    def run_checks():
        print("webview_v3: run_checks started, waiting for host page", flush=True)
        try:
            if not window.events.loaded.wait(25):
                raise RuntimeError('WebView2 did not signal the initial navigation')
            deadline = time.time() + 20
            while time.time() < deadline:
                try:
                    if window.evaluate_js("typeof window.startTest === 'function'") is True:
                        break
                except Exception:
                    pass
                time.sleep(0.1)
            else:
                raise RuntimeError("host page did not become ready (startTest missing)")
            print("webview_v3: host page ready, running widths", flush=True)
            for width, theme in matrix:
                window.evaluate_js("window.startTest(%d, '%s')" % (width, theme))
                deadline = time.time() + 45
                done = False
                while time.time() < deadline:
                    try:
                        done = window.evaluate_js("window.testDone()")
                    except Exception:
                        done = False
                    if done:
                        break
                    time.sleep(0.05)
                if not done:
                    phase = window.evaluate_js('window.__phase')
                    raise RuntimeError("timeout running width %d %s, last stage=%s" % (width, theme, phase))
                raw = window.evaluate_js("JSON.stringify(window.__error ? {error: window.__error} : window.__result)")
                if isinstance(raw, str):
                    data = json.loads(raw)
                else:
                    data = raw
                if isinstance(data, dict) and "error" in data:
                    trace = window.evaluate_js("JSON.stringify(document.getElementById('frame').contentWindow.__mockCalls)")
                    raise RuntimeError("width %d %s JS error: %s; commands=%s" % (width, theme, data["error"], trace))
                results.append(data)
                print_width_result(data)
        except Exception as e:
            print("webview_v3: run_checks exception: %r" % (e,), flush=True)
            errors.append(repr(e))
        finally:
            try:
                window.destroy()
            except Exception:
                pass
            finish()

    gui_error = None
    try:
        webview.start(run_checks, gui="edgechromium", debug=False)
    except Exception as e:
        gui_error = repr(e)

    watchdog.cancel()
    sys.stdout.flush()

    if gui_error:
        print("webview_v3: FAIL pywebview start failed: %s" % gui_error, flush=True)
        os._exit(2)
    os._exit(1)


def print_width_result(r):
    w = r.get("width")
    if 'curves' in r:
        print('WebView2 motion:', json.dumps(r, ensure_ascii=False), flush=True)
        return
    home = r.get("home", {})
    detail = r.get("detail", {})
    custom = r.get("custom", {})
    imp = r.get("import", {})
    ho = home.get("overflow", {})
    do = detail.get("overflow", {})
    co = custom.get("overflow", {})
    io = imp.get("overflow", {})
    print(
        "[width %s %s] %s | home scroll=%s/%s cards=%d | detail scroll=%s/%s | custom scroll=%s/%s visible=%s hot=%s cool=%s blockedOnBad=%s | import scroll=%s/%s cands=%d filtered=%d | min contrast=%s | failures=%d" % (
            w, r.get('theme'), "PASS" if r.get("pass") else "FAIL",
            ho.get("docScrollWidth"), ho.get("docClientWidth"),
            len(home.get("cards", [])),
            do.get("docScrollWidth"), do.get("docClientWidth"),
            co.get("docScrollWidth"), co.get("docClientWidth"),
            custom.get("customVisible"), custom.get("hotValue"), custom.get("coolValue"),
            custom.get("blockedOnBad"),
            io.get("docScrollWidth"), io.get("docClientWidth"),
            len(imp.get("candidates", [])), imp.get("filteredCount"),
            min(r.get('contrast', {}).values(),default='?'),
            len(r.get("failures", [])),
        ),
        flush=True,
    )
    if not r.get("pass"):
        for f in r.get("failures", []):
            print("    - " + f, flush=True)
    controls = []
    for c in home.get("controls", []):
        controls.append("%s:%s" % (c.get("id"), "hidden" if c.get("found") and c.get("hidden") else "ok" if c.get("found") and c.get("hasBox") and c.get("inViewportX") else "BAD"))
    print("    home controls: " + " ".join(controls), flush=True)
    if home.get("cards"):
        c0 = home["cards"][0]
        print("    card0: left=%s right=%s stacked=%s summaryCount=%s summary='%s' actions=%s" % (
            c0.get("left"), c0.get("right"), c0.get("stacked"), c0.get("summaryCount"),
            c0.get("summaryText"), ",".join(c0.get("actions", []))), flush=True)
    print("    metrics: " + json.dumps(home.get("metrics", {}), ensure_ascii=False), flush=True)
    print("    detail controls: " + " ".join("%s:%s" % (c.get("id"), "ok" if c.get("visible") else "BAD") for c in detail.get("controls", [])), flush=True)
    print("    custom controls: " + " ".join("%s:%s" % (c.get("id"), "ok" if c.get("visible") else "BAD") for c in custom.get("controls", [])), flush=True)
    print("    import controls: " + " ".join("%s:%s" % (c.get("id"), "ok" if c.get("visible") else "BAD") for c in imp.get("controls", [])), flush=True)


if __name__ == "__main__":
    sys.exit(main())
