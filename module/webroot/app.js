/* KernelSU WebUI. Only fixed operations and validated arguments reach the module. */
(function () {
  'use strict';
  const BIN = '/data/adb/modules/vivo-xfold-frame-interpolation/bin/vivo-memc.sh';
  const $ = id => document.getElementById(id);
  const text = (id, value) => { $(id).textContent = value; };
  const pkgOK = p => /^[A-Za-z0-9_]+(?:\.[A-Za-z0-9_]+)*$/.test(p);
  const pro = () => ['xfold3pro','xfold6'].includes(status.profile);
  let status = {}, games = new Map(), packages = [], knownList = false;
  const names = new Map(), system = new Map();
  let queue = Promise.resolve(), pending = 0, toastTimer, toastExitTimer, dialog, sheet = false, pushed = false, limit = 60;

  function runRaw(args) {
    return new Promise((resolve, reject) => {
      if (typeof ksu === 'undefined' || typeof ksu.exec !== 'function') {
        reject(new Error('未连接 KernelSU。请从管理器的模块页面打开此界面。')); return;
      }
      const name = 'vivo_memc_cb_' + Date.now() + '_' + Math.floor(Math.random() * 1e6);
      const timer = setTimeout(() => {
        delete window[name];
        reject(new Error('等待管理器超过 30 秒，命令可能仍在执行。请稍后刷新核实，勿重复操作。'));
      }, 30000);
      window[name] = (errno, stdout, stderr) => {
        clearTimeout(timer); delete window[name];
        const out = String(stdout || '').replace(/\r/g, '').replace(/\n+$/, '');
        const detail = [stderr, out].filter(Boolean).join('\n').trim();
        if (String(errno) !== '0' || /^\s*(?:ERROR:|Runtime error|Parse error|frame_sync_warn=|SQL error|busy\b|失败[:：])/im.test(detail)) {
          reject(new Error(detail || '命令退出码：' + errno));
        } else resolve(out);
      };
      try { ksu.exec('sh ' + BIN + ' ' + args + ' 2>&1', '{}', name); }
      catch (e) { clearTimeout(timer); delete window[name]; reject(e); }
    });
  }

  function toast(msg) {
    clearTimeout(toastTimer); clearTimeout(toastExitTimer);
    const box = $('toast'); text('toast', msg); box.hidden = false;
    box.classList.remove('out','show'); void box.offsetWidth; box.classList.add('show');
    toastTimer = setTimeout(() => {
      box.classList.remove('show'); box.classList.add('out');
      toastExitTimer = setTimeout(() => { box.hidden = true; box.classList.remove('out'); }, 260);
    }, 4200);
  }

  // A single history entry covers both questions. The final button is deliberately on the other side.
  function ask(title, body, action, second) {
    if (dialog) return Promise.resolve(false);
    return new Promise(resolve => {
      const focus = document.activeElement;
      let hasHistory = false, final = false;
      try { history.pushState({vivo:'prompt'}, ''); hasHistory = true; } catch (_) {}
      dialog = (value, back = false) => {
        dialog = null; $('mask').hidden = true;
        $('dlgOk').onclick = $('dlgCancel').onclick = null;
        $('home').inert = sheet; $('importSheet').inert = false;
        if (!sheet) document.body.classList.remove('locked');
        if (focus) focus.focus();
        if (hasHistory && !back) { try { history.back(); } catch (_) {} }
        resolve(value);
      };
      function render() {
        text('dlgTitle', second ? (final ? '最后确认 · 2/2' : '确认范围 · 1/2') : title);
        text('dlgBody', second ? title + '\n\n' + (final ? second : body) : body);
        text('dlgOk', second && !final ? '继续确认' : action || '知道了');
        $('dlgOk').style.order = final ? '-1' : '0';
        $('dlgOk').className = final ? 'btn btn-danger' : 'btn';
        $('dlgCancel').hidden = !action;
        $(action ? 'dlgCancel' : 'dlgOk').focus();
      }
      $('home').inert = $('importSheet').inert = true;
      document.body.classList.add('locked'); $('mask').hidden = false;
      $('dlgCancel').onclick = () => dialog(false);
      $('dlgOk').onclick = () => {
        if (second && !final) { final = true; render(); return; }
        dialog(true);
      };
      render();
    });
  }

  function enqueue(label, task) {
    pending++;
    queue = queue.then(async () => {
      $('toast').hidden = true; $('job').hidden = false; text('job', label + '…');
      updateButtons();
      try {
        const result = await task();
        if (result) toast(result);
      } catch (e) {
        const why = String(e.message || e);
        const help = /busy|locked|忙|稍后重试|同步中/i.test(why) ? '另一项操作尚未结束，请稍后刷新。'
          : /版本|不匹配|unsupported/i.test(why) ? '当前组件与适配条件不符，请核对设备与组件版本。'
          : '请核对以下信息，刷新确认后再操作。';
        $('job').hidden = true;
        await ask(label + '：未能确认结果', help + '\n\n' + why);
      } finally { pending--; $('job').hidden = true; updateButtons(); }
    });
    return queue;
  }

  function updateButtons() {
    const notReady = pending > 0 || !status.profile || status.nova_supported === '0';
    const missing = pro() && status.frame_count === 'pending';
    $('btnRefresh').disabled = pending > 0;
    $('importCard').disabled = notReady || missing || !knownList;
    for (const id of ['btnRestartGc','btnPrune','btnResetGc']) $(id).disabled = notReady;
    $('btnReapply').disabled = notReady || status.ini !== '0';
    $('btnSync').disabled = notReady || !pro() || missing;
  }

  function renderStatus() {
    const s = status, matched = s.compat === 'matched';
    const init = pro() && s.frame_count === 'pending';
    text('subLine', s.model ? ('vivo ' + s.model + (s.ic ? ' · ' + s.ic : '')) : '未识别设备');
    text('compat', !s.profile ? '状态不可用' : matched ? '适配版本匹配' : '当前版本未经验证');
    let title = '能力已声明', guide = '先导入游戏，再到游戏魔盒中选择插帧档位。';
    if (!s.profile) { title = '读取失败'; guide = '检查管理器权限后，点击刷新重试。'; }
    else if (s.nova_supported === '0') { title = '待适配'; guide = '未识别到已知 Nova 显示通路。已保留系统配置，暂不执行写入。'; }
    else if (s.ini !== '1') { title = s.ini === '0' ? '声明缺失' : '声明未知'; guide = s.ini === '0' ? '请先确认模块已加载，仍未声明时可重新应用能力。' : '无法确认配置，保留原状，不触发软重启。'; }
    else if (init) { guide = '进入游戏魔盒 → 超级帧率，返回这里点击刷新，等待名单初始化。'; }
    else if (!knownList) { guide = '请确认游戏魔盒已初始化，然后点击刷新。'; }
    else if (games.size > 0) {
      guide = pro() && s.frame_count === '0' ? '超级帧率名单为空。请先同步名单，再重新打开游戏魔盒。' : '请在游戏侧栏选择「提升帧率」或「优化功耗」。实际效果以游戏画面为准。';
    }
    text('capBadge', title); text('guide', guide);
    $('capBadge').className = 'badge ' + (s.ini === '1' ? 'badge-ok' : s.ini === '0' ? 'badge-bad' : 'badge-unknown');
    const display = v => !v || v === 'null' ? '未上报' : v;
    text('stIni', s.ini === '1' ? '已声明' : s.ini === '0' ? '未声明' : '未知');
    text('stMemc', display(s.memc)); text('stReq', display(s.req)); text('stEff', display(s.eff));
    text('stPid', display(s.gc_pid)); text('stGc', display(s.gc_version)); text('stVersion', display(s.gw_version));
    for (const id of ['syncArea','btnSync','syncHint']) $(id).hidden = !pro();
    for (const id of ['observerArea','gwTitle','stVersion']) $(id).hidden = !s.profile;
    text('stObserver', ({yes:'已注册', no:'未注册'})[s.gw_observer] || '未知');
    if (pro()) {
      text('stFrame', init ? '待初始化' : /^\d+$/.test(s.frame_count) ? s.frame_count + ' 条' : '未知');
      text('syncHint', init ? '请先在游戏魔盒中打开「超级帧率」并刷新。' : '名单总数含系统记录。已导入但没有出现在超级帧率中？请尝试同步名单。');
    }
    updateButtons();
  }

  async function refreshStatus() {
    try {
      const next = Object.create(null);
      for (const line of (await runRaw('status')).split('\n')) {
        const i = line.indexOf('=');
        if (i > 0) next[line.slice(0, i)] = line.slice(i+1).trim();
      }
      if (!['xfold2','xfold3pro','xfold6'].includes(next.profile)) throw new Error('未识别机型，已暂停管理操作。');
      status = next;
    } catch (e) { status = {}; clearGames('状态未就绪'); throw e; }
    finally { renderStatus(); }
  }

  function clearGames(msg) {
    knownList = false; games.clear(); text('gameCount','—'); empty('gameList',msg);
  }

  async function refreshGames() {
    try {
      const next = new Map();
      for (const line of (await runRaw('games')).split('\n').filter(Boolean)) {
        const [pkg, label, mode, flags] = line.split('\t');
        if (!pkgOK(pkg) || !mode) throw new Error('应用名单格式异常：' + line);
        next.set(pkg, {pkg, label:label || pkg, mode, flags:(flags || '').split(/\s+/)});
      }
      games = next; knownList = true;
      text('gameCount',games.size); text('gameList','');
      if (!games.size) empty('gameList','还没有配置应用。点击「导入应用」开始。');
      for (const game of games.values()) row($('gameList'), game.pkg, game);
    } catch (e) { clearGames('名单读取失败，请刷新。'); throw e; }
    finally { renderStatus(); }
  }

  async function refresh() {
    await refreshStatus();
    if (status.nova_supported === '0') { clearGames('待确认设备兼容性'); renderStatus(); return; }
    if (pro() && status.frame_count === 'pending') { clearGames('等待游戏魔盒创建名单'); renderStatus(); return; }
    await refreshGames();
  }

  function append(parent, tag, value, cls) {
    const el = document.createElement(tag);
    if (cls) el.className = cls;
    el.textContent = value; parent.appendChild(el); return el;
  }
  function empty(id, value) { text(id,''); append($(id),'p',value,'empty'); }
  function row(box, pkg, game) {
    const item = append(box,'div','',game ? 'game game-head card-in' : 'cand'), info = append(item,'div','',game ? 'game-info' : 'cand-name');
    const label = (game && game.label !== pkg && game.label) || names.get(pkg) || pkg;
    append(info,'div',label,game ? 'game-name' : 'cand-label').title = label;
    if (pkg !== label) append(info,'div',pkg,game ? 'game-pkg' : 'cand-pkg').title = pkg;
    if (game) {
      const preset = game.flags.includes('preset');
      append(item,'button','移除','btn btn-sm btn-ghost').onclick = async () => {
        if (pending || !await ask(preset ? '移除厂商预置配置？' : '移除插帧配置？', label + '\n' + pkg + '\n\n只移除插帧配置，不卸载应用。','移除',
          preset ? '将删除「' + label + '」的厂商预置插帧配置。重新导入不一定能还原原厂档位，确定继续？' : null)) return;
        return enqueue('移除应用', async () => {
          await runRaw((preset ? 'remove-preset ' : 'remove ') + pkg); await refreshGames();
          if (games.has(pkg)) throw new Error('重新读取后该应用仍在名单中。');
          await refreshStatus(); return '已移除，请重新打开游戏魔盒。';
        });
      };
    } else if (games.has(pkg)) append(item,'span','已导入','tag tag-on');
    else {
      const btn = append(item,'button','导入','btn btn-sm');
      btn.onclick = () => {
        if (pending || !knownList || games.has(pkg)) return;
        btn.disabled = true;
        return enqueue('导入 ' + label, async () => {
          try {
            const safe = (names.get(pkg) || '').replace(/[\x00-\x1f\x7f]/g,' ').replace(/'/g,"'\\''");
            const out = await runRaw('add ' + pkg + (safe ? " '" + safe + "'" : ''));
            if (pro() && !/^frame_sync=verified count=1$/m.test(out)) throw new Error('未收到双库写入校验结果。\n' + out);
            await refreshGames();
            if (!games.has(pkg)) throw new Error('重新读取后名单中没有 ' + pkg);
            await refreshStatus(); return '已导入 ' + label + '，请重新打开游戏魔盒。';
          } finally { if (sheet) renderCandidates(); }
        });
      };
    }
  }

  function isSystem(pkg) {
    if (system.has(pkg)) return system.get(pkg);
    return /^(android(?:\.|$)|com\.(android|google\.android|vivo|bbk|qualcomm|qti)\.)/.test(pkg);
  }
  function renderCandidates(reset=false) {
    if (reset) { limit = 60; $('candidateList').scrollTop = 0; }
    if (!knownList) { empty('candidateList','名单已失效，请返回首页刷新。'); return; }
    const q = $('search').value.trim().toLowerCase();
    const pool = packages.filter(p => $('showSystem').checked || !isSystem(p));
    const hits = pool.filter(p => (p + ' ' + (names.get(p) || '')).toLowerCase().includes(q));
    text('sheetCount', hits.length + ' / ' + pool.length); text('candidateList','');
    if (!hits.length) empty('candidateList','没有找到应用，请调整搜索条件或显示系统应用。');
    for (const pkg of hits.slice(0,limit)) row($('candidateList'),pkg);
    if (hits.length > limit) append($('candidateList'),'button','显示更多','btn btn-sm').onclick = () => { limit += 60; renderCandidates(); };
  }

  function openImport() {
    if (sheet || pending || $('importCard').disabled) return;
    sheet=true; $('home').inert=true; $('importSheet').hidden=false; document.body.classList.add('locked');
    try { history.pushState({vivo:'import'},''); pushed=true; } catch (_) {}
    packages=[]; $('search').value=''; text('sheetCount',''); empty('candidateList','正在读取应用…');
    return enqueue('读取应用', async () => {
      try {
        packages = Array.from(new Set((await runRaw('installed')).split('\n').map(p=>p.trim()).filter(pkgOK)));
        for (let i=0; i<packages.length && sheet && typeof ksu.getPackagesInfo === 'function'; i+=100) {
          try {
            const batch = packages.slice(i,i+100);
            const info = JSON.parse(ksu.getPackagesInfo(JSON.stringify(batch)) || '[]');
            for (const it of info) {
              const key = it.packageName || it.package;
              if (!batch.includes(key)) continue;
              names.set(key,String(it.label || it.appLabel || ''));
              if (typeof it.isSystem === 'boolean') system.set(key,it.isSystem);
            }
          } catch (_) { /* 没有名称时仍能按包名导入。 */ }
          if (i+100 < packages.length) await new Promise(resolve => setTimeout(resolve,0));
        }
        if (sheet) renderCandidates(true);
      } catch (e) { empty('candidateList','读取失败，请关闭后重试。'); throw e; }
    });
  }
  function closeImport(back=false) {
    if (!sheet) return;
    sheet=false; $('importSheet').hidden=true; $('home').inert=false;
    document.body.classList.remove('locked'); $('importCard').focus();
    if (pushed && !back) { try { history.back(); } catch (_) {} }
    pushed=false;
  }
  window.addEventListener('popstate', () => dialog ? dialog(false,true) : closeImport(true));
  window.addEventListener('keydown', e => {
    if (e.key === 'Escape') { if (dialog) dialog(false); else closeImport(); }
  });
  $('importCard').onclick = openImport;
  $('sheetClose').onclick = () => closeImport();
  $('search').oninput = $('showSystem').onchange = () => renderCandidates(true);
  $('btnRefresh').onclick = () => enqueue('刷新', async () => { await refresh(); return '状态已刷新'; });
  $('btnSync').onclick = () => {
    if (!pro() || $('btnSync').disabled) return;
    return enqueue('同步名单',async () => {
      const out = await runRaw('sync-frame');
      const m = /^frame_sync=verified count=(\d+)$/m.exec(out);
      if (!m) throw new Error('未收到同步校验结果。\n' + out);
      await refresh(); return Number(m[1]) ? '已核对 ' + m[1] + ' 个应用，请重新打开游戏魔盒。' : '没有可同步的应用，请先导入。';
    });
  };

  function action(id, title, detail, button, task, final) {
    $(id).onclick = async () => {
      if ($(id).disabled || pending || !await ask(title,detail,button,final)) return;
      return enqueue(title,task);
    };
  }
  action('btnRestartGc','重启游戏助手','游戏侧栏会暂时关闭。下次进入游戏时，系统会自动拉起游戏助手。','重启',async () => {
    await runRaw('restart-gc'); await refreshStatus(); return '游戏助手已停止，下次进入游戏时将自动拉起。';
  });
  action('btnReapply','重新应用能力','检测到能力声明缺失。若复查时仍缺失，将补齐声明并软重启，当前应用可能中断。请先保存工作。','重新应用',async () => {
    const out = await runRaw('reapply-cap'); await refreshStatus(); return out || '已检查声明状态';
  });
  action('btnPrune','清理未安装的预置游戏','只清理未安装游戏的插帧配置，执行前会备份。不会卸载应用或清空游戏助手设置。','确认清理',async () => {
    const out = await runRaw('prune --confirmed'); await refresh();
    await ask('清理结果',out || '命令已返回，未提供清理数量。请检查名单。');
  },'确认已了解备份和影响范围？仅删除未安装游戏的插帧配置，重新安装后可能需要再次导入。');
  action('btnResetGc','清空游戏魔盒全部数据','会清空插帧导入名单、游戏助手列表、悬浮窗和其他游戏魔盒设置。无法在此撤销。请先备份。','确认全部清空',async () => {
    const out = await runRaw('reset-gc --confirmed');
    clearGames('请先重新打开游戏魔盒，再刷新并导入。');
    await refreshStatus();
    await ask('清空命令已返回',(out ? out + '\n\n' : '') + '请手动重新打开游戏魔盒完成初始化，再返回此页刷新。');
  },'即将清空全部游戏魔盒数据，而非只清理未安装游戏。导入名单、游戏助手列表和设置都将丢失，需重新配置。');
  if (typeof ksu !== 'undefined' && typeof ksu.fullScreen === 'function') { try { ksu.fullScreen(false); } catch (_) {} }
  enqueue('读取设备',refresh);
})();
