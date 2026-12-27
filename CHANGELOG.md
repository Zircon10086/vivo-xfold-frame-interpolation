# 更新日志

## v3.1.0 · 版本码 31（候选目标，尚未完成验证）

- 公开文档记录 PD2337 的候选方案：首次由 WebUI 双确认后，为三个业务库创建在线快照，再清理 OEM 插帧与普通超分记录；底部「恢复原厂配置」以首次快照为基线，恢复重叠部分并保留可确认归属的模块独有数据。成员/历史所在的 `game_cube.db` 不纳入操作。
- 以上是候选设计，不代表实现、发布 ZIP 或真机测试已完成。快照是 root 私有恢复材料；断电时跨库更新不原子，也不保证跨系统数据库重建可还原。SR 专表、PK 复用、身份/schema/关联冲突应闭锁。
- 外部 `vivo_config.ini` overlay、安装提示和持续待办见[候选说明](docs/releases/v3.1.0.md)。

## v3.0.1 · 版本码 30

- 修复 X Fold3 Pro 上游戏魔盒升级到 1500802 后逐应用配置入口消失的问题。游戏魔盒和 GameWatch 的 APK 版本差异只作提醒，不再因此关闭逐应用配置、导入联动、普通超分或原厂接管，保留 14 列应用名单。
- 界面保留版本数字，安装时和首次进入 WebUI 时记录版本提示。机型、系统、用户、显示芯片与通路、数据库及活动检查仍保留。读不到版本或无法确认空闲时不自动停止游戏助手。
- 游戏魔盒 1500802 和其他版本的 GameWatch 尚未实机验证。接管后请勿切换侧栏「低 / 智能 / 高」刷新率。详见[本版说明](docs/releases/v3.0.1.md)。

## v3.0.0 · 版本码 29

- WebUI 适配折叠屏可用宽度和明暗主题。模块加载时尝试自动校准双库名单。新增 KernelSU Modules 托管的 `updateJson`，供管理器检查后续更新。
- 仅匹配的 X Fold3 Pro（PD2337）开放逐应用配置。可在导入时同时加入游戏魔盒；改动自动保存并回读。仅在已知版本、主用户且确认空闲时，首次打开 WebUI 才尝试停止游戏助手一次，刷新不触发。
- 「提升帧率」总开关可同时暂停、恢复提升和节能。新增「仅节能」及实验档位，可调插帧暂停和恢复温度，不改变整机温控。超级分辨率开关仅管理普通资格。
- 符合条件的原厂插帧预置可在二次确认后备份并接管，涉及该游戏的插帧、已有普通超分和相关规则。移除配置或卸载模块不会自动恢复原厂值。
- **已知问题：接管游戏后，在游戏助手侧栏切换「低 / 智能 / 高」刷新率可能造成严重卡顿。请保持原设置，不要切换。**
- X Fold3 Pro 的 RC6 已通过机主真机测试。正式版新增允许主动导入系统相机等系统应用，尚未实机验收。因系统应用限制，加入游戏魔盒后可能无法使用侧栏；不推荐导入系统相机，可能导致照片质量下降。
- X Fold2 保留单库和专用 XML；X Fold6 仍属实验性适配，未做真机验证。详见[升级与使用说明](docs/releases/v3.0.0.md)。

## v2.0.0 · 2026-12-20

- 同一安装包按机型分派。X Fold3 Pro 已通过 OriginOS 7 真机测试；X Fold2 保留单库和专用资源，本版未做真机回归；X Fold6 仅实验性检测。其他机型不再开放试装。
- 自动检查本机 GameWatch 配置，已有适配沿用原厂路由；需要时生成 10086 只读副本。不强制开启应用的插帧开关。
- X Fold3 Pro 同步游戏魔盒的两张插帧配置表，兼容新必填字段，写入后核验。进入 WebUI 不再自动清理预置；移除预置、批量清理和重置分别二次确认。
- 经典 WebUI 改为双列应用卡，新增弹窗和提示动效。没有适配模式选择和延迟滑块。
- 热安装与开机检查使用固定 4 秒延迟。安装日志提示可能软重启；已有完整声明时不重复挂载或重启框架。
- [安装说明与本版校验值](docs/releases/v2.0.0.md)

## v1.8.1（历史开发版）

- **支持 KernelSU 热安装（hot install）与 late-load**：`customize.sh` 在管理器支持时声明 `MODULE_HOT_INSTALL_REQUEST` 并指定 `MODULE_HOT_RUN_SCRIPT=hotinstall.sh`，安装完成后立即执行一次应用逻辑，无需整机重启
- 新增 `bin/gen-ini.sh`、`bin/apply.sh`：生成声明文件 → bind mount → 重启 config HAL →（延迟）重启 zygote 的流程集中到一处，`service.sh` 与 `hotinstall.sh` 共用
- `service.sh` 精简为「等待 boot_completed → 调用 apply.sh」；late-load 模式下只等 3 秒
- 热安装会在安装完成约 8 秒后软重启 zygote（让 system_server 重新读取 LcmFeature 静态缓存），属于预期行为

## v1.8.0

