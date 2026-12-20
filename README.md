# vivo X Fold 游戏插帧

[![Release](https://img.shields.io/github/v/release/Zircon10086/vivo-xfold-frame-interpolation?label=release)](https://github.com/Zircon10086/vivo-xfold-frame-interpolation/releases)
[![License](https://img.shields.io/github/license/Zircon10086/vivo-xfold-frame-interpolation?label=license)](LICENSE)
[![Build](https://github.com/Zircon10086/vivo-xfold-frame-interpolation/actions/workflows/release.yml/badge.svg)](https://github.com/Zircon10086/vivo-xfold-frame-interpolation/actions/workflows/release.yml)

为 vivo X Fold2 和 X Fold3 Pro 的游戏侧栏补充插帧选项。通过 KernelSU 模块管理应用名单，进入游戏后再选择原始帧率、提升帧率（60 → 120）或优化功耗（30 → 60）。不需要 LSPosed，也不会强制开启所有应用的插帧。

**[下载正式安装包](https://github.com/Zircon10086/vivo-xfold-frame-interpolation/releases/latest) · [v2.0.0 更新说明和 SHA-256](docs/releases/v2.0.0.md) · [安装](docs/install.md) · [使用](docs/usage.md) · [常见问题](docs/faq.md)**

## 兼容性

| 机型 | 识别条件 | 验证情况 |
|---|---|---|
| X Fold3 Pro | PD2337 | **v2.0.0 真机通过**。基于 OriginOS7 / 17.3.9.2 开发并测试 |
| X Fold2 | PD2266 | 沿用单库和专用 XML。OriginOS 6 旧版有真机记录；v2 通过离线回归，未在这款手机上复测。 |
| X Fold6 | PD2545 且型号为 V2545A | **实验性**。启动后还需通过显示芯片检查，尚无真机验证。 |

其他机型不开放安装。系统和组件版本不同会收到兼容性提示，放行安装不代表适配一定成功。
具体版本与识别规则见[兼容表](docs/compatibility.md)。

## 第一次使用

1. 保存工作，尽量关闭后台APP。用支持 WebUI 的 KernelSU 管理器（例如 SuKiSU Nova）安装 Release 附件中带版本码的 ZIP，**不要选 Source code**。相同模块 ID 可直接覆盖，不需要清库。
2. 支持热安装的管理器会请求立即加载，否则按管理器提示操作。只有在补齐缺失的能力声明后才可能软重启 Android，当前应用会中断。已有完整声明时跳过这一步。
3. 先打开游戏魔盒，进入「超级帧率」完成初始化。回到模块 WebUI，点「导入应用」，按名称或包名选择游戏。
4. 确认游戏也已加入游戏魔盒。进入游戏，打开侧栏 → 游戏工具 → **游戏插帧**，选择档位。不同系统可能显示「极致帧率」或「节能稳帧」。

如果入口没出现，先看 WebUI 的声明、监听和插帧表状态。双库机型可以「同步名单」。若助手仍使用旧名单，点「重启游戏助手」再进游戏；系统会在进入游戏时重新拉起助手。**不建议使用「恢复游戏魔盒初始设置」排查普通问题**，它会清空游戏魔盒的全部数据。

## v2 changelog

- 一个模块按机型选择不同的数据库后端。X Fold3 Pro 同时更新功能表和插帧专表，校验失败时回滚。
- 自动使用本机的 GameWatch 配置。已有机型路由就沿用；缺少时才尝试生成版本为 `10086` 的只读副本。安装包不含完整的厂商 GameWatch 配置包。
- 管理页使用双列应用卡，导入面板保留搜索和系统应用筛选。预置清理由用户发起，打开页面不会自动删除记录。
- 开机完成后等待 4 秒检查声明；热装时只有新增声明后才会安排 4 秒延迟重载。不是点击安装后必定重启。

[工作原理](docs/how-it-works.md) · [热安装验证](docs/testing-hotinstall.md) · [历史分析记录](docs/analysis/README.md) · [更新日志](CHANGELOG.md) · [后续计划](docs/backlog.md)

## 从源码构建

需要 JDK 21、Android SDK Build Tools 36.0.0、平台 `android-37.2`、Python 3.10+。将 `JAVA_HOME` 和 `ANDROID_SDK_ROOT` 指向本机工具链。回归测试另需 Bash、SQLite CLI 和 Node.js。

```sh
python3 -B -m unittest discover -s tests -p 'test_*.py'
node --check module/webroot/app.js
node tests/webui.cjs
python3 -B scripts/build_pd2337.py
bash scripts/check-payload.sh dist/retest/vivo-xfold-frame-interpolation-22-v2.0.0.zip
```

脚本名称沿用早期机型代号，产物是统一安装包。构建器会编译 [GwConfig.java](helper/GwConfig.java) 并打包 DEX，**不能直接压缩 `module/`**。公开测试使用空表结构和合成配置；缺少本机私有样本时，一项差分测试会跳过。不同 Python 压缩库可能产生不同的 ZIP 字节；[发布流程](.github/workflows/release.yml) 对照实测包的 SHA-256 校验，预检不发布。

## 许可

[AGPL-3.0](LICENSE)。本项目为第三方非官方项目，与 vivo 无关联。vivo、X Fold、OriginOS 等商标归各自权利人所有。
