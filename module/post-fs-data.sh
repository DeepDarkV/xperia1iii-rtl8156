#!/system/bin/sh
# v5.0 post-fs-data: load the driver EARLY (before zygote / netd / system_server).
# The netdev then exists when Android's EthernetManager / netd start, so they manage it
# like a native NIC (DHCPv4 + IPv6 RA/SLAAC) - no manual sysctl/ip hacks needed.
MODDIR=${0%/*}
LOG="$MODDIR/load.log"
STATE="$MODDIR/r8152.state"
VENDOR_KO="$MODDIR/lib/modules/r8152_ext.ko"
NCM_KO="$MODDIR/lib/modules/cdc_ncm.ko"
VENDOR_SHA="53945e0b41b460801df982a692edb344edba67ec2543089e14f10e4c48f344a7"
NCM_SHA="8ebae58aa5def3d79a3ac8a38a2db63fd6a8a6af6ec3c420b70453c69ec9b4ca"
KERNEL_RELEASE="5.4.147-qgki-g2be9dc6c5e45"

PATH=/data/adb/magisk:/system/bin:/system/xbin:/sbin:$PATH
export PATH

log() { echo "$(date '+%Y-%m-%d %H:%M:%S') [early] $*" >> "$LOG"; }

sha_ok() {
  [ -f "$1" ] || return 1
  [ "$(sha256sum "$1" 2>/dev/null | cut -d' ' -f1)" = "$2" ]
}

if [ "$(uname -r)" != "$KERNEL_RELEASE" ]; then
  log "skip: kernel $(uname -r) != $KERNEL_RELEASE"
  exit 0
fi

: > "$MODDIR/boot-diag.txt" 2>/dev/null


# Android 15 NetworkStack's DHCP socket filter uses SKF_NET_OFF and fails on
# frag-only RX skbs (napi_gro_frags). Keep small frames linear so DHCP works.
set_rx_copybreak() {
  for n in /sys/class/net/*; do
    [ -e "$n/device/driver" ] || continue
    drv=$(readlink -f "$n/device/driver" 2>/dev/null)
    case "$drv" in */r8152_ext)
      cb="$n/rtl_adv/rx_copybreak"
      [ -e "$cb" ] || continue
      cur=$(cat "$cb" 2>/dev/null)
      if [ "$cur" != "2048" ]; then
        echo 2048 > "$cb" 2>>"$LOG"
        log "rx_copybreak[${n##*/}] $cur -> $(cat "$cb" 2>/dev/null)"
      else
        log "rx_copybreak[${n##*/}] already 2048"
      fi
      return 0
      ;;
    esac
  done
  log "rx_copybreak: netdev not ready (built-in default is 2048)"
  return 0
}

STATE_VAL="$(cat "$STATE" 2>/dev/null)"

# crash protection: if the previous boot ended while still "pending" (never confirmed by
# service.sh), the vendor driver path did not survive -> fall back to cdc_ncm from now on.
if [ "$STATE_VAL" = "pending" ]; then
  log "state=pending from previous boot -> disabling r8152_ext, using cdc_ncm"
  echo disabled > "$STATE"
  STATE_VAL="disabled"
fi

if [ "$STATE_VAL" = "disabled" ]; then
  if grep -q '^cdc_ncm ' /proc/modules; then
    log "cdc_ncm already loaded"
  elif sha_ok "$NCM_KO" "$NCM_SHA"; then
    insmod "$NCM_KO" 2>>"$LOG"
    log "insmod cdc_ncm rc=$?"
  else
    log "cdc_ncm checksum bad"
  fi
  exit 0
fi

# default path: Realtek vendor driver early
if grep -q '^r8152_ext ' /proc/modules; then
  log "r8152_ext already loaded"
elif sha_ok "$VENDOR_KO" "$VENDOR_SHA"; then
  if grep -q '^cdc_ncm ' /proc/modules; then
    rmmod cdc_ncm 2>>"$LOG"
    log "rmmod cdc_ncm rc=$?"
  fi
  echo pending > "$STATE"
  insmod "$VENDOR_KO" 2>>"$LOG"
  log "insmod r8152_ext rc=$?"
else
  log "r8152_ext checksum bad"
fi

if grep -q '^r8152_ext ' /proc/modules; then
  set_rx_copybreak
fi
exit 0
