#!/system/bin/sh
# v5.0 late_start. Driver is already loaded early by post-fs-data.sh, so Android's
# EthernetManager / netd see the interface from the start (they handle DHCP + IPv6 SLAAC).
# This script only VERIFIES and, if the vendor path clearly fails, falls back to cdc_ncm.
# It never touches a non-8156 interface (the 100M card keeps Android's config untouched).
MODDIR=${0%/*}
LOG="$MODDIR/load.log"
BOOTDIAG="$MODDIR/boot-diag.txt"
STATE="$MODDIR/r8152.state"
VENDOR_KO="$MODDIR/lib/modules/r8152_ext.ko"
NCM_KO="$MODDIR/lib/modules/cdc_ncm.ko"
VENDOR_SHA="53945e0b41b460801df982a692edb344edba67ec2543089e14f10e4c48f344a7"
NCM_SHA="8ebae58aa5def3d79a3ac8a38a2db63fd6a8a6af6ec3c420b70453c69ec9b4ca"
KERNEL_RELEASE="5.4.147-qgki-g2be9dc6c5e45"
SDDIR="/sdcard/Download"
CONF_SD="/sdcard/rtl8156-net.conf"
CONF_MOD="$MODDIR/net.conf"
CFG_ADDR="192.168.1.88"
CFG_PREFIX="24"
CFG_GW="192.168.1.1"
# Optional overrides: /sdcard/rtl8156-net.conf or $MODDIR/net.conf with shell variables
#   CFG_ADDR (static fallback IPv4), CFG_PREFIX (netmask bits), CFG_GW (fallback gateway)
# These defaults are only used when DHCP fails (static rescue) or when the interface has no
# default route yet (watchdog target). Adjust them to your own LAN if needed.
[ -f "$CONF_MOD" ] && . "$CONF_MOD"
[ -f "$CONF_SD" ] && . "$CONF_SD"

PATH=/data/adb/magisk:/system/bin:/system/xbin:/sbin:$PATH
export PATH

log() { echo "$(date '+%Y-%m-%d %H:%M:%S') $*" >> "$LOG"; }

sha_ok() { [ -f "$1" ] && [ "$(sha256sum "$1" 2>/dev/null | cut -d' ' -f1)" = "$2" ]; }

find_8156() {
  for d in /sys/bus/usb/devices/*; do
    [ -f "$d/idVendor" ] || continue
    read -r v < "$d/idVendor" 2>/dev/null || continue
    [ "$v" = "0bda" ] || continue
    read -r p < "$d/idProduct" 2>/dev/null || continue
    [ "$p" = "8156" ] || continue
    echo "$d"; return 0
  done
  return 1
}

netdev_by_driver() {
  for n in /sys/class/net/*; do
    [ -e "$n" ] || continue
    drv=$(readlink -f "$n/device/driver" 2>/dev/null)
    case "$drv" in */"$1") echo "${n##*/}"; return 0 ;; esac
  done
  return 1
}


# Android 15 NetworkStack DHCP BPF filter (SKF_NET_OFF) rejects frag-only RX skbs;
# set rx_copybreak so small frames (incl. 342B DHCP OFFER) are copied linear.
set_rx_copybreak() {
  IF="$1"
  [ -n "$IF" ] || return 1
  cb="/sys/class/net/$IF/rtl_adv/rx_copybreak"
  [ -e "$cb" ] || { log "rx_copybreak[$IF]: attr not found"; return 1; }
  cur="$(cat "$cb" 2>/dev/null)"
  if [ "$cur" != "2048" ]; then
    echo 2048 > "$cb" 2>>"$LOG"
    log "rx_copybreak[$IF]: $cur -> $(cat "$cb" 2>/dev/null)"
  fi
  return 0
}

ip4_of() { ip -4 addr show dev "$1" 2>/dev/null | awk '/inet /{split($2,a,"/"); print a[1]; exit}'; }

