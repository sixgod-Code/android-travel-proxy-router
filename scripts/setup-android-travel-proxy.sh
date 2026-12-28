#!/system/bin/sh
# setup-android-travel-proxy.sh
# 一键完成 Android Root 手机随身透明代理热点底层前置配置
# 适用：Android 10-16 + Magisk / KernelSU / APatch + FlClash + Mygod/VPNHotspot
# 用法（在手机 Root 终端执行，或通过电脑 ADB 管道传入 `adb shell "su -c sh"`）：
#   sh setup-android-travel-proxy.sh

set -e

echo "=========================================="
echo "  Android 随身透明代理路由器 · 底层前置配置"
echo "=========================================="

# 1. 检查 Root 权限
if [ "$(id -u)" != "0" ]; then
    echo "[ERROR] 请使用 Root 权限运行本脚本（su -c 'sh $0'）" >&2
    exit 1
fi

echo "[INFO] 系统版本: Android $(getprop ro.build.version.release) (SDK $(getprop ro.build.version.sdk))"
echo "[INFO] 内核版本: $(uname -r) ($(uname -m))"

# 2. 检查硬件 STA+AP 并发支持（只读提示）
if dumpsys wifi 2>/dev/null | grep -q "STA + AP Concurrency Supported: true"; then
    echo "[PASS] 硬件支持 STA + AP 并发（可边连酒店 Wi-Fi 边开热点/中继）"
else
    echo "[WARN] 未检测到明确 STA+AP 并发标记，连 Wi-Fi 时优先使用 VPN Hotspot 中继器（Repeater）或 USB 共享"
fi

# 3. 关闭热点 BPF / 硬件转发卸载（生死线：防止流量绕过 iptables 逃逸直连）
settings put global tether_offload_disabled 1
offload_val="$(settings get global tether_offload_disabled)"
echo "[PASS] 已设置 tether_offload_disabled=${offload_val}（关闭热点硬件/BPF 卸载）"

# 4. 禁用热点 IPv6 共享（防止下联设备 IPv6 绕过代理泄露）
settings put system tether_ipv6_feature 0 2>/dev/null || true
echo "[PASS] 已尝试禁用热点 IPv6 共享（防 IPv6 泄露）"

# 5. 将 FlClash 与 VPN Hotspot 加入 Doze 电池白名单并放行后台运行
for pkg in com.follow.clash be.mygod.vpnhotspot; do
    if pm path "$pkg" >/dev/null 2>&1; then
        dumpsys deviceidle whitelist +"$pkg" >/dev/null 2>&1 || true
        cmd appops set "$pkg" RUN_IN_BACKGROUND allow 2>/dev/null || true
        cmd appops set "$pkg" RUN_ANY_IN_BACKGROUND allow 2>/dev/null || true
        echo "[PASS] 已为 ${pkg} 配置电池 Doze 白名单与后台运行放行"
    else
        echo "[WARN] 未检测到已安装应用: ${pkg}（安装后再补跑本脚本即可）"
    fi
done

# 6. 核验输出
echo ""
echo "=== 当前关键状态核验 ==="
echo "tether_offload_disabled = $(settings get global tether_offload_disabled)"
echo "Doze 白名单命中:"
dumpsys deviceidle whitelist 2>/dev/null | grep -E "com.follow.clash|be.mygod.vpnhotspot" || echo "  (暂无，请先安装对应 App)"
echo ""
echo "[DONE] 底层前置配置完成！下一步请在手机上完成 FlClash 与 VPN Hotspot 界面设置。"
