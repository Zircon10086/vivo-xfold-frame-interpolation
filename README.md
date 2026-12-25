# vivo X Fold 游戏插帧

[![Release](https://img.shields.io/github/v/release/Zircon10086/vivo-xfold-frame-interpolation?label=release)](https://github.com/Zircon10086/vivo-xfold-frame-interpolation/releases)
[![License](https://img.shields.io/github/license/Zircon10086/vivo-xfold-frame-interpolation?label=license)](LICENSE)
[![Build](https://github.com/Zircon10086/vivo-xfold-frame-interpolation/actions/workflows/release.yml/badge.svg)](https://github.com/Zircon10086/vivo-xfold-frame-interpolation/actions/workflows/release.yml)

> [!CAUTION]
> **本项目采用 GNU AGPL-3.0 协议开源：任何二次分发、修改部署（含提供在线/网络服务）或引用本项目代码的程序，均必须同样以 AGPL-3.0 协议开放完整源代码，严禁闭源商用。否则授权自动终止，将直接构成未经许可的著作权侵权！**

为 vivo X Fold2 和 X Fold3 Pro 的游戏侧栏补充插帧选项。通过 KernelSU 模块管理应用名单，进入游戏后再选择原始帧率、提升帧率（默认 60 → 120）或优化功耗（30 → 60）。不需要 LSPosed，也不会强制开启所有应用的插帧。

**[下载正式安装包](https://github.com/Zircon10086/vivo-xfold-frame-interpolation/releases/latest) · [v3.0.1 更新说明](docs/releases/v3.0.1.md) · [安装](docs/install.md) · [使用](docs/usage.md) · [常见问题](docs/faq.md)**

## 兼容性

| 机型 | 识别条件 | 验证情况 |
|---|---|---|
| X Fold3 Pro | PD2337 | v3.0.0 RC6 已在 OriginOS7 / 17.3.9.2 通过机主真机测试。v3.0.1 尚未实机验收。 |
| X Fold2 | PD2266 | 沿用单库和专用 XML。OriginOS 6 旧版有真机记录；v3 未在这款手机上复测。 |
| X Fold6 | PD2545 且型号为 V2545A | **实验性**。启动后还需通过显示芯片检查，尚无真机验证。 |

其他机型不开放安装。**v3.0.1 修复了游戏魔盒升级到 1500802 后「配置」入口消失的问题。** 游戏魔盒和 GameWatch 的 APK 版本差异只作提醒，不再单凭版本号关闭逐应用功能。游戏魔盒 1500802 和其他版本的 GameWatch 尚未实机验证。
具体版本与识别规则见[兼容表](docs/compatibility.md)。

## 第一次使用

1. 保存工作，尽量关闭后台APP。用支持 WebUI 的 KernelSU 管理器（例如 SuKiSU Nova）安装 Release 附件中带版本码的 ZIP，**不要选 Source code**。相同模块 ID 可直接覆盖，不需要清库。
2. 支持热安装的管理器会请求立即加载，否则按管理器提示操作。只有在补齐缺失的能力声明后才可能软重启 Android，当前应用会中断。已有完整声明时跳过这一步。
3. 先打开游戏魔盒，进入「超级帧率」完成初始化。回到模块 WebUI，点「导入应用」，按名称或包名选择游戏。若显示「同时加入游戏魔盒」，可保留默认勾选。已有插帧配置的游戏不必重复导入。
4. 确认游戏也已加入游戏魔盒。进入游戏，打开侧栏 → 游戏工具 → **游戏插帧**，选择档位。不同系统可能显示「极致帧率」或「节能稳帧」。

如果入口没出现，先看 WebUI 的声明、监听和插帧表状态。双库机型会在模块加载时尝试自动校准名单。若助手仍使用旧名单，退出游戏，点「重启游戏助手」再进游戏；系统会在进入游戏时重新拉起助手。**不建议使用「恢复游戏魔盒初始设置」排查普通问题**，它会清空游戏魔盒的全部数据。

## v3 changelog

从 v2.0.0 或 v3.0.0 可直接覆盖升级。WebUI 根据折叠屏可用宽度切换单列、双列，并跟随管理器的明暗主题。支持 `updateJson` 的管理器可通过 [KernelSU Modules](https://modules.kernelsu.org/api/v1/modules/vivo-xfold-frame-interpolation/update.json) 检查后续更新。

**以下功能仅限[匹配的 X Fold3 Pro（PD2337）](docs/compatibility.md)**：

- 「提升帧率」是该应用的插帧总开关。关闭会同时暂停提升和节能，重开恢复原档位、节能选项和温控策略。只想省电可选「仅节能」。
- 可选原厂、适当放宽或自定义插帧暂停与恢复温度，不改变整机温控。「超级分辨率」独立管理普通超分资格，画质档位仍在游戏侧栏选择。
- 导入时可联动加入游戏魔盒。点应用卡片的「配置」修改设置，页面会自动保存并回读；等提示「已保存」再进游戏。
- 每次打开 WebUI，仅在已核实的 ROM、SDK 37、NT72327 显示芯片和主用户下，确认空闲才尝试停止游戏助手一次。读不到版本、活动不明或手动刷新时不会自动停止。
- 符合条件的原厂预置需二次确认才会备份并接管。接管会替换该游戏的原厂插帧和已有的普通超分规则及关联，**没有恢复按钮，移除配置或卸载模块也不会自动恢复原厂值**。详见[使用指南](docs/usage.md)。

**已知问题：接管游戏后，在游戏助手侧栏切换「低 / 智能 / 高」刷新率可能造成严重卡顿。请保持原设置，不要切换。**

正式版允许主动导入系统相机等系统应用，此项尚未实机验收。因系统应用限制，加入游戏魔盒后可能无法使用侧栏；不推荐导入系统相机，可能导致照片质量下降。

## v2 changelog

- 一个模块按机型选择不同的数据库后端。X Fold3 Pro 同时更新功能表和插帧专表，校验失败时回滚。
- 自动使用本机的 GameWatch 配置。已有机型路由就沿用；缺少时才尝试生成版本为 `10086` 的只读副本。安装包不含完整的厂商 GameWatch 配置包。
- 管理页使用双列应用卡，导入面板保留搜索和系统应用筛选。预置清理由用户发起，打开页面不会自动删除记录。
- 开机完成后等待 4 秒检查声明；热装时只有新增声明后才会安排 4 秒延迟重载。不是点击安装后必定重启。

[工作原理](docs/how-it-works.md) · [热安装验证](docs/testing-hotinstall.md) · [历史分析记录](docs/analysis/README.md) · [更新日志](CHANGELOG.md) · [后续计划](docs/backlog.md)

## 从源码构建

构建需要 JDK 21、Android SDK Build Tools 36.0.0、平台 `android-37.2`、Python 3.10+。将 `JAVA_HOME` 和 `ANDROID_SDK_ROOT` 指向本机工具链。运行完整回归测试需 Python 3.11+（建议 3.12+），且内置 SQLite 支持 `sqlite3.Connection.serialize()`，另需 Bash、SQLite CLI 和 Node.js。

```sh
python3 -B -m unittest discover -s tests -p 'test_*.py'
node --check module/webroot/app.js
node tests/webui.cjs
node tests/motion.cjs
python3 -B scripts/build_pd2337.py
bash scripts/check-payload.sh dist/v3/vivo-xfold-frame-interpolation-30-v3.0.1.zip
```

脚本名称沿用早期机型代号，产物是统一安装包。构建器会编译 [GwConfig.java](helper/GwConfig.java) 并打包 DEX，**不能直接压缩 `module/`**。公开测试使用空表结构和合成配置。不同 Python 压缩库可能产生不同的 ZIP 字节；[发布流程](.github/workflows/release.yml) 会核对安装包的 SHA-256，预检不发布。

## 许可

[AGPL-3.0](LICENSE)。本项目为第三方非官方项目，与 vivo 无关联。vivo、X Fold、OriginOS 等商标归各自权利人所有。