# usb ethernet netdevs (exclude lo/rmnet/wlan/tun/...)
usb_eth_ifaces() {
  for n in /sys/class/net/*; do
    [ -e "$n/device/driver" ] || continue
    nm=${n##*/}
    case "$nm" in
      lo|ifb*|sit*|ip6*|tun*|dummy*|rmnet*|r_rmnet*|wlan*|p2p*|swlan*|bt-pan*|erspan*|gre*|gretap*|v4-*|ip_vti*|ip6_vti*|ip6tnl*|ip6gre*) continue ;;
    esac
    drv=$(readlink -f "$n/device/driver" 2>/dev/null)
    case "$drv" in
      */usb*|*/r8152|*/r8152_ext|*/cdc_ncm|*/cdc_ether|*/ax88179_178a) echo "$nm" ;;
    esac
  done
}

gw4_of() {
  g="$(ip route show table all 2>/dev/null | awk -v d="$1" '$1=="default" && match($0, " dev " d "([ ]|$)") {for(i=1;i<=NF;i++) if($i=="via"){print $(i+1); exit}}')"
  [ -n "$g" ] || g="$(ip route show default dev "$1" 2>/dev/null | awk '/default/ {for(i=1;i<=NF;i++) if($i=="via"){print $(i+1); exit}}')"
  echo "$g"
}

ip6_global() { ip -6 addr show dev "$1" scope global 2>/dev/null | grep -q 'inet6'; }

gw6_of() {
  g="$(ip -6 route show table all 2>/dev/null | awk -v d="$1" '$1=="default" && match($0, " dev " d "([ ]|$)") {for(i=1;i<=NF;i++) if($i=="via"){print $(i+1); exit}}')"
  [ -n "$g" ] || g="$(ip -6 route show default dev "$1" 2>/dev/null | awk '/default/ {for(i=1;i<=NF;i++) if($i=="via"){print $(i+1); exit}}')"
  echo "$g"
}

enable_ipv6_sysctl() {
  P="/proc/sys/net/ipv6/conf/$1"
  [ -d "$P" ] || return 1
  echo 0 > "$P/disable_ipv6" 2>/dev/null
  echo 2 > "$P/accept_ra" 2>/dev/null
  echo 1 > "$P/accept_ra_defrtr" 2>/dev/null
  echo 1 > "$P/accept_ra_rtr_pref" 2>/dev/null
  echo 1 > "$P/accept_ra_pinfo" 2>/dev/null
  echo 1 > "$P/autoconf" 2>/dev/null
  return 0
}

