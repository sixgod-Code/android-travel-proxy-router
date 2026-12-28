#!/system/bin/sh
# wifi_rx_guard_tether_safe.sh (通用脱敏模板)
# 适用：部分联发科（MediaTek wlan_drv_gen4m）Root 手机息屏后 5GHz 速率锁死 6Mbps 的修复守护
# 特性：
#   1) 强制 MTK 驱动 CAM（常醒禁休眠）+ Android Wi-Fi Hi-Perf / Low-Latency
#   2) 通过 `cmd wifi status` 实时读取 Rx Link speed，杜绝假阳性
#   3) 内置热点/中继/USB 共享守卫：检测到活跃分享网卡（ap*/p2p*/rndis*/usb*）时
#      只保活 CAM，绝不执行 Wi-Fi 开关重置，防止外出连弱信号酒店 Wi-Fi 时把下联设备踢掉线
# 部署路径：/data/adb/service.d/wifi_rx_guard.sh（chmod 755）

SCRIPT="/data/adb/service.d/wifi_rx_guard.sh"
LOG="/data/adb/wifi_rx_guard.log"
PIDFILE="/data/adb/wifi_rx_guard.pid"
CHECK_INTERVAL=300
COOLDOWN=600
LOW_RATE_MBPS=30

if [ "$1" != "--daemon" ]; then
    setsid /system/bin/sh "$SCRIPT" --daemon </dev/null >/dev/null 2>&1 &
    exit 0
fi

log_msg() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1" >> "$LOG"
    if [ -f "$LOG" ]; then
        lines=$(wc -l < "$LOG" 2>/dev/null)
        if [ "${lines:-0}" -gt 200 ]; then
            tail -n 150 "$LOG" > "${LOG}.tmp" && mv "${LOG}.tmp" "$LOG"
        fi
    fi
}

apply_mtk_cam() {
    [ -w /proc/net/wlan/setCAM ] && echo 1 > /proc/net/wlan/setCAM 2>/dev/null
    [ -w /proc/net/wlan/autoPerfCfg ] && echo ForceEnable:1 > /proc/net/wlan/autoPerfCfg 2>/dev/null
    cmd wifi force-hi-perf-mode enabled >/dev/null 2>&1
    cmd wifi force-low-latency-mode enabled >/dev/null 2>&1
}

get_rx_mbps() {
    cmd wifi status 2>/dev/null | sed -n 's/.*Rx Link speed: \([0-9][0-9]*\)Mbps.*/\1/p' | head -n 1
}

get_gw() {
    ip route show table all 2>/dev/null | awk '/^default via / && /dev wlan0/ {print $3; exit}'
}

is_tether_active() {
    ip -4 -o addr show 2>/dev/null | grep -qE '^[0-9]+:[[:space:]]+(ap[0-9]+|softap[0-9]+|ap_br_ap[0-9]+|p2p[0-9]+|p2p-p2p[0-9]+-|p2p-wlan[0-9]+-|rndis[0-9]+|usb[0-9]+)'
}

probe_lan_burst() {
    gw="$(get_gw)"
    [ -n "$gw" ] && ping -c 20 -i 0.03 -s 1400 -W 1 "$gw" >/dev/null 2>&1 || true
}

# 等待开机完成与 Wi-Fi 服务就绪
i=0
while [ "$(getprop sys.boot_completed)" != "1" ] && [ "$i" -lt 120 ]; do
    sleep 2
    i=$((i + 1))
done
i=0
until cmd wifi status >/dev/null 2>&1; do
    sleep 2
    i=$((i + 1))
    [ "$i" -gt 60 ] && break
done

# 单实例保护
if [ -f "$PIDFILE" ]; then
    oldpid="$(cat "$PIDFILE" 2>/dev/null)"
    if [ -n "$oldpid" ] && [ "$oldpid" != "$$" ] && kill -0 "$oldpid" 2>/dev/null; then
        kill -9 "$oldpid" 2>/dev/null
        sleep 1
    fi
fi
echo "$$" > "$PIDFILE"

apply_mtk_cam
log_msg "STARTED pid=$$ cam=1 tether_guard=1 rx_mbps=$(get_rx_mbps)"
last_recover=0

while true; do
    if ip -4 addr show wlan0 2>/dev/null | grep -q 'inet '; then
        apply_mtk_cam
        rate="$(get_rx_mbps)"
        if [ -n "$rate" ] && [ "$rate" -gt 0 ] && [ "$rate" -lt "$LOW_RATE_MBPS" ]; then
            apply_mtk_cam
            probe_lan_burst
            sleep 2
            rate2="$(get_rx_mbps)"
            if [ -n "$rate2" ] && [ "$rate2" -gt 0 ] && [ "$rate2" -lt "$LOW_RATE_MBPS" ]; then
                if is_tether_active; then
                    log_msg "INFO tether/repeater active, skip wifi reset (rx_mbps=${rate}->${rate2})"
                else
                    now="$(date +%s)"
                    elapsed=$((now - last_recover))
                    if [ "$elapsed" -ge "$COOLDOWN" ]; then
                        log_msg "WARN stuck downlink rx_mbps=${rate}->${rate2}, resetting wifi"
                        cmd wifi set-wifi-enabled disabled >/dev/null 2>&1
                        sleep 2
                        cmd wifi set-wifi-enabled enabled >/dev/null 2>&1
                        sleep 8
                        apply_mtk_cam
                        probe_lan_burst
                        last_recover="$(date +%s)"
                        log_msg "RECOVERED rx_mbps=$(get_rx_mbps)"
                    fi
                fi
            fi
        fi
    fi
    sleep "$CHECK_INTERVAL"
done