- **声明文件改为按设备动态生成**：安装时读取设备自身的 `/vendor/etc/vivo_config.ini`，复制进模块目录并追加 `[vivo.hardware.game.memc]` 段；开机时 `service.sh` 再基于系统**当前** ini 现场生成（OTA 后自动跟随），不再随包附带某机型的完整配置
- 移除包内的静态 `system/vendor/etc/vivo_config.ini`（避免把 X Fold2 的配置 magic-mount 到其它机型）
- 机型策略放宽：其他 vivo 设备（装有游戏魔盒）可实验性安装；无 V 芯片的 X Fold 仍拒绝（硬件没有 MEMC 通路）
- `customize.sh` 安装日志会打印生成结果；`vivo-memc.sh reapply-cap` 同样按动态方式生成
- 测试扩到 14 项（含配置生成/去重）

## v1.7.3

- **修复 v1.7.2 发布包缺少 `vivo_config.ini`**：`.gitignore` 里的 `vendor/` 规则误伤了 `module/system/vendor/`，导致该文件从未入库、发布 ZIP 里没有它，安装后报「缺少 …/system/vendor/etc/vivo_config.ini」
- `.gitignore` 的厂商产物规则改为仓库根锚定（`/vendor/` 等）
- `vivo_config.ini` 增加模块根目录副本，`service.sh` / `vivo-memc.sh` 按「模块根 → vendor/ → system/vendor/」顺序查找，兼容 KernelSU 安装时把 `system/vendor` 重排成 `vendor/` 的行为
- `customize.sh` 安装时检查载荷并提示
- CI 增加 `scripts/check-payload.sh`（含 gitignore 命中检查），载荷缺失时拒绝发布

## v1.7.2

- 适配 KernelSU Modules 收录要求：新增 `module.yaml`、商店图标 `assets/icon.png`、商店描述 `docs/store/description.md`
- 发布流程改用 `KernelSU-Modules/tools/actions/module-release`：发布前用官方校验器检查 ZIP，产物按 `{id}-{versionCode}-{version}.zip` 命名
- 仓库启用 release 不可变性（immutable release），之后每个版本都以不可变 release 发布

## v1.7.1

- 机型检测改用官方设备型号（V 编号）优先：`V2266A` / `V2337A` / `V2545A` 允许，`V2436A` / `V2303A` / `V2229A` / `V2178A` 拒绝
- 修正 X Fold5（V2436A）、X Fold3（V2303A）的识别
- 模块描述精简为一句话

## v1.7.0

- **模块 id 改为 `vivo-xfold-frame-interpolation`**（开发期不保留旧 id；日志、备份目录、WebUI 路径同步更新）
- 新增 `customize.sh`：安装时按机型与影像芯片检测
  - X Fold2：通过（唯一已验证）
  - X Fold3 Pro / X Fold6：警告后继续（带 V3 / V3+，理论支持）
  - 无 V 芯片的 X Fold（Fold5 / Fold3 / Fold+ / Fold）：中止安装
  - 非 X Fold 机型、未知折叠机型：中止安装
  - 调试逃生门：`/data/local/tmp/vivo-xfold-force`
- README / 兼容性文档补充历代 X Fold 的芯片对照表与拦截理由

## v1.6.0

- 开源整理：仓库结构重排（`module/`、`docs/`、`scripts/`、`legacy/`），补 README、安装/使用/原理/兼容性/FAQ 文档，协议改为 AGPL-3.0
- 项目更名 `vivo-xfold-frame-interpolation`，明确只面向 vivo X Fold 系列，并注明仅 X Fold2 实测
- WebUI：新增面板/对话框/卡片入场动效
- WebUI：修复导入应用界面按返回键直接退出模块的问题（现在返回主页面）
- WebUI：移除每张应用卡片底部的重复提示
- 后端：导入时写齐三档所需的全部行（含 `optimize_power_v3_60_30_60`）

## v1.5.0

- 找到「优化功耗」第三档不显示的原因：缺少 `optimize_power_v3_60_30_60` 行
- 面板现在同时提供 关闭 / 提升帧率(60→120) / 优化功耗(30→60)
- 移除「自适应」档（`support_sdk=1` 时不按预期工作）
- 移除「省电插帧」开关与「视效增强」标签
- 界面精简为「导入应用 + 管理当前应用」

## v1.4.0

- 切档自动重启游戏助手
- 修复移除后导入面板状态不刷新、应用名显示为包名
- 导入面板默认隐藏系统应用
- 新增「恢复游戏魔盒初始设置」
- 档位选择改为页内分段按钮（修复原生 select 弹层错位）

## v1.3.0

- WebUI 改为导入式（导入任意已安装应用）
- 进入页面自动清理未安装的预置游戏行
- 所有写操作异步串行执行，不再阻塞界面
- 写库不再强停游戏助手（`sqlite3 .timeout`）

## v1.2.0

- 首个可用的 KernelSU WebUI（状态 + 预置游戏列表 + 档位/开关）
- 修复：模块文件 SELinux 上下文、脚本 CRLF

## v1.1.0

- 改为开机后 bind mount `vivo_config.ini` + 重启 HAL/zygote
- `game_dimen` 的 `game_index` 统一改为 9，修掉「生效但 depress 被归零」

## v1.0.0

- 首次打通 60→120 插帧