diag() {
  {
    echo "==== diag $(date) ===="
    echo "--- uname"; uname -a
    echo "--- state"; cat "$STATE" 2>/dev/null; echo
    echo "--- load.log (tail 40)"; tail -40 "$LOG" 2>/dev/null
    echo "--- lsmod"; lsmod | grep -E 'r8152|cdc_ncm'
    echo "--- net links"
    for n in /sys/class/net/*; do
      [ -e "$n/device/driver" ] || continue
      echo "  ${n##*/}: drv=$(readlink -f $n/device/driver 2>/dev/null) addr=$(cat $n/address 2>/dev/null) oper=$(cat $n/operstate 2>/dev/null) carrier=$(cat $n/carrier 2>/dev/null) flags=$(cat $n/flags 2>/dev/null) rx_copybreak=$(cat $n/rtl_adv/rx_copybreak 2>/dev/null)"
    done
    echo "--- ip -4 addr"; ip -4 addr show 2>/dev/null
    echo "--- ip -6 addr"; ip -6 addr show 2>/dev/null
    echo "--- ip route table all"; ip route show table all 2>/dev/null | head -60
    echo "--- ip -6 route table all"; ip -6 route show table all 2>/dev/null | head -60
    echo "--- ip rule (-4)"; ip rule show 2>/dev/null | head -30
    echo "--- ip rule (-6)"; ip -6 rule show 2>/dev/null | head -30
    echo "--- ip -6 neigh"; ip -6 neigh show 2>/dev/null | head -20
    echo "--- ip -4 neigh"; ip -4 neigh show 2>/dev/null | head -20
    echo "--- ipv6 sysctl + stats"
    for x in $(netdev_by_driver r8152_ext) $(netdev_by_driver cdc_ncm) $(netdev_by_driver r8152); do
      for k in disable_ipv6 accept_ra accept_ra_defrtr autoconf forwarding; do
        echo "  $x/$k=$(cat /proc/sys/net/ipv6/conf/$x/$k 2>/dev/null)"
      done
      for k in multicast rx_packets tx_packets rx_missed_errors rx_fifo_errors rx_dropped tx_dropped; do
        echo "  $x/stat/$k=$(cat /sys/class/net/$x/statistics/$k 2>/dev/null)"
      done
    done
    echo "--- usb devices"
    for d in /sys/bus/usb/devices/*; do
      [ -f "$d/idVendor" ] || continue
      echo "  ${d##*/}: $(cat $d/idVendor 2>/dev/null):$(cat $d/idProduct 2>/dev/null) cfg=$(cat $d/bConfigurationValue 2>/dev/null) speed=$(cat $d/speed 2>/dev/null) drv=$(readlink -f $d/driver 2>/dev/null)"
    done
    echo "--- ethtool"
    for x in $(netdev_by_driver r8152_ext) $(netdev_by_driver cdc_ncm); do
      echo "## $x"
      ethtool "$x" 2>/dev/null | head -25
      ethtool -k "$x" 2>/dev/null | head -20
    done
    echo "--- counters"; ip -s link show 2>/dev/null | head -40
    echo "--- dumpsys ethernet"; dumpsys ethernet 2>/dev/null | head -60
    echo "--- logcat ethernet/dhcp"
    logcat -d -t 500 2>/dev/null | grep -iE 'Ethernet|dhcp|IpClient|netd.*eth|ra ' | tail -100
    echo "--- dmesg"
    dmesg | grep -iE 'r8152|cdc_ncm|usb 3-1|eth[0-9]|carrier' | tail -60
    echo "==== end ===="
  } >> "$BOOTDIAG" 2>&1
  mkdir -p "$SDDIR" 2>/dev/null
  cp "$BOOTDIAG" "$SDDIR/rtl8156-boot-diag.txt" 2>/dev/null
}

# wait until IF has IPv4 + global IPv6 + default v6 route (and v4 gateway if present).
# Only after 12s without IPv6: gently write accept_ra=2 (no bounce, no ip changes).
verify_iface() {
  IF="$1"; LIMIT="${2:-30}"
  [ -n "$IF" ] || return 1
  i=0; ip4=""; v6=0
  while [ $i -lt $LIMIT ]; do
    [ -e "/sys/class/net/$IF" ] || { log "verify[$IF]: iface gone"; return 1; }
    ip4="$(ip4_of "$IF")"
    v6=0; ip6_global "$IF" && [ -n "$(gw6_of "$IF")" ] && v6=1
    [ -n "$ip4" ] && [ "$v6" = "1" ] && break
    if [ $i -eq 12 ] && [ -z "$ip4" ] && [ "$(cat /sys/class/net/$IF/carrier 2>/dev/null)" = "1" ]; then
      log "verify[$IF]: still no IPv4 after 12s (Android DHCP may not manage it)"
    fi
    if [ $i -eq 12 ] && [ "$v6" = "0" ]; then
      ar=$(cat /proc/sys/net/ipv6/conf/$IF/accept_ra 2>/dev/null)
      if [ "$ar" = "0" ]; then
        enable_ipv6_sysctl "$IF"
        log "verify[$IF]: accept_ra was 0 -> set 2 (no bounce)"
      fi
    fi
    sleep 1; i=$((i+1))
  done
  log "verify[$IF]: ip4='$ip4' v6=$v6 gw6='$(gw6_of "$IF")' waited=${i}s"
  if [ -z "$ip4" ]; then
    # DHCP did not deliver an address on this interface; fall back to a static IPv4
    # (outside the router's DHCP pool .100-.249). IPv6 is left to SLAAC.
    [ -f "$CONF_SD" ] && . "$CONF_SD"
    [ -f "$CONF_MOD" ] && . "$CONF_MOD"
    ip link set "$IF" up 2>/dev/null
    ip -4 addr flush dev "$IF" scope global 2>/dev/null
    if ip -4 addr add "$CFG_ADDR/$CFG_PREFIX" dev "$IF" 2>>"$LOG"; then
      log "static[$IF]: applied $CFG_ADDR/$CFG_PREFIX (DHCP gave nothing)"
      if ! ip route show default 2>/dev/null | grep -q .; then
        ip route replace default via "$CFG_GW" dev "$IF" 2>>"$LOG"
        log "static[$IF]: default v4 via $CFG_GW rc=$?"
      else
        log "static[$IF]: existing default route kept: $(ip route show default 2>/dev/null | head -1)"
      fi
      sleep 1
      if ping -I "$IF" -c 2 -W 2 "$CFG_GW" >/dev/null 2>&1; then
        log "static[$IF]: ping $CFG_GW OK"
        ip4="$CFG_ADDR"
      else
        log "static[$IF]: ping $CFG_GW FAILED"
      fi
    else
      log "static[$IF]: ip -4 addr add $CFG_ADDR/$CFG_PREFIX failed"
    fi
  fi
  [ -n "$ip4" ] && [ "$v6" = "1" ]
}

