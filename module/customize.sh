#!/system/bin/sh
# Magisk module installer (runs in Magisk installer environment, $MODPATH set)

KERNEL_RELEASE="5.4.147-qgki-g2be9dc6c5e45"
VENDOR_SHA256="53945e0b41b460801df982a692edb344edba67ec2543089e14f10e4c48f344a7"
NCM_SHA256="8ebae58aa5def3d79a3ac8a38a2db63fd6a8a6af6ec3c420b70453c69ec9b4ca"
VENDOR_KO="$MODPATH/lib/modules/r8152_ext.ko"
NCM_KO="$MODPATH/lib/modules/cdc_ncm.ko"

ui_print "**********************************************"
ui_print " Xperia 1 III RTL8156: r8152_ext + cdc_ncm"
ui_print "**********************************************"

ui_print "- Device: $(getprop ro.product.model) / $(getprop ro.build.fingerprint)"
CUR_KERNEL="$(uname -r)"
ui_print "- Running kernel: $CUR_KERNEL"

if [ "$CUR_KERNEL" != "$KERNEL_RELEASE" ]; then
  ui_print "! Kernel mismatch: this module is built only for $KERNEL_RELEASE"
  abort "! Refusing to install; remove any partial module files."
fi

if [ ! -f "$VENDOR_KO" ] || [ ! -f "$NCM_KO" ]; then
  abort "! Driver files missing from package"
fi

SUM="$(sha256sum "$VENDOR_KO" 2>/dev/null | cut -d' ' -f1)"
if [ "$SUM" != "$VENDOR_SHA256" ]; then
  ui_print "! r8152_ext.ko checksum mismatch: $SUM"
  abort "! Corrupted package, aborting."
fi
SUM="$(sha256sum "$NCM_KO" 2>/dev/null | cut -d' ' -f1)"
if [ "$SUM" != "$NCM_SHA256" ]; then
  ui_print "! cdc_ncm.ko checksum mismatch: $SUM"
  abort "! Corrupted package, aborting."
fi
ui_print "- Driver checksums OK"

ui_print "- Installed. On boot: try r8152_ext, fall back to cdc_ncm if it fails."
ui_print "- Log: /data/adb/modules/xperia1iii-rtl8156/load.log"
ui_print "- Force cdc_ncm only: echo disabled > /data/adb/modules/xperia1iii-rtl8156/r8152.state"
ui_print ""
ui_print "- Network parameters (used only if DHCP fails or no default gateway is found):"
ui_print "  To change the built-in defaults, create /sdcard/rtl8156-net.conf (or net.conf"
ui_print "  inside the module directory) containing shell variables, for example:"
ui_print "    CFG_ADDR=192.168.1.88   # static fallback IPv4 address"
ui_print "    CFG_PREFIX=24           # subnet prefix length"
ui_print "    CFG_GW=192.168.1.1      # fallback gateway (also used by the self-rescue watchdog)"
ui_print "  Built-in defaults: CFG_ADDR=192.168.1.88  CFG_PREFIX=24  CFG_GW=192.168.1.1"
ui_print "  Edit the file after installation, then reboot (no need to reinstall the module)."
