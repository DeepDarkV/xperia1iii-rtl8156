# Changelog

## v1.0.1 (2026-12-24)

- 默认网络参数改为通用网段：`CFG_ADDR=192.168.1.88`、`CFG_PREFIX=24`、`CFG_GW=192.168.1.1`（`192.168.1.0/24`），仅在 DHCP 失败或无默认网关时生效。
- 自愈看门狗改为优先 ping 网口实际的 IPv4 默认网关，只有网口没有默认路由时才用 `CFG_GW`，不再依赖固定网关地址。
- 安装脚本 `customize.sh` 刷入日志新增网络参数说明：`/sdcard/rtl8156-net.conf`（或模块目录 `net.conf`）路径、`CFG_ADDR` / `CFG_PREFIX` / `CFG_GW` 变量及默认值，改完重启生效。
- 文档去除原测试网段地址，统一改用 192.168.1.0/24 示例。
- 修复自愈看门狗缺少 `usb_eth_ifaces()` 函数（v5.0 重写 service.sh 时丢失，导致看门狗取不到 USB 网口、实际从未触发）；现已恢复按 `/sys/class/net/*/device/driver` 判断 USB 网口。

## v1.0.0 (2026-12-24)

首个公开版本。

- Realtek 官方 `r8152` v2.22.1 厂商驱动编译为外部模块 `r8152_ext.ko`（只匹配 `0bda:8156`），`cdc_ncm.ko` 兜底。
- 驱动在 `post-fs-data` 早期加载，网口由 Android 原生托管（DHCPv4 + IPv6 SLAAC）。
- **修复 Android 15 NetworkStack DHCP 收不到 OFFER**：r8152_ext 以 `RTL8152_RXFG_HEADSZ=2048`（默认 `rx_copybreak=2048`）构建，DHCP 小包走线性 skb，`SKF_NET_OFF` 过滤器可用；运行时同步写 `rtl_adv/rx_copybreak=2048` 兜底。
- 自动回退：拿不到 IPv4+IPv6 自动切回 cdc_ncm 并记住（`r8152.state=disabled`）；DHCP 失败时静态 IPv4 救援（可用 `/sdcard/rtl8156-net.conf` 覆盖）。
- 自愈看门狗：网关卡死自动恢复 cdc_ncm，仍不通则重启（每 boot 一次、累计 3 次封顶）。
- 诊断 Action：收集驱动、网口、路由、USB、计数器、dmesg 等。
- 实测（Xperia 1 III ↔ 2.5G 交换机）：TX ≈ 2.31–2.34 Gbps，RX ≈ 1.65–2.07 Gbps；开机约 24 秒网络可达。
