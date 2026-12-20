# 安装、升级与卸载

适用机型见[兼容表](compatibility.md)。需要可正常使用的 KernelSU、支持 WebUI 的管理器、游戏魔盒和 GameWatch。名单管理依赖 SQLite CLI，GameWatch 适配需要 KernelSU BusyBox。Magisk 未验证。

## 安装前

- 保存正在编辑的内容，退出游戏和相机。**若缺少游戏插帧能力声明，激活时可能软重启 Android 框架，所有前台应用都会中断。**
- 从 [Releases](https://github.com/Zircon10086/vivo-xfold-frame-interpolation/releases/latest) 选择 `vivo-xfold-frame-interpolation-22-v2.0.0.zip`。核对[文件大小和 SHA-256](releases/v2.0.0.md)。GitHub 自动生成的源码包不是模块安装包。
- 相同 ID 可直接覆盖，无需清空数据。老版本留下的延迟值、手动适配偏好不会控制 v2。若要保留原有游戏设置，请先自行备份。

## 用管理器安装

1. 打开 KernelSU 管理器 → 模块 → 从本地安装，选择下载的 ZIP。安装日志会显示机型、系统与组件版本、兼容性提示和可能软重启的提醒。
2. 若管理器支持热安装，模块会请求执行 `hotinstall.sh`；否则在下次 KernelSU 加载时生效。使用临时 root 的设备整机重启后可能需要重新加载 KernelSU。
3. 打开游戏魔盒 → 超级帧率，等待初始化。返回管理器的模块卡片，打开 WebUI，刷新后按[使用指南](usage.md)操作。

### 4 秒具体指什么？

- 常规启动或 late-load：等待 `sys.boot_completed=1`，再等 4 秒检查声明。
- 热安装：立即检查。如果确实新增声明，在完成配置 HAL 准备后才安排 4 秒延迟软重启。到时会再次检查挂载和 `system_server` 是否变化。
- 声明已完整：不重复挂载，也不重启 HAL 或 Android 框架。适配变动时，GameWatch 仍可能单独重载。
- 手动「重新应用能力」仅在声明缺失时可用，确认后立即复查，可能重载框架。没有额外的系统 Toast 倒计时。

## 卸载

在管理器中停用或卸载模块，按提示重启。卸载脚本尝试解除本模块的 GameWatch 挂载，运行时挂载会随整机重启消失。**已写入游戏魔盒数据库的名单不会随挂载消失**。要移除某个配置，建议卸载前在 WebUI 逐项移除。不要把清空游戏魔盒当作常规卸载步骤。
