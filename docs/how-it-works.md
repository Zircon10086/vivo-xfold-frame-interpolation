# 插帧是怎样生效的

游戏侧栏出现选项，说明游戏魔盒找到了配置。要让选择生效，系统还需要识别设备能力，且 GameWatch 要监听游戏魔盒发出的请求。模块分别检查这三件事。

## 1. 设备能力

普通启动和热安装共用 [apply.sh](../module/bin/apply.sh)，先串行检查 init 挂载视图里的 `vivo_config.ini`。目标声明是：

```ini
[vivo.hardware.game.memc]
version=nova
sdk_version=nova
```

- 已有完整声明：跳过挂载、配置 HAL 和 zygote 重启，仍可检查 GameWatch 与同步名单。
- 声明缺失：以当前设备的文件生成副本，挂载并验证后才请求重载。热安装延迟期间若 `system_server` 已改变、挂载消失或声明不再有效，不会再重启框架。
- 文件不可读、声明重复或不完整、非预期挂载：保留原状，不猜测或覆盖。

模块不分发整份厂商 INI，也不在 `post-fs-data` 阶段挂载厂商配置。

## 2. GameWatch 与机型路由

X Fold2 样本中的原厂配置已包含 PD2266 路由；X Fold3 Pro 的部分系统虽能显示插帧选项，但原始 GameWatch 配置中缺少 PD2337 路由，监听未注册。

[生成器](../helper/GwConfig.java) 在设备上读取 GameWatch 内置、缓存、共享和 provider 的候选配置。已有适配直接沿用。缺少时，尝试从版本最高且可识别的来源补齐当前机型，生成版本 `10086` 的本地副本。遇到冲突、未知格式或不具备版本优先条件时停止，而不是改写原文件。

模块检查只读挂载、内容和进程视图，必要时单独重载 GameWatch。切换失败时尝试恢复原视图。判断监听要匹配 **GameWatch 的 PID**，仅有 `system_server` 注册不算。进程刚启动时可能需要等一会再查。

## 3. 游戏魔盒名单

- X Fold2 使用 `support_dimension_list.db` 的 `game_dimen`。典型功能行包括 `boost_frame`、`boost_frame_v3_60_120`、`optimize_power`、`optimize_power_v3_60_30_60`。只写功能开关不一定会出现对应档位。
- X Fold3 Pro 还读取 `frame_inter_list.db` 的 `frame_inter_support_game`，其中 `boost_frame_values` 和 `opti_power_values` 决定可用档位。双库后端挂接专表、校验列和写入结果，失败则回滚。OriginOS 7 样本的新表还要求显式提供 `max_effective_fps`、`monster_frame_depress` 和 `monster_frame_inter`。
- X Fold6 通过设备检查后才尝试双库逻辑。此路径仍需真机验证。

模块加载时尝试校准双库名单。安装或导入只提供可选配置，不会替每个应用发送开启请求。

## 4. 匹配的 PD2337 如何保存配置

- [导入联动](../module/bin/v3-member.sh)：先写入并核对插帧配置，再按勾选情况尝试加入游戏魔盒。两步分别核验；成员未确认不代表插帧导入失败。已有成员不会被重复添加。
- [插帧总开关和温控](../module/profiles/pd2337-db.sh)：暂停时保留该应用的档位、节能选项和温控策略，插帧专表暂不提供提升和节能档位。重开后恢复原选择。温度只控制游戏魔盒何时暂停、恢复插帧。
- [普通超分资格](../module/bin/v3-sr.sh)：与插帧分开管理，检查超分声明、专表状态及已有记录。原厂专表有数据时不新增普通资格；普通开关只能撤销模块登记的记录。
- [原厂接管](../module/bin/v3-takeover.sh)：仅在用户二次确认后，备份并校验目标游戏涉及的数据库，再替换其原厂插帧和已有普通超分规则及关联。不修改游戏魔盒成员，不提供自动恢复。操作前请先看[已知问题和接管范围](usage.md)。

[WebUI](../module/webroot/app.js) 会合并同一应用的连续更改，写入后回读核对。配置保存成功不等于侧栏立即刷新，也不是硬件已生效的回执。

## 5. 验证实际请求

在游戏侧栏的「游戏插帧」中选档。`gamecube_frame_interpolation` 中的 `1:9:<pid>:60:120` 表示请求开启、场景 9、目标进程、设定的源帧率和目标帧率。`1:9:<pid>:30:60` 也可能对应节能档。请求中的源帧率不一定等于游戏实际渲染帧率。旧款 Fold2 的场景判断和显示用例分析保留在[历史记录](analysis/phase-7.md)，不能把其中每个数值直接推广到新 ROM。

也可用[只读采样脚本](../scripts/observe_game.py)对照前台 PID、请求、系统反馈、监听与关/开画面。面板刷新率和 MEMC 节点都不是实际插值帧的计数器。核对接管游戏时，请保持游戏助手侧栏的刷新率设置不变。
