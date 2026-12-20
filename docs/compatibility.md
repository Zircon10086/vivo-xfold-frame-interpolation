# 机型与系统兼容性

v2.0.0 根据 `ro.vivo.product.model` 精确选择后端。只放行下列组合，不以商品名、安装了某个应用或临时文件代替机型检测。

| 设备 | 检测与后端 | 测试范围 |
|---|---|---|
| X Fold3 Pro / V2337A | PD2337，双库 | **v2 真机通过**。OriginOS 7 / Android 17，`PD2337B_A_17.3.9.2.W10.V000L1`，游戏魔盒 15.0.07.02_de（1500702），GameWatch 25.0.0.08（250008）。《绝区零》确认插帧，最终四秒版复测通过。 |
| X Fold2 / V2266A | PD2266，单库；只为此机型复制专用 XML | 旧版在 OriginOS 6 / Android 16 有真机结果。v2 的安装与单库逻辑通过离线测试，未在此机型真机复测。 |
| X Fold6 / V2545A | PD2545，且 `ro.product.model` 或 `ro.product.vendor.model` 为 V2545A | 实验性，未做真机验证。还需匹配已识别的 Nova 显示 IC，且 `/sys/lcm/extic_enable` 为 `1` 或 `01`，否则不启用写入。 |

X Fold、X Fold+、X Fold3 非 Pro、X Fold5、其他 vivo 设备与未知型号不在安装范围内。旧资料中的 PD2507 不作为 X Fold6 的放行依据。[官方产品规格](https://www.vivo.com.cn/vivo/param/XFold6)用于核对市场型号，不代表已完成实测。

## 版本提示和实际支持

`compat=matched` 表示匹配上表中的 X Fold3 Pro 版本组合。其他版本会提示未验证；不会仅因系统或 App 版本不同中止安装。系统配置不完整、数据库结构无法安全处理或挂载冲突时，对应操作仍会停止。详见[设备分派](../module/profiles/device.sh)。

系统 OTA 或游戏魔盒更新后，请重新检查声明、名单、GameWatch 监听、当前进程请求与画面。仅看到开关或 120 Hz 不能证明插帧生效。
