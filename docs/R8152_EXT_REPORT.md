# r8152_ext.ko 构建与离线验收报告（Realtek 厂商驱动，v2.0 模块）

日期：2026-12-24

## 来源与改动

- 源码：Realtek 官方 Linux 驱动 r8152 v2.22.1（2026/06/03），取自 GitHub 镜像 `wget/realtek-r8152-linux` 的 `r8152.c` + `compatibility.h`
- 工作目录（构建机）：`/opt/xperia-rtl8156/mod-r8152-ext/`（`r8152_ext.c`、`compatibility.h`、`Makefile`）
- 针对本机所需的三处最小改动：
  1. 文件名/模块名：`r8152.c` → `r8152_ext.c`，`#define MODULENAME "r8152"` → `"r8152_ext"`（避免与内核内置 r8152 重名）
  2. USB ID 表仅保留 `0bda:8156`（`REALTEK_USB_DEVICE(VENDOR_ID_REALTEK, 0x8156)`），不会去抢内置 r8152 的 8152/8153 设备
  3. Makefile 沿用官方：`obj-m := r8152_ext.o`，对 5.4 内核传入 `-DLINUX_VERSION_MAJOR/PATCHLEVEL/SUBLEVEL`（官方对 <5.12 内核的要求）
- 工具链/配置与内核模块完全一致：Android Clang 11.0.2（6877366 based on r383902b1）、`src/msm-5.4`（5.4.147）、`out/.config`（`CONFIG_LOCALVERSION="-qgki-g2be9dc6c5e45"`）、`out/Module.symvers`

## 编译

```
make O=/opt/xperia-rtl8156/out ARCH=arm64 CC=clang LD=ld.lld \
     CLANG_TRIPLE=aarch64-linux-gnu- CROSS_COMPILE=aarch64-linux-gnu- \
     M=/opt/xperia-rtl8156/mod-r8152-ext modules
```
仅 2 条 `-Wunicode` 警告（温度字符串里的 ℃/℉ 转义，非关键），编译成功。
成品 `r8152_ext.ko` 用 `llvm-strip --strip-debug` 裁剪：1,763,056 字节，sha256 `5a0cdad247522fdf98d9e444df2849903e4f7d1e5004e90e0cfe4f496b33e081`；调试版 `r8152_ext.debug.ko` 16,044,784 字节。

## 离线验收

| 项目 | 结果 |
|---|---|
| vermagic | `5.4.147-qgki-g2be9dc6c5e45 SMP preempt mod_unload modversions aarch64` |
| `__versions` | 137 条，与内核 `out/Module.symvers` 同源；与原厂模块共有符号 CRC 14/14 一致（含 module_layout 0x7f3c5d5e） |
| 未定义符号 | 136 个，全部存在于手机 `/proc/kallsyms` 的 `__ksymtab_*` 中，无缺失 |
| CFI | 含 `__cfi_check`、`.cfi_jt` 符号，符合 `CONFIG_CFI_CLANG=y` |
| 模块名 | `.modinfo` `name=r8152_ext`；`depends=`（空，只依赖内核导出符号） |
| USB 匹配 | alias：`v0BDAp8156d*...icFF...`（厂商模式）、`ic02isc06ip00in*`（CDC-ECM）、`ic02isc0Dip00in*`（CDC-NCM 配置 2） |
| 导出符号 | 仅 `rtl8152_get_version`（GPL），内置 r8152 并未导出同名符号，无冲突 |

## 与内置 r8152 的共存

- 内置 r8152（v1.10.11）ID 表只有 8050/8152/8153，不认 0bda:8156，不会与 r8152_ext 争抢设备；
- r8152_ext 只匹配 0bda:8156，不触碰 0bda:8152（百兆网卡）等其它 Realtek 设备；
- 加载流程（驱动的 `< 5.7` 路径）：设备当前在 CDC-NCM 配置 2，驱动 probe 时检测版本 → `rtl_vendor_mode()` 调 `usb_driver_set_configuration()` 切到厂商配置 1 → 重新 probe → `usb_reset_device()` → 注册网卡 → 可自动协商 2.5G，支持 TSO/GSO/RX checksum、多 RX 队列。

## Magisk 封装（v2.0）

- 安装包：`Xperia1III-RTL8156-v2.0.zip`（sha256 `5f41cec76d116f6eaa4be90c57eb8af66d6fd63edef3c7a66766e7155175b2c3`），模块 ID 仍为 `xperia1iii-rtl8156`，覆盖 v1.x；
- 内含 `lib/modules/r8152_ext.ko`（首选）+ `lib/modules/cdc_ncm.ko`（兜底）；
- `service.sh`：等 boot_completed → 校验 uname -r 与 sha256 → 尝试 r8152_ext（先 rmmod cdc_ncm 释放接口）→ 最多 25 秒等 netdev → 成功则后台 120 秒后标记 `r8152.state=ok`；失败或 insmod 报错则 rmmod r8152_ext 并 `echo disabled`，随后加载 cdc_ncm 兜底（若设备停在配置 1，先写 `bConfigurationValue=2` 切回 NCM）；
- 崩溃保护：若上次写 `pending` 后没等到 120 秒确认（例如内核崩溃重启），下次启动自动置 `disabled`，只用 cdc_ncm；
- 强制只用 cdc_ncm：`echo disabled > /data/adb/modules/xperia1iii-rtl8156/r8152.state`；恢复尝试：`rm -f` 该文件。
