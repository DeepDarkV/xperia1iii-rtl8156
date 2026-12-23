# Xperia 1 III RTL8156 驱动模块

为 **Sony Xperia 1 III (XQ-BC72)** 提供 Realtek **RTL8156 / RTL8156B 2.5GbE** USB 网卡支持的 Magisk/KernelSU 模块。

内核自带的 `r8152` 是 v1.10.11，不认识 `0bda:8156`；内置 `cdc_ncm` 可以跑但只有 400–800 Mbps。本项目把 Realtek 官方 Linux 驱动 **r8152 v2.22.1** 编译成外部内核模块 `r8152_ext.ko`（ID 表只留 `0bda:8156`，不抢内置 r8152 的网卡），并打包成自带兜底与自愈能力的 Magisk 模块。

## 特点

- **厂商驱动直驱 2.5G**：实测 USB 5000 Mbps / 链路 2500 Mbps，TCP **TX ≈ 2.31–2.34 Gbps，RX ≈ 1.65–2.07 Gbps**（`cdc_ncm` 基线 400–800 Mbps）。
- **post-fs-data 早期加载**：驱动在 zygote / netd / system_server 之前 `insmod`，网口从开机起就由 Android 的 EthernetManager / netd 原生托管（DHCPv4 + IPv6 SLAAC），不需要脚本改 sysctl 或 ip。
- **修复 Android 15 DHCP**：NetworkStack 15 的 DHCP socket 过滤器改用 `SKF_NET_OFF` 负偏移，只能在线性 skb 上取头部；`r8152_ext` 以默认 `rx_copybreak=2048` 构建，让 DHCP 这类小包走线性路径，Android 开机即自动获得 IPv4。详见 [docs/R8152-RXCOPYBREAK-FIX.md](docs/R8152-RXCOPYBREAK-FIX.md)。
- **多重兜底**：拿不到 IPv4+IPv6 时自动回退 `cdc_ncm`；DHCP 完全失败时还有静态 IPv4 救援；断电/热插拔由后台守护处理。
- **自愈看门狗**：开机 90 秒后每 10 秒 ping 网口实际的 IPv4 默认网关（没有默认路由时用 `CFG_GW`），有载波但连续 150 秒不通 → 自动恢复 `cdc_ncm`，仍不通 → 重启（同一次启动只重启一次、累计 3 次封顶）。
- **诊断 Action**：Magisk 模块卡片「操作」按钮一键收集驱动/网口/路由/DHCP/计数器/dmesg 到 `/sdcard/Download/`。

## 适用环境

| 项目 | 值 |
|---|---|
| 机型 | XQ-BC72（pdx215）|
| 系统 | Android 13，固件 61.2.A.0.472A（其他固件只要内核版本一致也可尝试）|
| 运行内核 | `5.4.147-qgki-g2be9dc6c5e45`（`uname -r` 必须完全一致，安装脚本会校验）|
| 网卡 | Realtek RTL8156（USB `0bda:8156`），RTL8156B 同 ID；不匹配 8152/8153 |

模块会校验内核版本和两个 `.ko` 的 sha256，不符即拒绝安装 / 启动时跳过。

## 安装

1. 从 [Releases](../../releases) 下载 `xperia1iii-rtl8156-v1.0.1.zip`。
2. Magisk App（或 KernelSU）里「从本地安装」选择该 zip，重启手机（无需插 8156；不插 8156 时驱动只注册、不绑定任何设备）。
3. 插上 RTL8156（或热插拔），Android 会自动跑 DHCP 与 IPv6，可在「设置 → 网络」或 `dumpsys ethernet` 看到 `eth0`。

也可命令行安装：

```sh
magisk --install-module xperia1iii-rtl8156-v1.0.1.zip
```

## 使用与配置

- 状态文件：`/data/adb/modules/xperia1iii-rtl8156/r8152.state`
  - `ok`：r8152_ext 工作正常
  - `disabled`：已固定使用 cdc_ncm 兜底（不再尝试 r8152_ext）
  - `pending`：本次开机正在验证；若上次开机停在 `pending` 未确认，下次启动自动改为 `disabled`
  - 强制只用 cdc_ncm：`echo disabled > /data/adb/modules/xperia1iii-rtl8156/r8152.state` 后重启
  - 重新尝试 r8152_ext：`rm -f /data/adb/modules/xperia1iii-rtl8156/r8152.state` 后重启
- **网络参数**（仅在 DHCP 失败或网口还没有默认网关时使用；开机时 Android DHCP 成功则完全不参与）：
  内置默认 `CFG_ADDR=192.168.1.88`、`CFG_PREFIX=24`、`CFG_GW=192.168.1.1`，对应 `192.168.1.0/24` 网段。
  若你的局域网不是这个网段（或想改静态救援地址），新建 `/sdcard/rtl8156-net.conf`（或模块目录下 `net.conf`），
  写入 shell 变量即可，改完重启生效、无需重装模块：

  ```sh
  CFG_ADDR=192.168.1.88   # DHCP 完全失败时用的静态 IPv4（默认在常见 DHCP 池之外）
  CFG_PREFIX=24           # 子网前缀长度
  CFG_GW=192.168.1.1      # 静态救援默认网关；看门狗优先 ping 网口实际的默认网关，没有时才用它
  ```

  安装时 `customize.sh` 也会在刷入日志里打印以上路径和变量说明。

