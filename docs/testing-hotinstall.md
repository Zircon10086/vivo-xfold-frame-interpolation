# 热安装 / late-load 真机验证清单（v1.8.1 试验版）

设备接上后按顺序执行。全部命令在 root shell 里跑（adb shell 已是 root 时不用 `su -c`）。

## 0. 前置检查

```bash
# KernelSU 运行模式：built-in / lkm / late-load
ksud --version
getprop | grep -i ksu
# 当前模块与版本
ls /data/adb/modules/vivo-xfold-frame-interpolation/
grep -E '^(version|versionCode)=' /data/adb/modules/vivo-xfold-frame-interpolation/module.prop
# 当前能力状态（若之前已生效，可能仍是 1）
cat /sys/rsc/vgarph/MEMC
grep -c '^\[vivo\.hardware\.game\.memc\]' /vendor/etc/vivo_config.ini
```

## 1. 安装 v1.8.1（走管理器 UI）

1. 把 `dist/vivo-xfold-frame-interpolation-v1.8.1.zip` 推到设备（如 `/data/local/tmp/v1.8.1.zip`）
2. KernelSU 管理器 → 模块 → 从本地安装 → 选该 zip
3. 观察安装输出，应出现：
   - `√ 已请求热安装：安装完成后立即生效（随后会软重启一次 zygote，约 20-40 秒）`
   - 不应出现「需要重启」的提示

> 如果管理器版本太旧（没有 `KSU_HAS_HOT_INSTALL`），会打印「当前管理器不支持热安装」，此时本项无法验证，退回普通安装 + 重启。

## 2. 等 8–40 秒（zygote 软重启）

预期：屏幕短暂黑屏/回到锁屏，所有 App 被关闭；这是软重启，不是整机重启。

## 3. 验证是否立即生效

```bash
# 热安装日志：应看到 hotinstall -> apply -> bind rc=0 -> zygote scheduled
tail -40 /data/local/tmp/vivo-xfold-fi.log

# 挂载是否生效
grep -c '^\[vivo\.hardware\.game\.memc\]' /vendor/etc/vivo_config.ini     # 期望 1
mount | grep vivo_config.ini                                             # 期望有一条 bind mount
cat /sys/rsc/vgarph/MEMC                                                 # 期望 1

# framework 是否真的重读了（不是只挂上了文件）
# 打开游戏侧栏 → 游戏工具 → 游戏插帧，应看到三档；或看：
settings get system gamecube_frame_interpolation
```

## 4. 反向验证「zygote 必须重启」

如果第 3 步 `MEMC` 仍为 0 或侧栏没有插帧：

```bash
# 手动补一次 zygote 重启，再测
setprop ctl.restart zygote
# 等系统起来后重复第 3 步
```

如果手动重启后生效、而自动流程没生效，说明 `apply.sh` 的后台延迟进程被安装器回收了——把 `--zygote-delayed 8` 改成同步执行（`--zygote-now`）再验证。

## 5. late-load 场景（可选，需要设备支持）

1. 确保模块处于**禁用**或未安装状态，先 `ksud late-load`（或在 KSU 未加载的启动状态下执行）
2. 再安装 v1.8.1（管理器会自动走热安装）
3. 验证同上

补充观察点：

```bash
# late-load 下 service.sh 也会被执行（如果模块在 late-load 前已安装并启用）
# 日志里应出现 late_load=1
grep 'late_load=' /data/local/tmp/vivo-xfold-fi.log | tail -5
```

## 6. 回归检查

- 模块列表里不应出现「需要重启」标记
- WebUI 仍能打开、状态显示「能力已就绪 / 已声明」
- 重启一次整机，确认 `service.sh` 路径仍正常（日志里是 `service.sh start` → `apply start` → `bind rc=0`）

## 7. 回滚

```bash
# 装回上一个已发布版本，或直接禁用模块后重启
ksud module disable vivo-xfold-frame-interpolation
# 若已绑定过，重启后 /vendor/etc/vivo_config.ini 自动恢复原样
```
