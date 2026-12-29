# vivo X Fold 统一模块 · v3.1.2

**v3.1.2 / Code 33 已在国内版 X Fold3 Pro（PD2337）上实测正常。** 系统 17.3.10.0、游戏魔盒 1500802、GameWatch 250008。安装器继续识别旧版游戏魔盒 1500702。修复 OTA 后导入误报冲突、原厂差分恢复、重复启用、框架激活和主用户保护。

[下载 v3.1.2 安装包](https://github.com/Zircon10086/vivo-xfold-frame-interpolation/releases/download/v3.1.2/vivo-xfold-frame-interpolation-33-v3.1.2.zip) · [版本说明与校验值](docs/releases/v3.1.2.md) · [安装与升级](docs/install.md) · [兼容性](docs/compatibility.md) · [使用指南](docs/usage.md)

可直接覆盖安装，无需清空游戏魔盒。**新增声明或手动重试激活时可能软重启，请先保存工作并退出游戏。** 原厂批量配置管理仅限匹配的 PD2337，普通升级不必启用。X Fold2 沿用单库，X Fold6 仍为实验性适配。

> [!CAUTION]
> **本项目采用 GNU AGPL-3.0 协议开源：任何二次分发、修改部署（含提供在线/网络服务）或引用本项目代码的程序，均必须同样以 AGPL-3.0 协议开放完整源代码，严禁闭源商用。否则授权自动终止，将直接构成未经许可的著作权侵权！**

为 vivo X Fold2 和 X Fold3 Pro 的游戏侧栏补充插帧选项。通过 KernelSU 模块管理应用名单，进入游戏后再选择原始帧率、提升帧率（默认 60 → 120）或优化功耗（30 → 60）。不需要 LSPosed，也不会强制开启所有应用的插帧。

## 历史记录 · v2.0.0（以下不作为当前安装说明）

**2026-12-20：X Fold3 Pro 首包《绝区零》实测正常，四秒版已通过用户复测并[正式发布至 GitHub](https://github.com/Zircon10086/vivo-xfold-frame-interpolation/releases/tag/v2.0.0)。** 模块 ID `vivo-xfold-frame-interpolation`，两包均为 `v2.0.0` / Code `22`，仅 `dist/retest/` 的四秒版为正式附件。详见 [GitHub 发布记录](GITHUB-PLAN-v2.0.0.md)。

| 成品 | 核验值 |
|---|---|
| [GitHub 正式包 · dist/retest](dist/retest/vivo-xfold-frame-interpolation-22-v2.0.0.zip) | 45,450 字节，20 个条目，SHA-256 `1fc90e9a802465e76ab9256c27a9283088001c2a447ebaef3017ae2e1c076cf5` |
| [已验收首包 · dist](dist/vivo-xfold-frame-interpolation-22-v2.0.0.zip) | 47,659 字节，20 个条目，SHA-256 `0ef8b746af4fbbb9a686c7896c2dda386cafd2376d079ee8a158e11e64154792` |
| 自编译 `bin/gw-config.dex` | 10,300 字节，SHA-256 `0d2094aaccaddf9ac12ca8cab1f0f388d548af10fb23b24d95cfee4d6eaee163` |

安装界面与模块日志同时提示可能软重启。开机完成后固定等待 4 秒再检查，热安装仅在新增声明并完成 HAL 准备后，后台延迟 4 秒请求框架重载。**不是从点击安装起 4 秒必重启。** 手动「重新应用能力」沿用首包的即时复查路径；声明齐全则不重挂、不重启 HAL 或 zygote。旧延迟设置不再读取。没有 Android 原生 Toast、倒计时回调、待重试标记或新增重启条件。

WebUI 保留深色橙色布局，弹窗浮现、背景渐暗，页面 Toast 上浮后向下淡出。管理列表每行两项，只显示应用名、包名和移除按钮，导入列表仍为单列。预置移除、批量清理和数据重置仍分别二次确认。「重启游戏助手」只改文案，命令仍然只停止游戏魔盒，系统在下次启动游戏时拉起助手。实验性原生提示包已归档，不用于安装或发布。

### v2 的变化

原先每次加载后要手动试用 6227。现在模块在设备本地读取 GameWatch 内置资源、应用缓存、共享文件和 provider 副本，按版本选择基础配置。默认 **自动适配**：已有机型路由则沿用；缺少时只给当前机型补 Nova 路由，生成版本 `10086` 的临时只读挂载。无需先导入应用才启动适配，也不写入应用的实际开启档位。安装包不携带任何完整的 GameWatch 配置 ZIP。`10086` 是配置版本，**不是**应用版本或模块版本码。若原配置版本已达到或超过 10086、来源冲突、格式未知或目标被其他挂载占用，模块不会强行替换。

| 机型 | 路径与当前证据 |
|---|---|
| X Fold2 · PD2266 | 旧单库逻辑，保留原 XML。原厂已有适配时无需 10086。v2 做过模拟安装和数据库回归，未实机复测。 |
| X Fold3 Pro · PD2337 | 双库。v1.9.7 相机双档、v2 首包《绝区零》和最终四秒版均有用户实测；已核对 10086 只读挂载与 GameWatch 进程监听。 |
| X Fold6 · PD2545 + V2545A | 实验性；必须同时匹配型号组合，且检测到允许的显示 IC 及外置显示通路才启用写入。缺少 Fold6 本机样本，不能承诺可用。仅 PD2507 不放行。 |

GameWatch 固定自动适配，不再提供模式选择；忽略旧的 `off` / `pin` 偏好，不改写旧文件。保留监听诊断及卸载时恢复本模块挂载的能力。只读挂载不代表实测有效，仍应结合进程监听和游戏画面判断。

### 覆盖安装与验收（由用户执行）

1. 备份需要保留的配置、退出游戏和相机，用 KernelSU 覆盖安装同 ID 的 ZIP。无需先删除 6227、移除相机或清库。声明已就绪时跳过 HAL 和框架重启；若声明缺失，补齐后可能软重启一次。新挂载生效时会单独重载 GameWatch，当前游戏可能中断。
2. 核对安装日志警告、名单和双列布局，确认不显示延迟滑块与 GameWatch 模式卡。等 GameWatch 初始化后刷新，检查监听是否已注册。若失败，请保留错误原文和 `/data/local/tmp/vivo-xfold-fi.log` 对应时间段，勿反复重载或清库。
3. 保留原导入项，在目标应用前台手动比较关闭、节能稳帧、极致帧率。电脑可运行 `python -X utf8 -B scripts/observe_game.py com.android.camera --seconds 45`；再用实际 60 帧游戏的包名对照。脚本只读，不启动应用。区别目标 PID、请求、监听和用户观察值；仅有 120 Hz 不能证明实际插帧帧数。
4. 退出游戏后点「重启游戏助手」，确认不主动打开游戏魔盒；下次进入游戏验证侧栏。回退到同版本首包可用上表中的对照包；要彻底移除模块覆盖应核对卸载恢复结果，不要用清库代替。临时 KernelSU 整机重启后需按原方式重新加载。

### 验证记录

- 四秒复测包：52 项 Python 测试全通过，Node 语法和 WebUI 桥接模拟通过。两次本地构建及仅用拟公开 30 个文件的干净复建逐字节相同；干净目录 51 项通过，1 项需要私有原始配置的差分测试按预期跳过。
- 成品 14 个脚本已通过 Android 原生 `sh -n` 与 ZIP 权限检查。比对首包，机型资源和数据库后端、GameWatch DEX、助手停止命令和手动重载逻辑一致。安装告警、四秒等待、缺失/已有声明、重复加载、PID 变更及卸载恢复已用替身测试，不在真机触发服务重启。
- Windows WebView2 加载 ZIP 内的 WebUI 和模拟名单，320 / 360 / 393 / 720 / 884 CSS 像素均为两列，无横向溢出。检查了遮罩、弹窗、Toast 入场动画及模拟计时器离场状态。随后用户确认真机复测通过；GitHub Actions 预检、正式发布和匿名下载比对全部通过。

### 构建命令（开发目录）

使用 JDK 21、Android SDK Build Tools 36.0.0、平台 android-37.2、Python 3、Node、Bash、SQLite CLI；其他主机显式设置 `JAVA_HOME` 和 `ANDROID_SDK_ROOT`，必要时设置 `XFOLD_PLATFORM` 指向实际已安装的平台。脚本沿用旧名称，但生成的是三机型统一包。只打包 `module/` 会漏掉 DEX。

```powershell
python -X utf8 -B -m unittest discover -s tests -p 'test_*.py' -v
node --check module/webroot/app.js
node tests/webui.cjs
python -X utf8 -B scripts/build_pd2337.py
```

---

## 历史记录 · v1.9.7（以下仅描述各历史构建）

历史包：`dist/vivo-xfold-frame-interpolation-v1.9.7.zip`，Code 21，21 项，2,695,566 字节，SHA-256 `e3492db2c0a93b454b128495b230981159260e05321fc35d6026e3e032f03ea5`。之后用户已安装并确认相机两档生效。下列步骤为当时的开发记录，并非 v2 操作步骤。

## 本轮改动

- 恢复 v1.9.5 之前的经典深色橙色单列布局。样式表的前 9,880 字节与 v1.9.5 原包完全一致；增加统一版控件的隐藏和弹框兼容规则。保留 v1.9.6 的机型分派、导入回读、预置管理、二次确认、监听诊断、手动试用和撤销。
- PD2337 上，系统 Toybox 的文件 bind 成功，随后 `mount -o remount,bind,ro,nosuid,nodev <源> <目标>` 却报目标 `not in /proc/mounts`，真实挂载仍为 rw。v1.9.6 日志在 19:19:00、19:19:33、19:23:59 三次记录撤销，底层配置都是 `773509bc…`。新版固定使用 KSU BusyBox 执行 remount，并分别校验挂载对象、ro/nosuid/nodev 和内容哈希。失败时记录具体原因并尝试解除本模块挂载；验证通过才重启 GameWatch。试用/撤销会中断 GameWatch，不会请求重启 zygote。
- 热安装、加载和手动入口在 init 挂载视图中串行检查实际声明。`[vivo.hardware.game.memc]` 唯一且 `version=nova` 和 `sdk_version=nova` 均在该段内时，记录 `declaration=ready; skip bind, HAL and zygote`，不卸载、不重挂、不重启，Pro 仍同步名单。未声明才新增并请求重载；检测到重复、其他声明、不可读或不完整时保留原状，不盲目重启。延迟期间若 system_server 已换 PID，也不再补一次软重启。整机重启后临时挂载消失，若系统再次缺少声明，仍会进入首次补齐流程。

## 下一轮验收

1. 已实装 v1.9.6 的 PD2337 当前声明实测为 ready。保存工作后直接覆盖安装 v1.9.7，无需移除相机、清空游戏魔盒或手动重载。检查经典 UI、安装日志和系统是否保持运行；若刚做过整机重启或声明确实缺失，则可能需要一次框架软重启。
2. 退出相机/游戏，点「临时试用 6227」。等待几秒再刷新，分别核对「6227 已临时挂载」与「监听已注册」。如果失败，请保留完整原文；不要清库。挂载成功只证明配置视图，不证明服务采用或硬件已插帧。
3. 应用保持前台，手动选择提升帧率；可用 `python -X utf8 -B scripts/observe_game.py com.android.camera --seconds 45`，用实际游戏包名作第二组对照。测试结束及时撤销试用。

本轮 33 项测试、WebUI 模拟、包内 14 个 Android 原生脚本语法、两次一致构建通过。手机上使用不向全局传播的私有挂载命名空间和模块文件作测试目标，两种 shell 均验证新函数能挂载、读回并在故意提供错误哈希时恢复。未在真实 GameWatch 路径启用试用，未验证系统实际采用、硬件 60→120 或真机 WebView 显示。此前版本说明如下，重启及界面行为以上文为准。

---

## 历史记录 · v1.9.6

历史包：`dist/vivo-xfold-frame-interpolation-v1.9.6.zip`（Code 20，21 项，2,693,455 字节）。SHA-256 `9f248525989c92d96d368a0ffd5e855f419d8e08f434303b630ccbd074e541e9`。一个模块 ID `vivo-xfold-frame-interpolation`，沿用旧版，覆盖安装，非两个模块。开发在 vendor 中进行，未推送或公开发布。

## 当前适配与使用

- 严格根据 `ro.vivo.product.model`，仅支持国内版 PD2266 和 PD2337。Android、ROM、GameCube、GameWatch 的版本只作为兼容性提示，不限制安装。安装输出和 `/data/local/tmp/vivo-xfold-fi.log` 记录实际版本与警告。`matched` 仅表示组件匹配取样，不等于插帧成功。缺依赖或表结构不兼容时，受影响功能会报错。
- X Fold2：`module/profiles/pd2266-db.sh` 复用 v1.9.2 的单库 `game_dimen` 档位，默认 index 9、SDK 0、60→120 和省电 30→60。旧 XML 仅在该机型安装时复制到原来的模块位置。不会调用双库同步或 GameWatch 试用。
- X Fold3 Pro：`module/profiles/pd2337-db.sh` 双库同步；`module/bin/gw-config.sh` 仅手动试用 6227，仍按 APK 内 6226 原始资源、缓存、云配置和挂载目标的实际指纹检查，避免改写未知厂商配置。不会因 APK 版本码变化单独禁止试用。挂载只读，支持撤销；关闭模块不会立即解除已有挂载，请先撤销。未验证内容包括真机挂载可见性、GameWatch 是否采纳、新监听器与硬件输出。
- 默认不清理。数据管理可显式清理未安装的预置插帧项；已安装的预置项可逐个移除。删除预置项前对相关 SQLite 库执行 `.backup` 和 `quick_check`，备份在 `/data/adb/vivo-xfold-fi-pd2266/backups/` 或 `/data/adb/vivo-xfold-fi-pd2337/backups/`，没有一键还原。清理目标限定为插帧白名单和对应专表，不删除游戏魔盒成员、超分或光效。没有模块登记的旧配置可能归在预置项下。仅管理主用户。
- 「清空游戏魔盒全部数据」是独立高风险操作：两次确认后才执行，主用户魔盒成员、已导入配置、悬浮窗及其他设置均会丢失，不是单独移除相机。数据库备份不是完整应用备份。该功能和预置清理均未在用户设备上执行。
- 后续待办：将插帧声明与游戏魔盒成员（含系统应用）合并为一次勾选/取消，保留手动选择是否实际开启插帧。本版仍是独立名单，移除插帧配置不等于移除游戏助手。

## PD2337 旧版故障与验证顺序

2026-12-19 设备实装 v1.9.5-pd2337.1，17:46:28 自动同步 `frame_sync=verified count=1`。相机双库档位正常且已显示，之后手动同步和 6227 都误报忙。系统 sh 给 `exec 8>`、`exec 9>` 打开的描述符设置了 close-on-exec，子进程 `flock -n 8/9` 均报 Bad file descriptor；BusyBox sh 对照通过。v1.9.6 使用 `take_lock ... <&8` 或 `<&9`，子进程仅锁 fd 0，父进程持有原描述符。在两种 shell、两个锁上分别验证持有期间第二次获取失败、关闭后重新获取成功。无需删除空锁文件。

1. 保存应用工作后通过 KernelSU 覆盖安装。热安装会重启配置 HAL，约 8 秒后软重启 Android 框架，当前应用会中断。不要先卸载、重置或清库。临时 KernelSU 不要为测试随意整机重启。
2. X Fold3 Pro 先在 WebUI 导入应用，双库校准会随导入和内部启动流程自动执行，已有相机无需重导。确认校验通过且「超级帧率」仍有相机。退出游戏，再点「临时试用 6227」，会重启 GameWatch。刷新查看挂载状态和监听状态。若仍未注册，保留错误原文，先撤销试用，不要反复重载系统。
3. 让目标应用保持前台，从游戏侧栏选择档位。电脑在本目录执行 `python -X utf8 -B scripts/observe_game.py com.android.camera --seconds 45`，或换为真实游戏包名。脚本只读取，不启动应用。`same PID & open=yes` 表示五段式请求指向当前应用；`GW observer=yes` 表示 GameWatch 自己监听该键，不是仅有 system_server。后台关闭值、节点值、120 Hz 不能证明或否定真实画面插帧。最终用原生 60 帧游戏固定场景做关闭/提升对照，必要时高速拍摄。
4. 测试后点「撤销试用」并刷新。若卸载挂载失败，保存工作后再考虑整机重启，临时 root 会丢失。

## 构建和测试

在此目录执行 `python -X utf8 -B -m unittest discover -s tests -p 'test_*.py' -v`、`node tests/webui.cjs`、`node --check module/webroot/app.js`、`python -X utf8 -B scripts/build_pd2337.py`。构建脚本沿用历史文件名，现在生成统一 ZIP。27 项测试和模拟桥接通过；ZIP 中 14 个脚本通过手机原生语法检查；两次构建哈希相同。模拟安装已验证未知组件版本放行、机型分派和错误机型拒绝。未安装 v1.9.6，未做真实 KSU WebView 视觉验收。

---

## 历史记录 · v1.9.5-pd2337.1（以下仅适用于该历史构建，当时的操作限制已被上文替代）

仅限 PD2337 / PD2337B_A_17.3.9.2.W10.V000L1 / SDK 37 / GameCube 1500702。试验包版本码 19，沿用 `vivo-xfold-frame-interpolation` 模块 ID，安装会替换旧版，不可并装；不会自动试用 GameWatch。未在手机安装、未发布、未确认硬件插帧。

## 文件边界

- `profiles/xfold2/`：从 v1.9.2 ZIP 提取并逐文件校验的独立历史基线，不进入试验包。此处是保留原逻辑的参考，不是本次发布物。
- `module/`：PD2337 后端、安装器、能力声明、WebUI；`profiles/pd2337.sh` 控制适配范围，`profiles/pd2337-db.sh` 独立处理双库。没有旧机型分支或机型未知时的回退。
- `fixtures/`：从当前系统读取的两个 CREATE TABLE 语句（无应用数据）及原始 GameWatch 6226 配置。原始配置不进入试验包。
- `scripts/build_pd2337.py`：使用已有格式处理器生成 6227，白名单组包。开发目录不是发布仓库，禁止把样本或测试目录直接提交到发布仓库。
- `dist/vivo-xfold-frame-interpolation-v1.9.5-pd2337.1.zip`：18 项，2,684,034 字节，SHA-256 `7b6f30cd19cd92ef596c159b5d406ebe39efb370f13514f1a09d153611b80d44`。仅作本机验证，不作公开发行。

## 首次验收顺序

1. 保存当前工作，备份游戏魔盒的应用设置和导入项。热安装沿用原来的能力声明流程：挂载基于设备配置生成的副本，重启 configstore HAL，约 8 秒后请求重启 zygote，中断当前应用。不是整机重启。若管理器不支持热安装，以其提示为准。
2. A 阶段：保持 GameWatch 原配置。进入游戏魔盒 → 超级帧率，确认已建库，再到模块 WebUI 明确导入应用。双库校准由导入和内部启动流程自动完成。本机旧相机五行是兼容迁移项；若没有应用，不代表导入成功。停止游戏助手后需手动重新打开游戏魔盒。确认超级帧率出现目标应用；超级分辨率不是本轮目标。
3. 对原生 60 帧游戏做基线：关 / 提升帧率，在相同场景与温度下记录游戏 PID、请求值、屏幕刷新率和实际画面。相机只用来验证名单。A 阶段不通过不要继续 B。
4. B 阶段：从模块 WebUI 选择「试用 6227」并确认。只允许 GameWatch 250008、目标 APK/6226 应用副本、1969 provider 和共享配置的已知哈希。仅临时只读挂载，重启 GameWatch，可能中断游戏。脚本校验新 PID 对应的文件视图，不代表服务已经解析或采用。稍候刷新状态，核实 GameWatch 自身注册插帧监听，而非只有 system_server。对照 A 阶段再测。若未注册，不要把挂载成功当作插帧成功。
5. 验收重点：目标游戏前台，`gamecube_frame_interpolation` 的 PID、档位与实际场景一致；记录 `gamecube_memc_effective`、`dumpsys display` 和独立画面证据。MEMC 节点为 1、屏幕 120 Hz 或菜单存在均不能单独证明输出 120 个不同画面。推荐固定运动镜头并用高速拍摄比较。

## 退出与恢复范围

- 优先点「撤销试用」，确认显示原配置且 GameWatch 新进程可见原文件。只卸载与本模块源文件同 inode 的单层挂载；若撤销失败，保存工作后整机重启。当前设备使用临时 KernelSU，整机重启后需自行恢复临时环境。试用不在下次开机自动恢复。
- 撤销试用不删除游戏魔盒记录，也不撤销 Nova 声明。需要移除应用时在卸载之前从 WebUI 逐个移除；这会移除对应导入行，包括已迁移的旧相机配置。要恢复之前设置，应使用安装前备份。禁用模块后整机重启解除临时声明挂载。不要用清空游戏魔盒数据来排障。
- 仅升级更改的文件未必即时反映在已运行进程中。挂载期间原路径可能暂时无法接收厂商写入，测试后及时撤销。私有目录 `/data/adb/vivo-xfold-fi-pd2337` 留存导入登记和试用副本，不会自动删除用户数据。登记与 SQLite 不是同一事务；存储异常时若出现登记失败，请先核对两库，勿重复覆盖。两库 WAL 模式的事务可处理语句失败，不保证突发断电时跨库原子性。

## 开发与测试

在本目录运行（Python 3、Git Bash、SQLite CLI、Node；测试默认识别本机 Android SDK 内的 sqlite3.exe）：

```powershell
python -X utf8 -B -m unittest discover -s tests -p 'test_*.py' -v
node tests/webui.cjs
node --check module/webroot/app.js
python -X utf8 -B scripts/build_pd2337.py
```

构建程序只接受取样的 6226 原包；仅新增 PD2337 的 Nova 条目，提升 ZIP comment 至 6227，校验 22 条 entry 的顺序、extra、未改动条目内容和 CRC。相同文件名有不同内容时拒绝覆盖，请同步递增构建版本与模块元信息。

本轮已核实：手机上的只读机型识别、原配置指纹、旧相机候选、空表拦截；手机原生 shell 语法及 SQLite 纯内存写入；Windows SQLite 事务、故障注入和 WebUI 桥接模拟。挂载、重启、读写真实游戏数据库、系统页面显示、GameWatch 采用和硬件输出仍需实际安装后验证。
