#!/system/bin/sh
# verify-proxy-hotspot.sh
# 一键端到端只读验收脚本：确认下联设备流量 100% 走 tun0 代理且零直连/零 BPF 逃逸
# 用法：su -c 'sh verify-proxy-hotspot.sh'

if [ "$(id -u)" != "0" ]; then
    echo "[ERROR] 请使用 Root 权限运行本脚本（su -c 'sh $0'）" >&2
    exit 1
fi

echo "=========================================="
echo "  Android 随身透明代理路由器 · 实时验收体检"
echo "=========================================="

echo ""
echo "--- 1. 活跃 IPv4 网络接口 ---"
ip -4 -o addr show

echo ""
echo "--- 2. 上游默认路由 ---"
ip route show table all | grep "^default via" | head -n 5

echo ""
echo "--- 3. 已连接下联设备（ARP/邻居表）---"
clients="$(ip neigh show 2>/dev/null | grep -E ' (p2p[0-9]+|p2p-|ap[0-9]+|softap[0-9]+|rndis[0-9]+|usb[0-9]+) ' | grep -vE 'FAILED|INCOMPLETE')"
if [ -n "$clients" ]; then
    echo "$clients"
else
    echo "(当前未检测到已接入的下联终端；请先开启热点/中继并连接测试设备)"
fi

echo ""
echo "--- 4. 关键策略路由（ip rule）---"
if ip rule | grep -qE "iif (p2p|ap|softap|rndis|usb).*lookup tun"; then
    echo "[PASS] 热点/中继接口已精准引流至 tun 代理表："
    ip rule | grep -E "iif (p2p|ap|softap|rndis|usb)|iif tun|20700|20800|20900"
else
    echo "[INFO] 暂未发现活跃的热点→tun 策略路由（未开启分享或 VPN 未启动）"
fi

echo ""
echo "--- 5. 防火墙转发与 NAT 计数器（核心：检查是否 100% 走 tun0）---"
echo "[FORWARD 链]"
iptables -L FORWARD -n -v 2>/dev/null | head -n 10

if iptables -t nat -L vpnhotspot_masquerade -n -v >/dev/null 2>&1; then
    echo ""
    echo "[vpnhotspot_masquerade（重点看 tun0 增长、wlan0/ccmni 应为 0）]"
    iptables -t nat -L vpnhotspot_masquerade -n -v
else
    echo "[INFO] 当前未挂载 vpnhotspot_masquerade 链"
fi

if iptables -t nat -L vpnhotspot_dns_nat -n -v >/dev/null 2>&1; then
    echo ""
    echo "[vpnhotspot_dns_nat（DNS 拦截计数）]"
    iptables -t nat -L vpnhotspot_dns_nat -n -v
fi

echo ""
echo "--- 6. BPF 硬件卸载逃逸核查 ---"
offload_val="$(settings get global tether_offload_disabled)"
if [ "$offload_val" = "1" ]; then
    echo "[PASS] tether_offload_disabled=1"
else
    echo "[WARN] tether_offload_disabled=${offload_val}（建议设为 1，否则热点流量可能绕过 iptables）"
fi
dumpsys tethering 2>/dev/null | grep -A 8 "BPF offload:" | grep -E "BPF stats:|Forwarding stats:|<empty>" -A 1 | head -n 10

echo ""
echo "--- 7. FlClash 排除 VPN Hotspot（防回环）自检 ---"
vpnhotspot_uid="$(dumpsys package be.mygod.vpnhotspot 2>/dev/null | awk -F= '/userId=/{print $2; exit}')"
if [ -n "$vpnhotspot_uid" ]; then
    echo "VPN Hotspot UID = ${vpnhotspot_uid}"
    if ip rule | grep -q "uidrange.*lookup tun"; then
        prev_uid=$((vpnhotspot_uid - 1))
        next_uid=$((vpnhotspot_uid + 1))
        if ip rule | grep -q "uidrange 0-${prev_uid} lookup tun" && ip rule | grep -q "uidrange ${next_uid}-"; then
            echo "[PASS] ip rule 已精准跳过 UID ${vpnhotspot_uid}，防回环生效"
        else
            echo "[WARN] 似乎未排除 VPN Hotspot（UID ${vpnhotspot_uid}），请检查 FlClash「访问控制」总开关与黑名单"
        fi
    fi
fi

echo ""
echo "=========================================="
echo "  验收完成"
echo "=========================================="
