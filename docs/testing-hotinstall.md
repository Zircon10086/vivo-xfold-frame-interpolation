# 热安装与 late-load 检查

保存工作并退出游戏，在管理器中安装[正式 ZIP](https://github.com/Zircon10086/vivo-xfold-frame-interpolation/releases/latest)。检查该次安装的时间和版本，不要把上次开机的日志当成本次结果。

## 判定路径

| 观察 | 含义 |
|---|---|
| 安装日志显示已请求热安装 | 管理器支持该请求；再查是否真正出现 `hotinstall start`。 |
| `service.sh start` | 常规启动或 late-load，等系统启动完成后 4 秒检查。 |
| `declaration=ready; skip bind, HAL and zygote` | 已有声明，预期不会重启框架。名单和 GameWatch 可继续处理。 |
| `declaration=added`、`zygote scheduled in 4s` | 热装补齐声明后安排了软重启。若 framework 已变或挂载失效，会跳过。 |
| `verified ro,nosuid,nodev` 或 `native` | 分别表示配置挂载通过检查或使用原厂路由，仍需验证 GameWatch 监听和游戏。 |

## 只读核对

在管理器中检查版本与 WebUI；如有已授权的设备终端，也可查看以下信息：

```sh
mod=/data/adb/modules/vivo-xfold-frame-interpolation
grep -E '^(version|versionCode)=' "$mod/module.prop"
sh "$mod/bin/vivo-memc.sh" status
tail -n 40 /data/local/tmp/vivo-xfold-fi.log
```

在前台游戏切换档位，核对请求 PID 与画面。GameWatch 刚重载时 `gw_observer=no` 可能只是初始化未完成。使用临时 KernelSU 的设备要区分 Android 框架重载和整机重启；后者可能丢失临时 root。无需主动移除声明、重置魔盒或强制重启来证明模块有效。
