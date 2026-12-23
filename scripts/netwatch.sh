#!/system/bin/sh
# netwatch.sh — 手动调试时的兜底看门狗（配合 setsid 脱离 adb 会话）
#   用法: setsid sh /data/local/tmp/netwatch.sh [timeout_sec=60]
#   每 5 秒在所有 USB 以太网口上 ping 网关 192.168.100.1；有载波但连续 timeout_sec 秒
#   全都不通则：1) 恢复 cdc_ncm（rmmod r8152_ext -> 配置 2 -> insmod cdc_ncm）
#             2) 恢复后仍 60 秒 ping 不通 -> reboot
MOD=/data/adb/modules/xperia1iii-rtl8156
LOG=/data/local/tmp/netwatch.log
GW=192.168.100.1
MAX=${1:-60}

log() { echo "[$(date '+%m-%d %H:%M:%S')] $*" >> $LOG; }

ifaces() {
  for n in /sys/class/net/*; do
    [ -e "$n/device/driver" ] || continue
    case "${n##*/}" in lo|rmnet*|r_rmnet*|wlan*|p2p*|tun*|dummy*|ip6*|sit*|tunl*|ifb*|gre*|gretap*|erspan*) continue ;; esac
    echo "${n##*/}"
  done
}

ok() {
  for i in $(ifaces); do
    ping -c 1 -W 1 -I "$i" "$GW" >/dev/null 2>&1 && return 0
  done
  return 1
}

has_link() {
  for i in $(ifaces); do
    [ "$(cat /sys/class/net/$i/carrier 2>/dev/null)" = "1" ] && return 0
  done
  return 1
}

log "watchdog start (timeout=${MAX}s, gw=$GW, ifaces=$(ifaces | tr '\n' ' '))"
t=0
while [ $t -lt $MAX ]; do
  if ok; then t=0; elif has_link; then t=$((t+5)); else t=0; fi
  sleep 5
done

log "gateway unreachable for ${MAX}s -> restore cdc_ncm"
if grep -q '^r8152_ext ' /proc/modules; then rmmod r8152_ext 2>>$LOG; log "rmmod r8152_ext rc=$?"; fi
sleep 1
echo 2 > /sys/bus/usb/devices/3-1/bConfigurationValue 2>>$LOG; log "echo 2 > bConfigurationValue rc=$?"
sleep 3
if ! grep -q '^cdc_ncm ' /proc/modules; then insmod "$MOD/lib/modules/cdc_ncm.ko" 2>>$LOG; log "insmod cdc_ncm rc=$?"; fi
k=0
while [ $k -lt 6 ]; do
  if ok; then log "restored: cdc_ncm connectivity OK"; exit 0; fi
  sleep 10; k=$((k+1))
done
log "still unreachable after restore -> reboot"
sync
reboot
