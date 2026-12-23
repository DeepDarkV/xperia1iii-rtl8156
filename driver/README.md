# r8152_ext 驱动构建说明

`r8152_ext.c` 是 Realtek 官方 Linux 驱动 **r8152 v2.22.1（2026/06/03）** 的最小改动版，针对 Xperia 1 III 的内核 `5.4.147-qgki-g2be9dc6c5e45` 编译为外部模块。

## 相对上游的改动

1. 文件名/模块名：`r8152.c` → `r8152_ext.c`；`#define MODULENAME "r8152"` → `"r8152_ext"`（避免与内核内置 r8152 重名）。
2. USB ID 表只保留 `0bda:8156`：`REALTEK_USB_DEVICE(VENDOR_ID_REALTEK, 0x8156)`，不会抢内置 r8152 的 8152/8153。
3. **`#define RTL8152_RXFG_HEADSZ 256` → `2048`**（`tp->rx_copybreak` 的默认值）。Android 15 的 NetworkStack DHCP 过滤器使用 `SKF_NET_OFF` 负偏移，内核 5.4 无法在 frag-only skb 上取到头部；把默认 `rx_copybreak` 提高到 ≥342（DHCP OFFER 长度）即可让 DHCP 包走线性 skb。详见 `docs/R8152-RXCOPYBREAK-FIX.md`。
4. `Makefile`：对 < 5.12 内核传入 `-DLINUX_VERSION_MAJOR/PATCHLEVEL/SUBLEVEL`（官方要求）。

## 构建环境

- 内核源码：Sony 开源包 `61.1.A.9.219` 的 `sagami-2.1.0-mr06/kernel/msm-5.4`（Makefile `SUBLEVEL=147`）
- 内核配置：手机 `/proc/config.gz` 原样，只改 `CONFIG_LOCALVERSION="-qgki-g2be9dc6c5e45"`、关闭 `CONFIG_LOCALVERSION_AUTO`
- 工具链：Android Clang 11.0.2（r383902b1 / manifest_6877366，与手机 `/proc/version` 一致）
- 需要先用同一源码与配置编出 `vmlinux` 以生成带正确 CRC 的 `Module.symvers`（见仓库 scripts 外的完整项目流程 / `docs/ABI_REPORT.md`）

## 编译

```sh
export PATH=/opt/xperia-rtl8156/clang/bin:$PATH
TOP=/opt/xperia-rtl8156
make -C $TOP/src/msm-5.4 O=$TOP/out ARCH=arm64 CC=clang LD=ld.lld \
     CLANG_TRIPLE=aarch64-linux-gnu- CROSS_COMPILE=aarch64-linux-gnu- \
     M=$PWD modules
llvm-strip --strip-debug r8152_ext.ko
sha256sum r8152_ext.ko
```

产物 `r8152_ext.ko` 约 1.76 MB，sha256 `53945e0b41b460801df982a692edb344edba67ec2543089e14f10e4c48f344a7`（即 v1.0 模块内置版）。改完源码后记得同步 `module/customize.sh`、`module/post-fs-data.sh`、`module/service.sh` 中的 `VENDOR_SHA`。

## 离线验收要点

- `vermagic` 必须是 `5.4.147-qgki-g2be9dc6c5e45 SMP preempt mod_unload modversions aarch64`
- `__versions` CRC 与 `Module.symvers` 同源；未定义符号全部在手机 `/proc/kallsyms` 的 `__ksymtab_*` 中
- 含 `__cfi_check`、`.cfi_jt`（`CONFIG_CFI_CLANG=y`）
- `depends=` 为空；只导出 `rtl8152_get_version`（GPL）