# log link speeds (USB + Ethernet); if Ethernet came up slow (<1000), try to force 2.5G
log_link() {
  IF="$1"
  usb="$(find_8156)"
  usb_speed="$(cat "$usb/speed" 2>/dev/null)"
  eth_speed="$(cat /sys/class/net/$IF/speed 2>/dev/null)"
  log "link[$IF]: usb_speed=$usb_speed eth_speed=$eth_speed oper=$(cat /sys/class/net/$IF/operstate 2>/dev/null) mtu=$(cat /sys/class/net/$IF/mtu 2>/dev/null)"
  case "$eth_speed" in
    10|100|1000)
      if command -v ethtool >/dev/null 2>&1; then
        log "link[$IF]: eth speed low (${eth_speed}Mb), try advertise 2.5G"
        ethtool -s "$IF" autoneg on advertise 0x80000000002f >> "$LOG" 2>&1
        sleep 4
        log "link[$IF]: after advertise eth_speed=$(cat /sys/class/net/$IF/speed 2>/dev/null)"
      else
        log "link[$IF]: ethtool tool not available, cannot re-advertise"
      fi
      ;;
  esac
  r=$(dmesg 2>/dev/null | grep -c 'USB device reset with VID=0bda, PID=8156')
  log "link[$IF]: usb_reset_count_since_boot=$r"
}

# fallback to cdc_ncm: rmmod r8152_ext, back to USB config 2, insmod cdc_ncm
fallback_ncm() {
  DEV="$1"
  log "fallback: starting"
  if grep -q '^r8152_ext ' /proc/modules; then
    rmmod r8152_ext 2>>"$LOG"
    log "fallback: rmmod r8152_ext rc=$?"
    sleep 1
  fi
  echo disabled > "$STATE"
  if [ -n "$DEV" ] && [ "$(cat "$DEV/bConfigurationValue" 2>/dev/null)" != "2" ]; then
    log "fallback: switch $DEV to config 2"
    echo 2 > "$DEV/bConfigurationValue" 2>/dev/null
    sleep 3
  fi
  if ! grep -q '^cdc_ncm ' /proc/modules; then
    if sha_ok "$NCM_KO" "$NCM_SHA"; then
      insmod "$NCM_KO" 2>>"$LOG"
      log "fallback: insmod cdc_ncm rc=$?"
    else
      log "fallback: cdc_ncm checksum bad"
      return 1
    fi
  fi
  IF=""; i=0
  while [ $i -lt 20 ]; do
    IF="$(netdev_by_driver cdc_ncm 2>/dev/null)"; [ -n "$IF" ] && break
    sleep 1; i=$((i+1))
  done
  log "fallback: cdc_ncm netdev='$IF'"
  [ -n "$IF" ] || { diag; return 1; }
  if verify_iface "$IF" 30; then
    log "fallback: cdc_ncm OK on $IF"
    log_link "$IF"
    return 0
  fi
  log "fallback: cdc_ncm NOT fully OK on $IF"
  diag
  return 1
}

