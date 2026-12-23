# Xperia 1 III RTL8156: r8152_ext 下 IPv4 DHCP 失败根因与修复 (2026-12-24)

## 现象
- 换用 Realtek r8152_ext 厂商驱动后：eth0 链路 2500Mb/s（USB 5000）、IPv6 SLAAC 正常、静态 IPv4 可 ping 网关；
  但 Android 拿不到 IPv4，只走 IPv6，RustDesk/网页等“网络不如之前”。切回内置 cdc_ncm 立即正常（但仅 400-800 Mbps）。
- 抓包：Android DhcpClient 发送 DISCOVER（android-dhcp-13），路由器立即单播回 OFFER（342 字节，xid 正确，校验和正确），
  但 DhcpClient 从不发 REQUEST；busybox udhcpc 在同一接口能正常拿到 192.168.100.158。

## 根因
- 手机上的 Mainline NetworkStack 已是 15（com.google.android.networkstack versionCode 351510020，versionName 15）。
  DhcpClient 的 packet socket 过滤器（libnetworkstackutilsjni.so attachDhcpFilter）改用 eBPF 语法，
  IPv4/IPv6 字段与 UDP 端口使用 SKF_NET_OFF(-0x100000)/SKF_LL_OFF 相对 skb network header 的负偏移。
- 内核 5.4 的 bpf_internal_load_pointer_neg_helper() 要求计算出的指针落在 skb 线性区 [skb->head, skb_tail_pointer] 内；
  对 frag-only skb（napi_get_frags + napi_gro_frags，数据在 page frag、线性头为空），network header 不在线性区 → LD 失败返回 0 → 过滤器全部拒绝。
- 厂商 r8152 默认 rx_copybreak = RTL8152_RXFG_HEADSZ = 256。DHCP OFFER 342 > 256，走 frag 路径 → 过滤器丢弃。
  cdc_ncm 用线性 skb，所以正常；旧的绝对偏移过滤器也用 skb_copy_bits 读取（可跨 frag），所以 pkttest 旧过滤器能看到 OFFER，而新过滤器 0 个。
- 验证：pkttest2 使用旧绝对过滤器收到 1 个 342B OFFER；使用 NetworkStack 15 同款 SKF_NET_OFF 过滤器收到 0 个。

## 修复
- 将 r8152_ext 源码 `#define RTL8152_RXFG_HEADSZ 2048`（默认 rx_copybreak=2048），
  小包（含 DHCP 342B）在线性 skb 中，SKF_NET_OFF 过滤器可用；大包仍走零拷贝 frag/SG。
- 模块 v5.5（versionCode 15）同时保留运行时 sysfs 兜底 `/sys/class/net/<if>/rtl_adv/rx_copybreak=2048`（post-fs-data 尝试、service verify 前强制）。
- 重编 r8152_ext.ko sha256 = 53945e0b41b460801df982a692edb344edba67ec2543089e14f10e4c48f344a7（1762256 字节）；
  vermagic/__versions/未定义符号与原 5a0cdad2… 版本完全一致（仅常量改动）。
- 冷启动实测（两次）：r8152_ext 早期加载，rx_copybreak=2048，Android 在 boot_completed 前已通过 DHCP 拿到 192.168.100.158、
  IPv6 SLAAC 正常、状态 ok、eth_speed=2500；开机约 24s 网络可达。重启后无需人工步骤。

## 性能（Xperia <-> 192.168.100.240，2.5G 交换机/10G 网卡）
- iperf 风格自编 tput：TX 2309–2342 Mbps；RX 1654–2072 Mbps（受 rx_copybreak=2048 线性复制影响，1024 时实测 2035 Mbps）。
- cdc_ncm 基线 400–800 Mbps；TCP 重传增量 0、rx/tx errors/dropped 全 0；ping 网关 0.24–0.65 ms。
- 备注：xhci-hcd 在 r8152 SG TX 聚合时偶报 `overflow … of DMA mask` / `Failed mapping bounce buffer, not aligning`
  （xhci bounce_buf 分配在 >4GB 物理内存，32-bit DMA mask 映射失败后回退非对齐 TRB），功能无影响、无重传；
  sysfs `rtl_adv/sg_en=disable` 可消除告警但 TX 降至 ~1.49 Gbps，故保持 sg_en=enable。

## 产物
- 发布包：`xperia1iii-rtl8156-v1.0.0.zip`（GitHub/GitLab Releases 附件）
- 驱动源码：`driver/r8152_ext.c`（`RTL8152_RXFG_HEADSZ 2048`）、`driver/compatibility.h`、`driver/Makefile`
- 模块源码：`module/`（v1.0，versionCode 16）
