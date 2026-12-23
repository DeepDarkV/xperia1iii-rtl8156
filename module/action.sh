#!/system/bin/sh
# Magisk Action button: collect diagnostics (incl. link speed / offloads) and write an archive.
MODDIR=${0%/*}
STAMP=$(date '+%Y%m%d-%H%M%S')
TMPD="/data/local/tmp/rtl8156-diag-$STAMP"
mkdir -p "$TMPD" 2>/dev/null
F="$TMPD/diag.txt"
OUTDIR="/sdcard/Download"
OUTTXT="$OUTDIR/xperia1iii-rtl8156-diag-$STAMP.txt"
OUTTGZ="$OUTDIR/xperia1iii-rtl8156-diag-$STAMP.tar.gz"
PATH=/data/adb/magisk:/system/bin:/system/xbin:/sbin:$PATH
export PATH

eth_ifaces() {
  for n in /sys/class/net/*; do
    [ -e "$n/device/driver" ] || continue
    case "${n##*/}" in lo|rmnet*|r_rmnet*|wlan*|p2p*|tun*|dummy*|ip6*|sit*|tunl*|ifb*|gre*|gretap*|erspan*) continue ;; esac
    echo "${n##*/}"
  done
}

{
  echo "==== diag $(date) ===="
  echo "--- uname"; uname -a
  echo "--- fingerprint"; getprop ro.build.fingerprint
  echo "--- module.prop"; cat "$MODDIR/module.prop" 2>/dev/null
  echo "--- module files"; ls -la "$MODDIR" "$MODDIR/lib/modules" 2>/dev/null
  echo "--- r8152.state"; cat "$MODDIR/r8152.state" 2>/dev/null; echo
  echo "--- load.log"; cat "$MODDIR/load.log" 2>/dev/null
  echo "--- boot-diag"; cat "$MODDIR/boot-diag.txt" 2>/dev/null
  echo "--- lsmod"; lsmod | grep -E 'r8152|cdc_ncm|usbnet'
  echo "--- net links"
  for n in /sys/class/net/*; do
    [ -e "$n/device/driver" ] || continue
    echo "  ${n##*/}: drv=$(readlink -f $n/device/driver 2>/dev/null) addr=$(cat $n/address 2>/dev/null) oper=$(cat $n/operstate 2>/dev/null) carrier=$(cat $n/carrier 2>/dev/null) speed=$(cat $n/speed 2>/dev/null) mtu=$(cat $n/mtu 2>/dev/null)"
  done
  echo "--- ip -4 addr"; ip -4 addr show 2>/dev/null
  echo "--- ip -6 addr"; ip -6 addr show 2>/dev/null
  echo "--- ip route table all"; ip route show table all 2>/dev/null | head -60
  echo "--- ip -6 route table all"; ip -6 route show table all 2>/dev/null | head -60
  echo "--- ip rule"; ip rule 2>/dev/null | head -20; ip -6 rule 2>/dev/null | head -20
  echo "--- usb devices"
  for d in /sys/bus/usb/devices/*; do
    [ -f "$d/idVendor" ] || continue
    echo "  ${d##*/}: $(cat $d/idVendor 2>/dev/null):$(cat $d/idProduct 2>/dev/null) cfg=$(cat $d/bConfigurationValue 2>/dev/null) speed=$(cat $d/speed 2>/dev/null) drv=$(readlink -f $d/driver 2>/dev/null)"
  done
  echo "--- 8156 power/"
  for d in /sys/bus/usb/devices/*; do
    [ "$(cat $d/idVendor 2>/dev/null)" = "0bda" ] || continue
    [ "$(cat $d/idProduct 2>/dev/null)" = "8156" ] || continue
    for f in power/control power/runtime_status power/autosuspend_delay_ms power/autosuspend power/wakeup; do
      echo "  ${d##*/}/$f=$(cat $d/$f 2>/dev/null)"
    done
  done
  echo "--- ethtool"
  command -v ethtool >/dev/null 2>&1 || echo "  (ethtool binary not present)"
  for x in $(eth_ifaces); do
    echo "## $x"
    ethtool "$x" 2>&1 | head -30
    echo "  -- -k (features)"
    ethtool -k "$x" 2>&1 | head -25
    echo "  -- -g (ring)"
    ethtool -g "$x" 2>&1 | head -15
    echo "  -- -a (pause)"
    ethtool -a "$x" 2>&1 | head -8
    echo "  -- -S (stats)"
    ethtool -S "$x" 2>&1 | head -80
  done
  echo "--- ip -s link"; ip -s link show 2>/dev/null | head -60
  echo "--- interrupts (xhci)"; grep -iE 'xhci|dwc3' /proc/interrupts 2>/dev/null | head -20
  echo "--- dmesg filtered"
  dmesg | grep -iE 'r8152|cdc_ncm|usb 3-1|8156|reset|error -71|carrier|link|speed' | tail -200
  echo "--- dmesg tail"
  dmesg | tail -40
  echo "--- end"
} > "$F" 2>&1

cp "$MODDIR/load.log" "$TMPD/load.log" 2>/dev/null
cp "$MODDIR/r8152.state" "$TMPD/r8152.state" 2>/dev/null
cp "$MODDIR/module.prop" "$TMPD/module.prop" 2>/dev/null
cp "$MODDIR/boot-diag.txt" "$TMPD/boot-diag.txt" 2>/dev/null

mkdir -p "$OUTDIR" 2>/dev/null
cp "$F" "$OUTTXT" 2>/dev/null
tar -czf "$OUTTGZ" -C "$TMPD" . 2>/dev/null

echo "==== Xperia1III-RTL8156 DIAG SUMMARY ===="
echo "saved_txt: $OUTTXT"
echo "saved_tgz: $OUTTGZ"
echo "state=$(cat "$MODDIR/r8152.state" 2>/dev/null)"
echo "--- load.log (tail 20)"
tail -n 20 "$MODDIR/load.log" 2>/dev/null
echo "--- lsmod"
lsmod | grep -E 'r8152|cdc_ncm'
echo "--- net links (speed)"
for n in $(eth_ifaces); do
  printf '  %s drv=%s speed=%s oper=%s\n' "$n" "$(readlink -f /sys/class/net/$n/device/driver 2>/dev/null | sed 's|.*/||')" "$(cat /sys/class/net/$n/speed 2>/dev/null)" "$(cat /sys/class/net/$n/operstate 2>/dev/null)"
done
echo "--- 8156 usb"
for d in /sys/bus/usb/devices/*; do
  [ "$(cat $d/idVendor 2>/dev/null)" = "0bda" ] || continue
  [ "$(cat $d/idProduct 2>/dev/null)" = "8156" ] || continue
  echo "  ${d##*/} cfg=$(cat $d/bConfigurationValue 2>/dev/null) speed=$(cat $d/speed 2>/dev/null) ctrl=$(cat $d/power/control 2>/dev/null)"
done
echo "--- ethtool (if present)"
for x in $(eth_ifaces); do
  echo "## $x"; ethtool "$x" 2>&1 | head -14
done
echo "==== END ===="