# evaluate an 8156 that is present now
check_8156_now() {
  DEV="$1"
  if [ "$(cat "$STATE" 2>/dev/null)" = "disabled" ]; then
    IF=""; i=0
    while [ $i -lt 15 ]; do
      IF="$(netdev_by_driver cdc_ncm 2>/dev/null)"; [ -n "$IF" ] && break
      sleep 1; i=$((i+1))
    done
    log "check: state=disabled, cdc_ncm netdev='$IF'"
    if [ -n "$IF" ] && verify_iface "$IF" 30; then log "check: cdc_ncm OK on $IF"; else log "check: cdc_ncm not OK"; diag; fi
    return 0
  fi
  # vendor path: driver was insmod'ed by post-fs-data; wait for its netdev
  IF=""; i=0
  while [ $i -lt 15 ]; do
    IF="$(netdev_by_driver r8152_ext 2>/dev/null)"; [ -n "$IF" ] && break
    sleep 1; i=$((i+1))
  done
  log "check: r8152_ext netdev='$IF' state=$(cat "$STATE" 2>/dev/null)"
  if [ -n "$IF" ]; then
    set_rx_copybreak "$IF"
    log "check: bound $IF addr=$(cat /sys/class/net/$IF/address 2>/dev/null) carrier=$(cat /sys/class/net/$IF/carrier 2>/dev/null) oper=$(cat /sys/class/net/$IF/operstate 2>/dev/null) rx_copybreak=$(cat /sys/class/net/$IF/rtl_adv/rx_copybreak 2>/dev/null)"
    if verify_iface "$IF" 30; then
      echo ok > "$STATE"
      log "check: r8152_ext OK on $IF; state=ok"
      log_link "$IF"
      return 0
    fi
    log "check: r8152_ext not getting IPv4+IPv6 on $IF"
    diag
  else
    log "check: r8152_ext has no netdev after 15s"
    diag
  fi
  fallback_ncm "$DEV"
}

# ---- self-rescue watchdog: this phone has no other input method.
# If a USB ethernet has carrier but the gateway stays unreachable for WATCH_TIMEOUT s:
# restore cdc_ncm (rmmod r8152_ext, USB cfg 2, insmod cdc_ncm); if still unreachable
# after that -> reboot (at most 3 times, cleared whenever connectivity is OK).
WATCH_GW="$CFG_GW"
WATCH_TIMEOUT=150
WATCH_RFILE="$MODDIR/watchdog.reboots"

watch_ok() {
  for i in $(usb_eth_ifaces); do
    # ping the interface's real IPv4 default gateway when it has one; fall back to CFG_GW
    g="$(gw4_of "$i")"
    [ -n "$g" ] || g="$WATCH_GW"
    ping -c 1 -W 1 -I "$i" "$g" >/dev/null 2>&1 && return 0
  done
  return 1
}

watch_has_link() {
  for i in $(usb_eth_ifaces); do
    [ "$(cat /sys/class/net/$i/carrier 2>/dev/null)" = "1" ] && return 0
  done
  return 1
}

watch_restore_ncm() {
  log "watchdog: restoring cdc_ncm"
  if grep -q '^r8152_ext ' /proc/modules; then
    rmmod r8152_ext 2>>"$LOG"; log "watchdog: rmmod r8152_ext rc=$?"; sleep 1
  fi
  DEV="$(find_8156)"
  if [ -n "$DEV" ] && [ "$(cat "$DEV/bConfigurationValue" 2>/dev/null)" != "2" ]; then
    echo 2 > "$DEV/bConfigurationValue" 2>>"$LOG"; log "watchdog: cfg->2 rc=$?"; sleep 3
  fi
  if ! grep -q '^cdc_ncm ' /proc/modules; then
    if sha_ok "$NCM_KO" "$NCM_SHA"; then
      insmod "$NCM_KO" 2>>"$LOG"; log "watchdog: insmod cdc_ncm rc=$?"
    fi
  fi
  echo disabled > "$STATE"
}