- 日志：`/data/adb/modules/xperia1iii-rtl8156/load.log`
- 诊断：Magisk 模块「操作」按钮，或 `su -c 'sh /data/adb/modules/xperia1iii-rtl8156/action.sh'`，结果写到 `/sdcard/Download/xperia1iii-rtl8156-diag-*`；失败时另有 `/sdcard/Download/rtl8156-boot-diag.txt`。
- 运行时调参（r8152_ext 的 sysfs）：`/sys/class/net/eth0/rtl_adv/{rx_copybreak,sg_en,tx_copybreak}`。`rx_copybreak` 默认 2048（Android 15 DHCP 需要）；`sg_en=disable` 可关 SG 聚合（TX 降到 ~1.49 Gbps，一般不需要）。

## 工作原理

| 文件 | 阶段 | 动作 |
|---|---|---|
| `post-fs-data.sh` | post-fs-data（最早期） | 校验内核版本；`state=disabled` 则 `insmod cdc_ncm.ko`，否则 `insmod r8152_ext.ko` 并记 `pending`。若上次停在 `pending`（疑似崩溃/挂起）→ 改为 `disabled` 并本机用 cdc_ncm。随后尝试把 `rx_copybreak` 置 2048（驱动默认值本身就是 2048，此处只是兜底）。 |
| `service.sh` | late_start，等 `boot_completed` | 有 8156 时等其网口，等待 IPv4 + 全局 IPv6 + 默认 v6 路由（最多 30 s；12 s 后 IPv6 仍缺失且 `accept_ra=0` 才轻量写 `accept_ra=2`）；仍无 IPv4 则静态救援。不达标 → 回退 `cdc_ncm`（`rmmod r8152_ext` → USB 配置 2 → `insmod cdc_ncm`）并 `state=disabled`。之后后台 3 s 轮询处理 8156 热插拔，并起自愈看门狗。 |
| `action.sh` | Magisk「操作」按钮 | 收集诊断并打包到 `/sdcard/Download/`。 |

**非 8156 的网口不会被碰**：不写 sysctl、不 down/up、不改 ip/route（例如另一张百兆 USB 网卡）。

## 目录结构

```
module/                 Magisk 模块（module.prop、*.sh、lib/modules/*.ko、META-INF）
driver/                 r8152_ext 驱动源码（Realtek r8152 v2.22.1 的最小改动版）+ 构建说明
docs/                   构建/离线验收报告、Android 15 DHCP 根因分析
scripts/build-zip.sh    把 module/ 打包成可刷入 zip
scripts/netwatch.sh     手动调试用看门狗（60 秒不通→恢复 cdc_ncm→再不通→reboot）
```

## 从源码重建

见 [driver/README.md](driver/README.md)。简要步骤（需要 Sony 开源内核 61.1.A.9.219 的 `msm-5.4` 源码 + Android Clang 11.0.2 工具链）：

```sh
export PATH=/opt/xperia-rtl8156/clang/bin:$PATH
make -C /opt/xperia-rtl8156/src/msm-5.4 O=/opt/xperia-rtl8156/out \
     ARCH=arm64 CC=clang LD=ld.lld CLANG_TRIPLE=aarch64-linux-gnu- CROSS_COMPILE=aarch64-linux-gnu- \
     M=$PWD/driver modules
llvm-strip --strip-debug driver/r8152_ext.ko
cp driver/r8152_ext.ko module/lib/modules/
# 更新 module/customize.sh、post-fs-data.sh、service.sh 里的 VENDOR_SHA
sh scripts/build-zip.sh 1.0.0
```

## 已知问题

- **xhci bounce warning**：r8152 的 SG TX 聚合在部分内存布局下会触发 `xhci-hcd: Failed mapping bounce buffer, not aligning`（bounce buffer 分配在 >4 GB，32-bit DMA mask 映射失败后驱动回退到非对齐 TRB）。无功能影响（实测 TCP 零重传、网卡无错误计数）。
- 只支持内核 `5.4.147-qgki-g2be9dc6c5e45`；其他内核/ROM 需要按 driver/README.md 用对应源码与配置重建。
- 没有内置工具 `ethtool`；如需查看链路详情可用第三方 busybox/ethtool。

## 下载

- GitHub Releases：本仓库 Releases 页（zip 附件）
- 自建 GitLab：项目 Releases 页

## 许可

内核模块与脚本以 **GPL-2.0** 发布（见 [LICENSE](LICENSE)）。`driver/r8152_ext.c` 来自 Realtek 官方 GPL 驱动；`cdc_ncm.ko` 编译自 Linux 内核 `drivers/net/usb/cdc_ncm.c`（GPL）。
