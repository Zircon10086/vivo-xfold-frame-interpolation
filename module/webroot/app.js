/* KernelSU WebUI. Only fixed operations and validated arguments reach the module. */
(function () {
  'use strict';
  const BIN = '/data/adb/modules/vivo-xfold-frame-interpolation/bin/vivo-memc.sh';
  const $ = id => document.getElementById(id);
  const text = (id, value) => { $(id).textContent = value; };
  const pkgOK = p => /^[A-Za-z0-9_]+(?:\.[A-Za-z0-9_]+)*$/.test(p);
  const tokenOK = p => /^[0-9a-f]{64}$/.test(p || '');
  const pro = () => ['xfold3pro','xfold6'].includes(status.profile);
  const v3on = () => status.v3 === '1';
  const CAMERA = 'com.android.camera';
  const OBSERVED_COMBO_PKG = 'co.impactstd.K4';
  let status = {}, games = new Map(), packages = [], knownList = false;
  const names = new Map(), system = new Map();
  const {ask,page,card,toast} = window.XFoldUI;
  let queue = Promise.resolve(), pending = 0, sheet = false, limit = 60;
  let detail = null;
  const importPage=page($('importSheet'),$('sheetClose'),()=>{ sheet=false; });
  const detailPage=page($('detailSheet'),$('detailClose'),()=>{
    const d=detail;
    detail=null;
    if (d) flushSave(d);
  });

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

  function enqueue(label, task, quiet=false) {
    pending++;
    queue = queue.then(async () => {
      if (!quiet) { toast(); $('job').hidden=false; text('job',label+'…'); }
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
    $('btnReapply').disabled = notReady || status.ini !== '0' || status.ini_mount==='unknown';
    const factory=v3on() && Object.hasOwn(status,'factory_state');
    $('factoryArea').hidden=!factory;
    $('btnPrune').hidden=factory;
    $('btnFactoryPrepare').hidden=!factory || !['needs-confirm','restored'].includes(status.factory_state);
    $('btnFactoryPrepare').disabled=notReady || !factory || !tokenOK(status.factory_token);
    $('btnFactoryRestore').hidden=!factory || status.factory_state!=='active';
    $('btnFactoryRestore').disabled=notReady || !factory || status.factory_state!=='active' || !tokenOK(status.factory_token);
    if (detail && games.has(detail.pkg)) paintDetail();
  }

  function renderStatus() {
    const s = status;
    const init = pro() && s.frame_count === 'pending';
    const isV3 = v3on();
    text('subLine', s.model ? ('vivo ' + s.model + (s.ic ? ' · ' + s.ic : '')) : '未识别设备');
    text('compat', !s.profile ? '状态不可用' : isV3 ? '逐应用配置' : '基础配置');
    let title = '能力已声明', guide = '先导入游戏，再到游戏魔盒中选择插帧档位。';
    if (!s.profile) { title = '读取失败'; guide = '检查管理器权限后，点击刷新重试。'; }
    else if (s.nova_supported === '0') { title = '待适配'; guide = '未识别到已知 Nova 显示通路。已保留系统配置，暂不执行写入。'; }
    else if (s.ini !== '1') { title = s.ini === '0' ? '声明缺失' : '声明未知'; guide = s.ini === '0' ? '请先确认模块已加载，仍未声明时可重新应用能力。' : '无法确认配置，保留原状，不触发软重启。'; }
    else if (init) { guide = '进入游戏魔盒 → 超级帧率，返回这里点击刷新，等待名单初始化。'; }
    else if (!knownList) { guide = '请确认游戏魔盒已初始化，然后点击刷新。'; }
    else if (games.size > 0) {
      guide = pro() && s.frame_count === '0' ? '已有应用配置，但插帧专表为空。模块加载时会自动校准；仍异常请保留加载日志。' : '请在游戏侧栏选择「提升帧率」或「优化功耗」。实际效果以游戏画面为准。';
    }
    text('capBadge', title); text('guide', guide);
    $('mountNote').hidden=!['foreign','unknown'].includes(s.ini_mount);
    text('mountNote',s.ini_mount==='foreign' ? (s.declaration==='ready' ? '检测到其他挂载；现有完整配置已包含插帧声明，无需改写或重启。' :
      '检测到其他配置挂载。继续应用前需要确认，将保留当前全文并在末尾追加插帧声明。') :
      '无法核实配置挂载来源，暂不自动应用能力。请保留日志并核查冲突模块。');
    text('factoryInfo',({
      'needs-confirm':'首次使用需确认原厂规则处理范围。未处理时，原厂规则可能覆盖导入效果。',
      active:'模块模式已启用；原厂插帧/超分已备份。恢复将撤回重叠模块配置，保留其他导入。',
      restored:'已恢复原厂配置。本次不会自动再次清理，需要时可手动启用模块模式。',
      conflict:'原厂备份或数据库状态有冲突，已停止批量处理。请核对备份及日志，不要清除标记。'
    })[s.factory_state] || '当前设备没有原厂配置管理状态。');
    $('capBadge').className = 'badge ' + (s.ini === '1' ? 'badge-ok' : s.ini === '0' ? 'badge-bad' : 'badge-unknown');
    const display = v => !v || v === 'null' ? '未上报' : v;
    text('stIni', s.ini === '1' ? '已声明' : s.ini === '0' ? '未声明' : '未知');
    text('stMemc', display(s.memc)); text('stReq', display(s.req)); text('stEff', display(s.eff));
    text('stPid', display(s.gc_pid)); text('stGc', display(s.gc_version)); text('stVersion', display(s.gw_version));
    $('frameArea').hidden = !pro();
    for (const id of ['observerArea','gwTitle','stVersion']) $(id).hidden = !s.profile;
    text('stObserver', ({yes:'已注册', no:'未注册'})[s.gw_observer] || '未知');
    if (pro()) {
      text('stFrame', init ? '待初始化' : /^\d+$/.test(s.frame_count) ? s.frame_count + ' 条' : '未知');
    }
    $('srPathArea').hidden = !isV3; $('novaArea').hidden = !isV3;
    $('legacyFeedback').hidden = isV3;
    $('joinRow').hidden = !isV3;
    if (isV3) {
      text('stSrPath', ({dimension:'普通资格', table:'原厂专表', unknown:'未知'})[s.sr_path] || '未知');
      const bit = v => v === '1' ? '开' : v === '0' ? '关' : '未知';
      text('stNova', 'MEMC ' + bit(s.nova_memc) + ' · SR ' + bit(s.nova_sr));
    }
    updateButtons();
  }

  async function refreshStatus(first=false) {
    try {
      const next = Object.create(null);
      for (const line of (await runRaw(first ? 'entry-status' : 'status')).split('\n')) {
        const i = line.indexOf('=');
        if (i > 0) next[line.slice(0, i)] = line.slice(i+1).trim();
      }
      if (!['xfold2','xfold3pro','xfold6'].includes(next.profile)) throw new Error('未识别机型，已暂停管理操作。');
      status = next;
      if (first) toast(({
        stopped:'游戏助手已停止，可开始配置。', idle:'游戏助手未运行，无需停止。',
        skipped:'游戏中或非主用户，已跳过停止助手。', failed:'未能确认游戏助手已停止，请在空闲时手动重试。'
      })[next.entry_stop] || '无法确认设备空闲，未停止游戏助手。');
    } catch (e) { status = {}; clearGames('状态未就绪'); throw e; }
    finally { renderStatus(); }
  }

  function clearGames(msg) {
    knownList = false; games.clear(); text('gameCount','—'); empty('gameList',msg);
    if (detail) detailPage.close();
  }

  const BOOSTS = ['off','60-120','30-60','30-120','40-120','45-90'];
  const BOOST_BTN = {off:'boostPowerOnly','60-120':'boost60120','30-60':'boost3060','30-120':'boost30120','40-120':'boost40120','45-90':'boost4590'};
  const BOOST_TEXT = {'60-120':'60→120','30-60':'30→60','30-120':'30→120（实验）','40-120':'40→120（实验）','45-90':'45→90（实验·仅外屏）',dual:'旧版双档','off':'关闭','unknown':'未知'};
  const SR_TEXT = {off:'关闭', owned:'普通资格·模块', vendor:'原厂记录', unknown:'未知'};
  function onlyExtra(g) { return g.flags.includes('extra') && !g.flags.includes('managed'); }

  function parseGame(line) {
    const cols = line.split('\t');
    const [pkg, label, mode, flagsRaw] = cols;
    if (!pkgOK(pkg) || !mode) throw new Error('应用名单格式异常：' + line);
    const flags = (flagsRaw || '').split(/\s+/).filter(Boolean);
    const g = {pkg, label: label || pkg, mode, flags};
    const knownBoost = BOOSTS.includes(mode) || mode === 'dual' ? mode : 'unknown';
    const knownPower = flags.includes('power') ? 'on' : 'unknown';
    g.boost = cols[4] || knownBoost;
    g.power = cols[5] || knownPower;
    g.thermal = cols[6] || 'unknown';
    g.hot = cols[7] || '-';
    g.cool = cols[8] || '-';
    g.sr = cols[9] || 'unknown';
    g.member = cols[10] || 'unknown';
    g.link = cols[11] || 'unknown';
    g.monitor = cols[12] || 'unknown';
    // Never infer an enabled master switch from stale or malformed flags.
    g.enabled = cols[13] || (cols.length === 13 && flags.includes('managed') &&
      (BOOSTS.includes(g.boost) && g.boost !== 'off' || g.power === 'on') ? 'on' : 'unknown');
    return g;
  }

  function thermalText(g) {
    if (g.thermal === 'stock') return '原厂策略';
    if (g.thermal === 'relaxed') return '放宽 50/45°C';
    if (g.thermal === 'custom') {
      const ok = /^\d+$/.test(g.hot) && /^\d+$/.test(g.cool);
      return ok ? ('自定义 ' + g.hot + '/' + g.cool + '°C') : '自定义';
    }
    return '未知';
  }
  function powerText(p) { return p === 'on' ? '开启（30→60）' : p === 'off' ? '关闭' : '未知'; }
  function drawGames(previous) {
    text('gameCount',games.size); text('gameList','');
    if (!games.size) empty('gameList','还没有配置应用。点击「导入应用」开始。');
    for (const game of games.values()) row($('gameList'),game.pkg,game,!previous.has(game.pkg));
  }

  async function refreshGames() {
    try {
      const next = new Map();
      for (const line of (await runRaw('games')).split('\n').filter(Boolean)) {
        const game = parseGame(line);
        next.set(game.pkg, game);
      }
      const previous=games;
      const departing=Array.from($('gameList').children).filter(el=>el.dataset.pkg && !next.has(el.dataset.pkg));
      if (departing.length && !sheet && !detail) await Promise.all(departing.map(card.leave));
      games = next; knownList = true;
      drawGames(previous);
    } catch (e) { clearGames('名单读取失败，请刷新。'); throw e; }
    finally {
      if (detail && !detail.saving) { if (games.has(detail.pkg)) renderDetail(); else await detailPage.close(); }
      renderStatus();
    }
  }

  async function refresh(first=false) {
    await refreshStatus(first);
    if (status.nova_supported === '0') { clearGames('待确认设备兼容性'); renderStatus(); return; }
    if (pro() && status.frame_count === 'pending') { clearGames('等待游戏魔盒创建名单'); renderStatus(); return; }
    await refreshGames();
  }

  function parseFields(out) {
    const fields=Object.create(null);
    for (const line of out.split('\n')) {
      const at=line.indexOf('=');
      if(at>0) {
        const key=line.slice(0,at);
        if (Object.hasOwn(fields,key)) throw new Error('回读字段重复，请刷新核实');
        fields[key]=line.slice(at+1);
      }
    }
    return fields;
  }

  async function changeFactory(action) {
    if (!v3on()) throw new Error('当前设备不支持批量原厂配置管理');
    const current=parseFields(await runRaw('factory-status'));
    const prepare=action==='prepare', expected=prepare ? 'active' : 'restored';
    Object.assign(status,current);renderStatus();
    const allowed=prepare ? ['needs-confirm','restored'] : ['active'];
    if (!allowed.includes(current.factory_state) || !tokenOK(current.factory_token) || !/^\d+$/.test(current.factory_rows || '')) {
      throw new Error('原厂配置状态已变化或存在冲突，请刷新并核对备份。');
    }
    const title=prepare?'备份原厂并启用模块配置':'恢复原厂配置';
    const scope=prepare ?
      '将备份并移除这台 X Fold3 Pro 的全部原厂插帧、节能和超分规则及其关联（含相关黑名单、通配和渠道规则、专表）。未导入模块的游戏也会暂时失去原厂资格。保留已核实的模块配置、魔盒成员、用户历史、光效和其他功能。' :
      '将从本机备份恢复原厂插帧/超分规则及其关联，撤回与原厂范围重叠的模块配置及收据。没有原厂配置的模块新增应用保留。不会恢复旧的成员库或用户历史。';
    const count='\n\n本次待核对配置及关联记录数：'+current.factory_rows;
    if (!await ask(title,scope+count,'确认并执行',scope+'\n\n执行前将生成并校验备份。若数据库、安装身份或配置在确认后变化，会拒绝继续。请确认已退出游戏并保留备份。')) return false;
    let out;
    try { out=await runRaw('factory-'+action+' '+current.factory_token+' --confirmed'); }
    finally { await refresh(); }
    const receipt=parseFields(out);
    if (receipt.factory!=='verified' || receipt.action!==action || !receipt.backup || status.factory_state!==expected) {
      throw new Error('未确认原厂配置处理结果，请保留备份核对。\n'+out);
    }
    await ask('处理完成','配置已回读。请重新进入游戏核对侧栏。\n\n备份位置\n'+receipt.backup);
    return true;
  }

  async function confirmCapability() {
    const current=parseFields(await runRaw('ini-status'));
    Object.assign(status,current);renderStatus();
    if (current.ini_mount==='unknown' || !tokenOK(current.ini_token)) throw new Error('无法核实挂载来源，未继续应用能力。');
    const foreign=current.ini_mount==='foreign';
    if (current.declaration==='ready' && !foreign) { toast('当前配置已有完整插帧声明，无需更改。'); return; }
    if (!['missing','ready'].includes(current.declaration)) throw new Error('现有插帧段不完整或重复，未追加同名配置。请核对日志。');
    const alreadyReady=current.declaration==='ready';
    const explain=(foreign?'检测到其他模块或系统叠加的 vivo_config 配置。':'当前配置缺少游戏插帧声明。')+
      '\n\n'+(alreadyReady?'当前文件已有完整声明，继续仅重新核对后保留该挂载，不改写或重启。':'将以当前可见完整文件为基础，仅在末尾追加缺失的游戏插帧段。')+
      '不卸载或修改下层模块。\n当前大小：'+(current.ini_bytes || '未知')+' 字节\n配置摘要：'+(current.ini_sha || current.ini_token).slice(0,16)+
      (alreadyReady?'':'\n\n新增声明后可能立即重载系统界面，当前应用会中断，请保存工作。');
    if (!await ask(foreign?'检测到配置挂载冲突':'应用插帧能力',explain,'继续应用',explain+'\n\n确认当前其他模块配置可与插帧共存并继续？')) return;
    let out;
    try { out=await runRaw('reapply-cap '+current.ini_token); }
    finally { await refreshStatus(); }
    if (status.ini!=='1') throw new Error('未确认新增声明生效，请核对挂载与日志。\n'+out);
    toast(out || (alreadyReady?'已核对现有插帧声明，未改写挂载。':'已确认插帧声明'));
  }

  async function startup() {
    await refresh(true);
    if (status.ini_mount==='foreign') await confirmCapability();
    if (v3on() && status.factory_state==='needs-confirm') await changeFactory('prepare');
  }

  function append(parent, tag, value, cls) {
    const el = document.createElement(tag);
    if (cls) el.className = cls;
    el.textContent = value; parent.appendChild(el); return el;
  }
  function empty(id, value) { text(id,''); append($(id),'p',value,'empty'); }
  function setCls(el, cls, on) { if (on) el.classList.add(cls); else el.classList.remove(cls); }

  function summaryItem(box, label, value) {
    const item = append(box, 'span', '', 'sum-item');
    append(item, 'em', label);
    append(item, 'b', value);
    return item;
  }

  function row(box, pkg, game, animate=true) {
    const item = append(box,'div','',game ? 'game' : 'cand');
    item.dataset.pkg=pkg;
    const info = append(item,'div','',game ? 'game-info' : 'cand-name');
    const label = (game && game.label !== pkg && game.label) || names.get(pkg) || pkg;
    append(info,'div',label,game ? 'game-name' : 'cand-label').title = label;
    if (pkg !== label) append(info,'div',pkg,game ? 'game-pkg' : 'cand-pkg').title = pkg;
    if (game) {
      if (game.flags.includes('preset')) append(info,'span','原厂配置 · 尚未启用模块','tag');
      if (v3on() && game.link === 'conflict') append(info,'span','记录冲突','tag tag-bad');
      else if (v3on() && game.monitor === 'active') append(info,'span','插帧请求匹配','tag');
      const sum = append(item,'div','','game-summary');
      const off = game.enabled === 'off';
      summaryItem(sum,'提升',off ? '已关闭' : BOOST_TEXT[game.boost] || '未知');
      summaryItem(sum,'节能',off ? '已关闭' : powerText(game.power));
      if (v3on()) {
        summaryItem(sum,'超分',status.sr_path === 'table' ? (game.sr==='owned' ? '专表优先' : '原厂专表') : (SR_TEXT[game.sr] || '未知'));
        summaryItem(sum,'温控',onlyExtra(game) ? '不适用' : off ? '已暂停' : thermalText(game));
      }
      const actions = append(item,'div','','game-actions');
      if (v3on() && !(pkg === CAMERA && game.flags.includes('preset'))) {
        append(actions,'button','配置','btn btn-sm').onclick = () => openDetail(pkg);
      }
      if (!(v3on() && onlyExtra(game)) && !(status.profile === 'xfold3pro' && pkg === CAMERA && game.flags.includes('preset'))) {
        const preset = game.flags.includes('preset');
        const delBtn = append(actions,'button','移除','btn btn-sm btn-ghost');
        if (v3on() && game.link === 'conflict') delBtn.disabled = true;
        delBtn.onclick = async () => {
          if (pending || delBtn.disabled || !await ask(preset ? '移除厂商预置配置？' : '移除插帧配置？', label + '\n' + pkg + '\n\n只移除插帧配置，不卸载应用' + (v3on() ? '；默认保留游戏魔盒成员和超分。' : '。'),'移除',
            preset ? '将删除「' + label + '」的厂商预置插帧配置。重新导入不一定能还原原厂档位，确定继续？' : null)) return;
          return enqueue('移除应用', async () => {
            await runRaw((preset ? 'remove-preset ' : 'remove ') + pkg); await refreshGames();
            const left = games.get(pkg);
            if (left) {
              if (v3on() && left.flags.includes('extra')) { await refreshStatus(); return '已移除插帧配置，游戏魔盒成员/超分已保留，请重新打开游戏魔盒。'; }
              throw new Error('重新读取后该应用仍在名单中。');
            }
            await refreshStatus(); return '已移除，请重新打开游戏魔盒。';
          });
        };
      }
    } else {
      const cur = games.get(pkg);
      const conflict = cur && v3on() && cur.link === 'conflict';
      const reimport = cur && v3on() && onlyExtra(cur) && !conflict;
      if (conflict) append(item,'span','冲突锁定','tag tag-bad');
      else if (cur && !reimport) append(item,'span','已导入','tag tag-on');
      else {
        const btn = append(item,'button', reimport ? '重新导入' : '导入','btn btn-sm');
        btn.onclick = () => {
          if (pending || !knownList) return;
            if (games.has(pkg) && !reimport) return;
            if (v3on() && status.factory_state==='conflict') { toast('原厂备份或数据库冲突，未导入'); return; }
          const wantJoin = v3on() && $('joinMember').checked;
          btn.disabled = true;
          return enqueue(reimport ? '重新导入 ' + label : '导入 ' + label, async () => {
            try {
              const safe = (names.get(pkg) || '').replace(/[\x00-\x1f\x7f]/g,' ').replace(/'/g,"'\\''");
              let out;
              try { out = await runRaw('add ' + pkg + (safe ? " '" + safe + "'" : '')); }
              catch (e) { await refreshGames(); await refreshStatus(); throw e; }
              if (pro() && !/^frame_sync=verified count=1$/m.test(out)) {
                await refreshGames(); await refreshStatus();
                throw new Error('未收到双库写入校验结果。\n' + out);
              }
              let memberCmdErr = null;
              if (wantJoin) {
                try { await runRaw('member ' + pkg + ' join'); }
                catch (e) { memberCmdErr = e; }
              }
              await refreshGames(); await refreshStatus();
              const cur = games.get(pkg);
              if (!cur) throw new Error('重新读取后名单中没有 ' + pkg);
              if (wantJoin) {
                if (memberCmdErr || !['owned','existing'].includes(cur.member)) {
                  throw new Error('插帧已导入，成员未确认。\n回读成员=' + (cur.member || 'unknown')
                    + (memberCmdErr ? '\n' + String(memberCmdErr.message || memberCmdErr) : ''));
                }
                return '已导入 ' + label + '，已核对魔盒名单。请重新进入游戏确认侧栏。';
              }
              return '已导入 ' + label + '，请重新打开游戏魔盒。';
            } finally { if (sheet) renderCandidates(); }
          });
        };
      }
    }
    if (animate) card.enter(item);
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
    const old=new Set(Array.from($('candidateList').children,el=>el.dataset.pkg));
    text('sheetCount', hits.length + ' / ' + pool.length); text('candidateList','');
    if (!hits.length) empty('candidateList','没有找到应用，请调整搜索条件或显示系统应用。');
    for (const pkg of hits.slice(0,limit)) row($('candidateList'),pkg,null,!old.has(pkg));
    if (hits.length > limit) append($('candidateList'),'button','显示更多','btn btn-sm').onclick = () => { limit += 60; renderCandidates(); };
  }

  function openImport() {
    if (sheet || pending || $('importCard').disabled || !importPage.open()) return;
    sheet=true;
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
  function openDetail(pkg) {
    if (!v3on() || detail || sheet || pending || !games.has(pkg) || !detailPage.open()) return;
    detail = {pkg, timer:null, saving:false, dirty:new Set()};
    $('detailSheet').querySelector('.detail-scroll').scrollTop=0;
    renderDetail();
  }

  const thermalButtons = {stock:'thermalStock', relaxed:'thermalRelaxed', custom:'thermalCustom'};
  const thermalHints = {
    stock:'由游戏魔盒决定何时暂停和恢复插帧。',
    relaxed:'暂停 50°C，恢复 45°C。系统仍可提前限功耗或降频。',
    custom:'只调整插帧的暂停和恢复温度，不改变整机温控。'
  };
  function frameOK(x) {
    return BOOSTS.includes(x.boost) && ['on','off'].includes(x.power) &&
      (x.boost !== 'off' || x.power === 'on') && ['on','off'].includes(x.enabled) &&
      Object.hasOwn(thermalButtons,x.thermal) && (x.thermal !== 'custom' ||
        (/^(3[89]|4[0-9]|50)$/.test(x.hot) && /^(3[3-9]|4[0-8])$/.test(x.cool) && +x.hot - +x.cool >= 2));
  }
  function frameArgs(x) {
    const custom = x.thermal === 'custom';
    return [x.boost,x.power,x.thermal,custom ? x.hot : '-',custom ? x.cool : '-',x.enabled].join(' ');
  }
  function saveState(d, state, message) {
    if (detail !== d) return;
    $('saveState').dataset.state = state;
    text('saveState',message);
  }
  function eligiblePreset(game) {
    return game.flags.includes('preset') && !game.flags.includes('managed') &&
      ['needs-confirm','restored'].includes(status.factory_state) && tokenOK(status.factory_token);
  }
  function setSwitch(id,on,locked,reason,other) {
    const button=$(id+'Btn');
    button.setAttribute('aria-checked',String(on));
    button.disabled=locked;
    text(id+'Btn',other || (on ? '已开启' : '已关闭'));
    $(id+'Options').hidden=!on;
    $(id+'Reason').hidden=!reason;
    text(id+'Reason',reason || '');
  }
  function paintDetail() {
    const d=detail, g=d && games.get(d.pkg);
    if (!g || !d.draft) return;
    const x=d.draft, preset=g.flags.includes('preset'), managed=g.flags.includes('managed');
    const busy=pending>0 && !d.saving, conflict=g.link==='conflict';
    const take=eligiblePreset(g);
    $('takeoverArea').hidden=$('takeoverBtn').hidden=!take;
    $('takeoverBtn').disabled=!take || pending>0 || d.dirty.size>0;
    $('detailFI').hidden=onlyExtra(g);
    const reason=conflict ? '配置有冲突，请刷新核对。' : preset ? '原厂插帧配置只读。' :
      !managed || !['on','off'].includes(g.enabled) ? '尚未确认插帧配置，请刷新核对。' : '';
    const fiOn=x.enabled==='on' && managed;
    setSwitch('fi',fiOn,busy || !!reason,reason,preset ? '原厂' : g.enabled==='unknown' ? '未知' : '');
    const locked=busy || !!reason || !fiOn;
    for (const b of BOOSTS) {
      const el=$(BOOST_BTN[b]);
      setCls(el,'active',x.boost===b); el.disabled=locked;
    }
    setCls($('powerBtn'),'active',x.power==='on');
    $('powerBtn').disabled=locked || x.boost==='off';
    text('powerBtn',x.power==='on' ? '节能：开启（30→60）' : '节能：关闭');
    for (const [t,id] of Object.entries(thermalButtons)) {
      setCls($(id),'active',x.thermal===t); $(id).disabled=locked;
    }
    const custom=x.thermal==='custom';
    $('customRow').hidden=!custom;
    text('thermalHint',thermalHints[x.thermal] || '请先选择温控策略。');
    const invalid=custom && !frameOK(x);
    for (const key of ['hot','cool']) {
      const el=$(key+'Input'); el.disabled=locked || !custom;
      if (el.value!==x[key]) el.value=x[key];
      el.setAttribute('aria-invalid',String(invalid));
    }
    text('customHint',invalid ? '暂未保存。暂停 38–50°C、恢复 33–48°C，均为整数且相差至少 2°C。' :
      '暂停 38–50°C，恢复 33–48°C，恢复至少低 2°C。');
    const srReason=g.sr==='vendor' ? '原厂超分记录只读，不代表当前已启用。' :
      !['off','owned'].includes(g.sr) ? '超分归属未知，请刷新核对。' :
      g.sr!=='owned' && conflict ? '记录冲突，不能新增超分。' :
      g.sr!=='owned' && status.sr_path!=='dimension' ? '无法安全新增普通资格，原厂专表不会被改写。' : '';
    setSwitch('sr',x.sr==='owned',busy || !!srReason,srReason,g.sr==='vendor' ? '原厂' : g.sr==='unknown' ? '未知' : '');
    text('srNote',status.sr_path==='table' ? '原厂专表优先。关闭只撤销模块登记的普通资格。' :
      g.pkg===OBSERVED_COMBO_PKG ? '普通资格已选，请在游戏侧栏选择「原始」或「超高」。' :
      '这里只管理普通超分资格，画质档位请在游戏侧栏选择。');
  }

  function renderDetail() {
    const d=detail, g=d && games.get(d.pkg);
    if (!g) return;
    d.draft={...g,hot:g.thermal==='custom' ? g.hot : '',cool:g.thermal==='custom' ? g.cool : ''};
    text('detailName',(g.label!==g.pkg && g.label) || names.get(g.pkg) || g.pkg);
    text('detailPkg',g.pkg);
    text('detailCount',g.flags.includes('preset') ? '原厂预置' : '自动保存');
    saveState(d,'',g.link==='conflict' ? '记录冲突，部分操作不可用' :
      g.flags.includes('preset') ? '原厂配置受保护' : '修改后自动保存');
    paintDetail();
  }

  // Each open detail page owns its own debounce and draft. Capture the page,
  // not the global selection: Back must never send edits to a different app.
  function queueSave(kind,delay=180) {
    const d=detail;
    if (!d) return;
    d.dirty.add(kind);
    clearTimeout(d.timer);
    d.timer=setTimeout(()=>flushSave(d),delay);
    paintDetail();
    saveState(d,'saving','等待自动保存…');
    if (d.dirty.has('fi') && !frameOK(d.draft)) saveState(d,'error','插帧参数不完整，暂未保存');
  }

  async function readSaved(d,out,allowGone) {
    const rows=out.split('\n').filter(line=>line.startsWith('saved_row='));
    if (!rows.length) {
      // Older bridges omit the inline row. One list read, not status + list.
      await refreshGames();
    } else {
      if (rows.length!==1) throw new Error('配置回读结果不唯一');
      const line=rows[0].slice('saved_row='.length);
      if (line) {
        const g=parseGame(line);
        if (g.pkg!==d.pkg || line.split('\t').length!==14) throw new Error('应用配置回读不匹配');
        games.set(d.pkg,g);
      } else if (allowGone) games.delete(d.pkg);
      else throw new Error('未读到目标配置');
    }
    return games.get(d.pkg);
  }

  async function writeSetting(d,kind,x) {
    const g=games.get(d.pkg);
    if (!g || !knownList || !v3on()) throw new Error('应用状态已变化，请刷新');
    if (kind==='fi') {
      if (g.link==='conflict' || !g.flags.includes('managed') || !['on','off'].includes(g.enabled) || !frameOK(x)) throw new Error('不能修改当前插帧配置');
      if (frameArgs(g)===frameArgs(x)) return;
      const out=await runRaw('configure '+d.pkg+' '+frameArgs(x));
      if (!/^frame_sync=verified count=1$/m.test(out)) throw new Error('缺少插帧写入回执');
      const r=await readSaved(d,out,false);
      if (!r || !r.flags.includes('managed') || r.link==='conflict' || frameArgs(r)!==frameArgs(x)) throw new Error('插帧档位与回读不一致');
    } else {
      if (x.sr===g.sr) return;
      const enable=x.sr==='owned';
      if (enable ? (g.sr!=='off' || status.sr_path!=='dimension' || g.link==='conflict') : (x.sr!=='off' || g.sr!=='owned')) throw new Error('不能修改当前超分资格');
      const out=await runRaw('sr '+d.pkg+' '+(enable ? 'on' : 'off'));
      const allowGone=!enable && onlyExtra(g) && g.member!=='owned';
      const r=await readSaved(d,out,allowGone);
      if (r ? r.sr!==x.sr : !allowGone) throw new Error('超分资格与回读不一致');
    }
  }

  function flushSave(d) {
    clearTimeout(d.timer); d.timer=null;
    if (d.saving || !d.dirty.size) return;
    if (d.dirty.has('fi') && !frameOK(d.draft)) {
      d.dirty.delete('fi');
      if (detail!==d) toast('温度或档位无效，未保存插帧更改。');
      if (!d.dirty.size) return;
    }
    d.saving=true;
    return enqueue('自动保存',async()=>{
      let error;
      try {
        // New input remains editable while a write is in flight. Only the newest
        // complete value per feature is sent on the next pass.
        while (d.dirty.size) {
          const kind=d.dirty.values().next().value;
          d.dirty.delete(kind);
          const x={...d.draft};
          if (kind==='fi' && !frameOK(x)) continue;
          saveState(d,'saving','正在保存…');
          await writeSetting(d,kind,x);
          if (d.timer!==null && detail===d) break;
        }
      } catch (e) {
        error=e; d.dirty.clear(); clearTimeout(d.timer);d.timer=null;
        try { await refreshGames(); } catch (_) { /* refreshGames clears the unverified list */ }
      } finally {
        d.saving=false;
        if (knownList) drawGames(games);
      }
      if (error) {
        if (detail===d && games.has(d.pkg)) renderDetail();
        else if (detail===d) await detailPage.close();
        saveState(d,'error','保存未确认，请核对当前配置');
        throw new Error(d.pkg+'\n'+error.message+'\n请以回读值为准，未确认的更改不会自动重试。');
      }
      if (detail===d && !games.has(d.pkg)) await detailPage.close();
      if (d.dirty.size && !d.timer) flushSave(d);
      if (!d.dirty.size) {
        if (d.draft.thermal==='custom' && !frameOK(d.draft)) saveState(d,'error','温度无效，插帧参数未保存');
        else saveState(d,'saved','已保存 · 重新进入游戏后核对');
      }
    },true);
  }

  function flushOnExit() { if (detail) flushSave(detail); }
  window.addEventListener('pagehide',flushOnExit);
  window.addEventListener('visibilitychange',()=>{ if (document.hidden) flushOnExit(); });
  $('detailClose').addEventListener?.('click',flushOnExit,true);
  $('fiBtn').onclick=()=>{
    if (!detail || $('fiBtn').disabled) return;
    const d=detail, x=d.draft;
    if (!frameOK(x)) { saveState(d,'error','请先修正温度或选择有效档位');return; }
    x.enabled=x.enabled==='on' ? 'off' : 'on';queueSave('fi');
  };
  for (const b of BOOSTS) $(BOOST_BTN[b]).onclick=()=>{
    if (!detail || $(BOOST_BTN[b]).disabled) return;
    detail.draft.boost=b;
    if (b==='off') detail.draft.power='on';
    queueSave('fi');
  };
  $('powerBtn').onclick=()=>{
    if (!detail || $('powerBtn').disabled) return;
    const x=detail.draft; x.power=x.power==='on' ? 'off' : 'on';queueSave('fi');
  };
  for (const [thermal,id] of Object.entries(thermalButtons)) $(id).onclick=()=>{
    if (!detail || $(id).disabled) return;
    const x=detail.draft;x.thermal=thermal;
    if (thermal==='custom') { x.hot=x.hot || '50'; x.cool=x.cool || '45'; }
    queueSave('fi');
  };
  $('hotInput').oninput=$('coolInput').oninput=()=>{
    if (!detail || $('hotInput').disabled) return;
    detail.draft.hot=$('hotInput').value.trim();detail.draft.cool=$('coolInput').value.trim();queueSave('fi',430);
  };
  $('srBtn').onclick=()=>{
    if (!detail || $('srBtn').disabled) return;
    const x=detail.draft; x.sr=x.sr==='owned' ? 'off' : 'owned';queueSave('sr');
  };
  $('takeoverBtn').onclick=async()=>{
    const d=detail, g=d && games.get(d.pkg);
    if (!g || pending || $('takeoverBtn').disabled || !eligiblePreset(g)) return;
    await detailPage.close();
    return enqueue('处理原厂配置',()=>changeFactory('prepare'));
  };

  $('importCard').onclick = openImport;
  $('search').oninput = $('showSystem').onchange = () => renderCandidates(true);
  $('btnRefresh').onclick = () => enqueue('刷新', async () => { await refresh(); return '状态已刷新'; });

  function action(id, title, detailText, button, task, final) {
    $(id).onclick = async () => {
      if ($(id).disabled || pending || !await ask(title,detailText,button,final)) return;
      return enqueue(title,task);
    };
  }
  action('btnRestartGc','重启游戏助手','游戏侧栏会暂时关闭，重新进入游戏后请核对侧栏。','重启',async () => {
    await runRaw('restart-gc'); await refreshStatus(); return '已请求停止游戏助手，请重新进入游戏核对侧栏。';
  });
  $('btnReapply').onclick=()=>{if (pending || $('btnReapply').disabled) return;return enqueue('检查配置挂载',confirmCapability);};
  $('btnFactoryPrepare').onclick=()=>{if (pending || $('btnFactoryPrepare').disabled) return;return enqueue('备份原厂配置',()=>changeFactory('prepare'));};
  $('btnFactoryRestore').onclick=()=>{if (pending || $('btnFactoryRestore').disabled) return;return enqueue('恢复原厂配置',()=>changeFactory('restore'));};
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
  enqueue('读取设备',startup);
})();
