# Xperia 1 III cdc_ncm.ko 构建与离线验收报告

日期：2026-12-20

## 构建环境

- 主机：Debian 13 x86_64 构建机（4 核，7.9 GB 内存）
- 工作目录：`/opt/xperia-rtl8156`
- 工具链：Android Clang 11.0.2（6877366 based on r383902b1，commit b397f81060ce6d701042b782172ed13bee898b79）
  - 来源：GitHub 镜像 `anrui2032/android_prebuilts_clang_host_linux-x86_clang-r383902b1`（lineage-18.1 分支，manifest_6877366.xml）
  - 与手机运行内核 `/proc/version` 中编译器一致
- 内核源码：Sony 开源包 `61.1.A.9.219.tar.bz2` 的 `sagami-2.1.0-mr06/kernel/msm-5.4`（Makefile: 5.4.147，源码日期 2022-09-29）
- 配置：手机 `/proc/config.gz`（sha256 694e6e8bee1a61d5d1aaf2820a7dd2597f0c71bcc3b924149983df238cf32a5a），只做两处修改：
  - `CONFIG_LOCALVERSION="-qgki-g2be9dc6c5e45"`（源码包无 .git，手工固化提交号）
  - 关闭 `CONFIG_LOCALVERSION_AUTO`
  - 其余配置经 `olddefconfig` 后仅有 10 个 `# CONFIG_MACH_SONY_* is not set` 显式化，默认值无变化

## 构建结果

- `make vmlinux` 成功（ThinLTO + CFI_CLANG + MODVERSIONS + SHADOW_CALL_STACK，与原配置一致）
- 生成 `out/Module.symvers`：13397 个导出符号
- cdc_ncm 以外部模块方式使用同一编译参数构建

## 离线验收

| 项目 | 结果 |
|---|---|
| `module_layout` CRC | `0x7f3c5d5e`，与手机原厂 it913x.ko 完全一致 |
| 其它共有符号 CRC | `__stack_chk_guard=0x8f678b07`、`kmalloc_caches=0x36f74053`、`jiffies=0x15ba50a6` 等一致 |
| 重建 it913x.ko 与原厂 it913x.ko 对比 | 21/21 CRC 全部匹配 |
| 本内核导出符号集合 vs 手机 kallsyms 中 vmlinux 导出 | 完全一致（13397 个） |
| cdc_ncm.ko 未定义符号 | 74 个，全部在手机 kallsyms 的 `__ksymtab_*` 中存在 |
| vermagic | `5.4.147-qgki-g2be9dc6c5e45 SMP preempt mod_unload modversions aarch64`，与 `uname -r` 一致 |
| CFI | 含 `__cfi_check` 及 `.cfi_jt` 符号 |
| USB 匹配 | alias 含通用 `ic02isc0Dip00in*`（USB_CLASS_COMM / CDC_NCM subclass 0x0d），可匹配 0bda:8156 配置 2 |

## 产物

- `cdc_ncm.ko`（去调试信息）：82280 字节，sha256 `8ebae58aa5def3d79a3ac8a38a2db63fd6a8a6af6ec3c420b70453c69ec9b4ca`
- `cdc_ncm.debug.ko`：621200 字节（保留调试信息）
- `build.sh`：可复现脚本（位于构建机 `/opt/xperia-rtl8156/build.sh`）
- `build-vmlinux.log.gz`：编译日志

## 注意事项（加载前必须处理）

1. 手机当前只有 eth0 上的 RustDesk 一条管理通道；加载任何自编内核模块前应先有独立恢复通道（例如可用的 USB ADB）。
2. 手机 dmesg 显示 0bda:8156 正被反复 `usb_reset_device`（dmesg 截取 320 秒内 46 次，夹有 `Device not responding to setup address` / `error -71`），同时有 `comm="device poll"`（untrusted_app_30）每秒访问 `/sys/bus/usb` 被 SELinux 拒绝。需先查清该应用与复位的关系，并排查 USB3 链路/供电/线材。驱动加载后能否稳定绑定取决于此。
3. 测试建议顺序：
   - 先不接 2.5G 网卡（保持现状或临时拔掉），`insmod /data/local/tmp/cdc_ncm.ko`，`lsmod | grep cdc_ncm`，`rmmod cdc_ncm`，确认加载/卸载不引发死机；
   - 再接 2.5G 网卡但不接网线，确认 `dmesg` 出现 cdc_ncm 绑定、出现新网口（eth1 等），eth0 与 RustDesk 正常；
   - 最后接独立网段网线测试 DHCP/速率，避免与 eth0 抢默认路由。
4. 任何 Unknown symbol / CRC 错误 / CFI 报错 / 持续复位 / error -71 都应立即停止并 `rmmod cdc_ncm`。
