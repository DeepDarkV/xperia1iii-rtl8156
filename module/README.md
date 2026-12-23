# Xperia 1 III RTL8156 模块（v1.0）

严格匹配环境：XQ-BC72，Android 13 / 固件 61.2.A.0.472A，内核 `5.4.147-qgki-g2be9dc6c5e45`。

| 文件 | 阶段 | 动作 |
|---|---|---|
| `post-fs-data.sh` | post-fs-data（最早，zygote/netd 之前） | 校验内核版本与 ko sha256；`state=disabled` 则 `insmod cdc_ncm.ko`，否则 `insmod r8152_ext.ko` 并记 `pending`。上次开机停在 `pending`（疑似崩溃）→ 改 `disabled` 并用 cdc_ncm。随后尝试把 `rx_copybreak` 置 2048（驱动默认已是 2048）。 |
| `service.sh` | late_start，等 `boot_completed` | 查 8156 网口：等 IPv4 + 全局 IPv6 + 默认 v6 路由（最多 30 s）；无 IPv4 时静态救援（默认 192.168.1.88/24 via 192.168.1.1）；不达标回退 cdc_ncm 并 `state=disabled`。之后 3 s 轮询处理热插拔 + 自愈看门狗（90 s 后每 10 s ping 网口实际默认网关，无则 CFG_GW，连续 150 s 不通→恢复 cdc_ncm→仍不通→重启，同 boot 仅一次、累计 3 次封顶）。 |
| `action.sh` | Magisk「操作」按钮 | 收集诊断到 `/sdcard/Download/xperia1iii-rtl8156-diag-*`。 |

## 内置驱动

- `lib/modules/r8152_ext.ko`：Realtek r8152 v2.22.1 厂商驱动，仅匹配 `0bda:8156`，默认 `rx_copybreak=2048`
  sha256 `53945e0b41b460801df982a692edb344edba67ec2543089e14f10e4c48f344a7`
- `lib/modules/cdc_ncm.ko`：Linux 5.4 `cdc_ncm`（兜底）
  sha256 `8ebae58aa5def3d79a3ac8a38a2db63fd6a8a6af6ec3c420b70453c69ec9b4ca`

## 状态与配置

- `r8152.state`：`ok` / `disabled` / `pending`（位于模块目录）
  - 强制 cdc_ncm：`echo disabled > /data/adb/modules/xperia1iii-rtl8156/r8152.state` 后重启
  - 恢复尝试 r8152_ext：`rm -f /data/adb/modules/xperia1iii-rtl8156/r8152.state` 后重启
- 网络参数（仅 DHCP 失败/无默认网关时使用）：`/sdcard/rtl8156-net.conf` 或模块目录 `net.conf` 可覆盖 `CFG_ADDR` / `CFG_PREFIX` / `CFG_GW`，内置默认 `192.168.1.88/24`、网关 `192.168.1.1`（`192.168.1.0/24` 网段）。装时刷入日志会提示该路径和变量
- 日志：`/data/adb/modules/xperia1iii-rtl8156/load.log`；失败时写 `boot-diag.txt` 并复制到 `/sdcard/Download/rtl8156-boot-diag.txt`
- 运行参数：`/sys/class/net/<if>/rtl_adv/rx_copybreak`（默认 2048）、`sg_en`（默认 enable）、`tx_copybreak`

## 回退

- Magisk 禁用模块（`touch /data/adb/modules/xperia1iii-rtl8156/disable`）或卸载后重启即恢复内核默认（此时 8156 走 cdc_ncm 或内置 r8152 不认）。
