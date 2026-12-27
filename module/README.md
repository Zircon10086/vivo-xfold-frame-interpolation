# 模块源码

这里不是可以直接压缩安装的目录。请在仓库根目录按[构建说明](../README.md#从源码构建)运行构建器，生成包含 `bin/gw-config.dex` 的 ZIP。不要直接把整个目录复制到手机。

| 入口 | 作用 |
|---|---|
| `customize.sh` | 严格机型检测、兼容性和软重启提示、按机型准备资源、请求热安装。 |
| `service.sh` / `hotinstall.sh` | 常规启动和热装入口。`post-fs-data.sh` 不挂载配置。 |
| `bin/apply.sh` / `bin/gen-ini.sh` | 在 init 视图检查声明；缺失才生成副本并申请重载。 |
| `bin/gw-config.sh` | GameWatch 自动适配、监听诊断和卸载恢复。生成器来自 [GwConfig.java](../helper/GwConfig.java)。 |
| `profiles/device.sh` | 型号分派、能力和版本诊断、锁。v3.1.0 首次进入 WebUI 时，只有已核实的 ROM、SDK 37、NT72327 显示芯片和 PD2337 主用户才可能自动停止游戏助手；版本不可读或活动不明时跳过。OEM 配置管理由 WebUI 双确认触发。 |
| `profiles/pd2266-db.sh` / `profiles/pd2337-db.sh` | 单库和双库后端。Fold2 的 XML 只在匹配设备安装时复制。 |
| `webroot/` / `bin/vivo-memc.sh` | 管理器界面和命令分派。`bin/lists.sh` 处理名单、备份与显式清理。 |
| `bin/v3-apps.sh` / `profiles/pd2337-db.sh` | 匹配的 PD2337 逐应用配置、插帧总开关、档位与温控。游戏魔盒和 GameWatch APK 版本差异不改变 14 列名单格式。WebUI 自动保存后回读目标应用。 |
| `bin/v3-member.sh` / `bin/v3-sr.sh` | 导入时联动游戏魔盒成员、独立管理普通超分资格，分别核对记录归属。 |
| `bin/v3-takeover.sh` / `bin/v3-factory.sh` | 单游戏接管及 PD2337 全量原厂 FI/SR 备份、清理和恢复。恢复按逐行收据撤回重叠模块记录，保留 module-only 配置。 |
| `bin/ini-state.sh` / `uninstall.sh` | 检查并处理模块自有的 vivo_config 顶层挂载，不触碰第三方下层挂载，不清空游戏魔盒。 |

只读检查：在已安装模块目录执行 `sh bin/vivo-memc.sh status`，查看声明、请求、GameWatch 模式和监听；`games` 查看本机已安装应用的配置。`entry-status` 可能停止游戏助手，不能当作只读检查。写入操作及接管限制见[使用指南](../docs/usage.md)。
