# 待办 / Backlog

按「下次再改」记录，不动当前发布版本（v1.8.0）。改完这些再发新版本。

## 1. 模块描述与新策略不一致

`module/module.prop` 的 `description` 目前是：

```
为vivo X Fold 2解锁游戏插帧功能，不支持其他设备。X Fold 3 Pro/6可能兼容，尚未验证。
```

但 v1.8.0 已放宽机型策略：装有游戏魔盒的其他 vivo 设备可以实验性安装（警告后继续）。
描述与实际行为对不上。

**改法建议**：等下一次发版时改成类似
「为 vivo X Fold 2 解锁游戏插帧；其他 vivo 设备实验性支持，需自行验证」。

**注意**：改 `module.prop` 必须发新 release（`versionCode` 更高），不能只推 `module.yaml`。

## 2. 包内仍有机型相关的静态覆盖文件

`module/system/system/etc/gamecube/FrameInterConfigList.xml` 是早期从 PD2301 样本抄来的游戏配置清单
（35 个游戏的 fps 提示/省电参数），会通过 KernelSU magic mount 覆盖 `/system/etc/gamecube/FrameInterConfigList.xml`。

- 它属于 `system` 覆盖，风险比 `vendor` 低，但严格说仍与「设备无关」目标冲突。
- 当前的插帧能力实际由 `game_dimen` 数据库行 + 声明文件驱动，这个 XML 是否必要尚未验证。

**改法建议**：先在 X Fold2 上做一个对照实验（带 / 不带该 XML 各跑一轮，检查游戏侧栏三档、请求值、面板提示是否一致），
确认无影响后从包内移除；若确认有用，则在文档里说明它来自哪个机型、为什么需要。

## 已完成（供参考）

- v1.7.3：修复 `.gitignore` 误伤导致发布包缺 `vivo_config.ini`
- v1.8.0：声明文件改为按设备动态生成，移除静态 `vendor` 配置，放宽机型策略