watchdog_loop() {
  bid="$(cat /proc/sys/kernel/random/boot_id 2>/dev/null)"
  sleep 90
  t=0
  while true; do
    if watch_ok; then
      t=0
      : > "$WATCH_RFILE" 2>/dev/null
    elif watch_has_link; then
      t=$((t+10))
    else
      t=0
    fi
    if [ "$t" -ge "$WATCH_TIMEOUT" ]; then
      log "watchdog: gateway $WATCH_GW (or interface default gw) unreachable for ${t}s"
      watch_restore_ncm
      okw=0; k=0
      while [ $k -lt 6 ]; do
        if watch_ok; then okw=1; break; fi
        sleep 10; k=$((k+1))
      done
      if [ "$okw" = "1" ]; then
        log "watchdog: restored via cdc_ncm"
        t=0
      else
        n=$(wc -l < "$WATCH_RFILE" 2>/dev/null); n=${n:-0}; n=$((n + 0))
        if [ "$bid" != "" ] && grep -q "^$bid " "$WATCH_RFILE" 2>/dev/null; then
          log "watchdog: already rebooted in this boot; not rebooting again"
        elif [ "$n" -ge 3 ]; then
          log "watchdog: reboot limit ($n) reached; stay"
        else
          echo "$bid $(date +%s)" >> "$WATCH_RFILE"
          log "watchdog: still unreachable ($n reboots so far) -> REBOOT"
          sync
          reboot
        fi
        t=0
      fi
    fi
    sleep 10
  done
}

# ---- wait for boot completion (max 120s)
i=0
while [ "$(getprop sys.boot_completed)" != "1" ] && [ $i -lt 120 ]; do
  sleep 1; i=$((i+1))
done

if [ "$(uname -r)" != "$KERNEL_RELEASE" ]; then
  log "skip: kernel $(uname -r) != $KERNEL_RELEASE"
  exit 0
fi

CURDEV="$(find_8156)"
if [ -n "$CURDEV" ]; then
  log "service: 8156 present ($CURDEV) at boot_completed; state=$(cat "$STATE" 2>/dev/null)"
  check_8156_now "$CURDEV"
else
  # no 8156 at boot: driver is loaded early and will autoprobe on hot-plug.
  # clear "pending" so the next boot does not mistake this for a crash.
  if [ "$(cat "$STATE" 2>/dev/null)" = "pending" ]; then
    echo ok > "$STATE"
  fi
  log "service: no 8156 at boot; driver stays loaded for hot-plug (state=$(cat "$STATE" 2>/dev/null))"
fi
for n in $(netdev_by_driver r8152 2>/dev/null); do
  log "service: other usb eth $n (built-in r8152) left untouched: v6=$(ip6_global $n && echo yes || echo no)"
done

# ---- daemon: react to 8156 hot-plug/unplug; never touch non-8156 interfaces
(
  HANDLED=""
  [ -n "$CURDEV" ] && HANDLED="$CURDEV"
  while true; do
    DEV="$(find_8156)"
    if [ -n "$DEV" ] && [ "$DEV" != "$HANDLED" ]; then
      HANDLED="$DEV"
      log "daemon: 8156 plugged ($DEV)"
      check_8156_now "$DEV"
      log "daemon: done"
    elif [ -z "$DEV" ] && [ -n "$HANDLED" ]; then
      HANDLED=""
      log "daemon: 8156 unplugged; modules stay loaded (state=$(cat "$STATE" 2>/dev/null))"
    fi
    sleep 3
  done
) &

# connectivity watchdog (self-rescue): restore cdc_ncm / reboot if gateway unreachable
watchdog_loop &
exit 0
