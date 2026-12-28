# 把 Root 安卓手机变成随身透明代理路由器 (`android-travel-proxy-router`)

> **纯中文小白保姆级实战手册 · 流量原理全图解 + 从 0 安装部署 + 零泄露核验 + 10 大真实踩坑速查**
> 适用环境：Android 10–16 已 Root 手机（Magisk / KernelSU / APatch）+ `FlClash`（Mihomo 内核）+ `Mygod/VPNHotspot`

---

## 一、这是做什么的？为什么外出不要折腾「同 Wi-Fi 改网关当旁路由」？

很多人家里用软路由/斐讯 N1 当旁路由很顺手，出门住酒店、去咖啡厅或出差时，第一反应就是：**“能不能让我的安卓手机连酒店 Wi-Fi，其他设备把网关改成手机 IP 来科学上网？”**

实际在外出场景下，**「同 Wi-Fi 手改网关」其实是坑最多的下策**：

| 常见坑点 | 为什么会翻车？ | 本方案（随身透明代理路由器）怎么解决？ |
| :--- | :--- | :--- |
| **1. 公共 Wi-Fi AP 隔离（一票否决）** | 酒店、机场、咖啡厅、公司访客 Wi-Fi 大多开启了客户端隔离，同 Wi-Fi 下设备之间**根本 ping 不通**，改网关直接断网 | 手机自己开**无线中继 / 热点 / USB 共享**，建立独立子网，**完全无视上级 Wi-Fi 的 AP 隔离** |
| **2. 单频 Wi-Fi 折返吞吐腰斩** | 数据包走 `设备 → 酒店 AP → 手机 → 酒店 AP → 外网`，空口翻倍损耗 | 减少无效同频回环；连笔记本时甚至支持 **USB 线共享 (`rndis0`)**，零无线损耗还顺便给手机充电 |
| **3. 酒店网页认证 + 设备数限制** | Switch、Apple TV、平板很难弹 Captive Portal 认证页，且酒店常限制 2 台设备 | **只需要手机自己认证一次**，身后连多少设备全部免认证直接上网 |
| **4. 每次换网都要手改 IP/网关/DNS** | 换个地方就要每台设备重配静态 IP，非常折腾 | **零配置无感连接**：iPhone / 电脑 / iPad / Switch 像连普通 Wi-Fi 一样连上即可直接科学上网 |

### 外出“一拖多科学上网” 4 条方案横向对比

| 方案 | 原理 | 优点 | 局限 / 适用人群 |
| :--- | :--- | :--- | :--- |
| **⭐ 路线 A1（本手册主推）**<br>**`FlClash` + `VPN Hotspot` (Root)** | 手机开 `FlClash` 代理 + `VPN Hotspot` 把中继/热点/USB 流量精准引流进 `tun0` | **零新增硬件、5 分钟落地、可视化开关、平时在家关闭零干扰**，支持无线中继 + 热点 + USB 共享 | 需要手机已 Root；单射频无线中继实测带宽约 50–120 Mbps（办公/刷 4K 足够） |
| **路线 A2（极客进阶）**<br>Magisk `Box for Root` / `Surfing` + `mihomo` TPROXY | 底层 `iptables TPROXY` 透明代理，不占 Android VPN 通道 | 转发效率极高，可接管本机 + 热点 + 局域网 | 回家若已有旁路由必须记得停模块防套娃；老内核切网偶发策略路由重置 |
| **路线 B（免 Root 应急）**<br>`FlClash` 开「允许局域网」 | 其他设备手动填 HTTP/SOCKS5 代理 `手机IP:7890` | 免 Root、0 风险 | 怕 AP 隔离；不支持 UDP / Switch / 不认系统代理的软件 |
| **路线 C（高频差旅硬件解）**<br>便携路由器（如 GL.iNet MT3000） | 独立硬件 WISP 中继酒店 Wi-Fi + OpenClash / Tailscale | 双频 Wi-Fi 6 高吞吐、不耗手机电 | 需额外购买硬件（约 ¥400–500） |

> **安全与零泄露声明**：本仓库不含任何真实密码、邮箱、Token、订阅链接、私人局域网 IP、真实 MAC 或个人 Wi-Fi 名称。文中所有地址均为标准内网/脱敏示例，已通过 `scripts/scan_secrets.sh` 自动零泄露审计（`SECRET_AUDIT=0`）。

---

## 二、小白也能秒懂：流量到底是怎么走的？（全链路图解）

### 1. 一句话大白话理解

成功配置后，这台 Root 安卓手机其实**一人分饰三角**，等效于把你家里的「主路由 + 旁路由」塞进了口袋：
* **无线中继 / 热点网卡（`p2p0` 或 `ap0`）+ `dnsmasq` + `VPN Hotspot`** = 扮演**迷你主路由**（发 Wi-Fi、给下联设备分 IP、拦截 DNS、做 NAT 和策略引流）；
* **虚拟网卡 `tun0` + `FlClash`** = 扮演**透明旁路由内核**（收包、按规则分流国内直连/海外代理、加密转发）；
* **手机原本的 `wlan0`（酒店 Wi-Fi）或 5G 流量卡** = 扮演**路由器 WAN 口**。

---

### 2. 数据包全链路流向图（以 iPhone 访问 Google 为例）

```mermaid
flowchart TB
  C["下联设备（iPhone / 电脑 / Switch）\n自动获取 IP：192.168.49.x\n默认网关 & DNS：192.168.49.1"]

  subgraph PHONE["Root 安卓手机（随身透明代理路由器）"]
    AP["① 接收网卡：p2p0 / ap0 / rndis0\nIP：192.168.49.1/24\n（必须关闭 BPF 硬件卸载，逼包进入内核栈）"]
    DNS["② nat / PREROUTING\nvpnhotspot_dns_nat\n拦截 UDP/TCP 53 DNS 查询防污染"]
    RULE["③ 策略路由 ip rule（核心魔法）\npriority 20700: iif p2p0 lookup tun0\n把外部进来的包强行拐进 tun0 表"]
    FWD["④ filter / FORWARD\nvpnhotspot_acl\n抢在系统默认 tetherctrl_FORWARD DROP 前放行"]
    NAT["⑤ nat / POSTROUTING\nvpnhotspot_masquerade\n源 IP 192.168.49.x → 伪装成 198.18.0.1"]
    TUN["⑥ 虚拟网卡 tun0 (198.18.0.1/30)\n把 IP 包交给用户态代理核心"]
    CLASH["⑦ FlClash（Mihomo 内核）\n按规则分流：国内直连 / 海外加密\n出站经 VpnService.protect() 标记绕开 tun0"]
    WAN["⑧ 出口网卡：wlan0（酒店 Wi-Fi）或 5G 蜂窝网\n（排除 VPN Hotspot UID 防死循环）"]
  end

  UP["上级路由 / 酒店 Wi-Fi / 运营商基站"]
  VPS["海外代理节点（Reality / AnyTLS / Hy2 等）"]
  WEB["目标网站（Google / YouTube / GitHub 等）"]

  C -->|"无需任何代理配置"| AP
  AP --> DNS --> RULE --> FWD --> NAT --> TUN --> CLASH --> WAN
  WAN -->|"加密代理流量"| UP --> VPS --> WEB
```

#### 回程数据包怎么准确回到 iPhone？

```text
[Google] ──▶ [海外代理节点] ──▶ [手机 wlan0] ──▶ [FlClash 解密并写回 tun0]
    │
    ├─ ⑨ Linux conntrack 连接跟踪自动做反向 NAT：目的 IP 从 198.18.0.1 还原为 192.168.49.43
    ├─ ⑩ 命中策略路由 priority 12000：from all iif tun0 lookup local_network
    ▼
[从 p2p0 / ap0 准确发回 iPhone 192.168.49.43]
```

---

### 3. 揭秘：为什么很多人以前一直没搞定？

普通 Linux 软路由开个 `ip_forward=1` 就能转发，但 **Android 系统底层（`netd`）专门设了 4 道拦路虎**，漏破任何一道都会表现为“连上了热点，但还是直连 / 打不开外网 / 直接断网”：

1. **拦路虎 ①：Android 策略路由天然把热点和 VPN 隔离**
   - Android 不用单一的 `main` 路由表，而是靠 `ip rule` 给每个网卡建独立路由表。
   - 手机自身 App 靠 `uidrange` 规则走进 `tun0`；**但热点网卡进来的外部设备数据包没有 Android App UID**，系统默认只配了 `iif ap0 lookup wlan0/ccmni`，天生绕过 VPN。
   - **破局**：`VPN Hotspot` 用 Root 权限强行插入高优先级策略路由 **`20700: from all iif p2p0 lookup tun0`**，直接把流经热点的包拐进 `tun0`。
2. **拦路虎 ②：Android 10+ 的热点 BPF / 硬件转发卸载（最隐蔽的大坑！）**
   - 现代安卓默认开启 `Tethering BPF Offload`：数据包在网卡/eBPF 底层就被直接硬转发给 `wlan0` 发出去了，**根本不会经过 `iptables` 和 `ip rule`**！
   - **破局**：执行 `settings put global tether_offload_disabled 1` 关掉硬件/BPF 卸载，逼迫每一个包老老实实走完整的内核转发链。
3. **拦路虎 ③：`FORWARD` 链默认 `DROP` + 缺少二次 `MASQUERADE`**
   - Android 的 `filter/FORWARD` 链末尾有系统默认规则 `tetherctrl_FORWARD -j DROP`；
   - 且 `FlClash` 的 `tun0` 只认自己网段（`198.18.0.1/30`），如果不做 SNAT 把 `192.168.49.x` 伪装成 `198.18.0.1`，包进了 `tun0` 也回不来。
   - **破局**：`VPN Hotspot` 自动注入 `vpnhotspot_acl`（抢先放行）与 `vpnhotspot_masquerade`（对 `-o tun0` 做源地址伪装）。
4. **拦路虎 ④：DNS 黑洞 & UID 回环死循环**
   - 如果不把 `VPN Hotspot` 本身（例如 UID `10283`）排除出 `FlClash` 的 VPN 代理范围，管理进程与转发规则可能互相咬死；
   - 下联设备的 DNS 请求指向 `192.168.49.1:53`，必须由 `vpnhotspot_dns_nat` 拦截转发，否则会出现“能 ping 通 IP 但打不开网页”。

---

## 三、保姆级零基础部署教程（5 步搞定）

### 部署前准备（只需要 3 样东西）

1. **一台已 Root 的安卓手机**（Android 10–16，已装 Magisk / KernelSU / APatch）。
2. **两个开源 App**：
   - **`FlClash`**（Mihomo 内核代理客户端）：前往 [FlClash Releases](https://github.com/chen08209/FlClash/releases) 下载 `arm64-v8a` 版本安装。
   - **`VPN Hotspot`**（开源 Root 热点代理神器）：前往 [Mygod/VPNHotspot Releases](https://github.com/Mygod/VPNHotspot/releases) 下载 **`mobile-arm64-v8a-release.apk`** 安装（当前最新为 `v3.0.8+`）。
3. **一份你自己的可用代理节点订阅**（Clash / Mihomo YAML 均可）。

> 提示：电脑装了 ADB 可以直接用下面的一键脚本；没有电脑的话，在手机上装个 **Termux** 或 **MT 管理器终端** 执行同样命令也完全一样。

---

### Step 1：底层必做加固（关闭 BPF 卸载 + 电池保活）

> **为什么必做？** 不关 `tether_offload_disabled`，Android 10+ 热点流量会绕过代理直接逃逸；不加电池白名单，锁屏几分钟系统就会杀掉后台导致断网。

#### 方式 A：使用本仓库一键脚本（推荐）

把本仓库的 [`scripts/setup-android-travel-proxy.sh`](scripts/setup-android-travel-proxy.sh) 传到手机执行，或在电脑终端通过 ADB 一行搞定：

* **Windows PowerShell（5.1 / 7 通用）**：
  ```powershell
  (Get-Content -Raw -Encoding UTF8 .\scripts\setup-android-travel-proxy.sh) -replace "`r","" | adb shell "su -c sh"
  ```
* **macOS / Linux**：
  ```bash
  tr -d '\r' < scripts/setup-android-travel-proxy.sh | adb shell "su -c sh"
  ```

#### 方式 B：手工执行（无电脑，手机 Termux 里输入）

```sh
su
# 1. 生死线：关闭热点硬件/BPF 转发卸载
settings put global tether_offload_disabled 1

# 2. 关闭热点 IPv6 共享，防止下联设备 IPv6 绕过代理泄露
settings put system tether_ipv6_feature 0

# 3. 将 FlClash 与 VPN Hotspot 加入 Doze 电池白名单
dumpsys deviceidle whitelist +com.follow.clash
dumpsys deviceidle whitelist +be.mygod.vpnhotspot
cmd appops set com.follow.clash RUN_IN_BACKGROUND allow
cmd appops set be.mygod.vpnhotspot RUN_IN_BACKGROUND allow
```

> 也可以顺手在手机 **「设置 → 开发者选项」** 里确认 **「网络共享硬件加速」** 开关处于**关闭**状态。

---

### Step 2：配置 `FlClash`（3 个必开开关，千万别漏！）

打开手机上的 **FlClash**：

1. **导入订阅并选好节点**：先确保手机自己在**不使用外部旁路由**的网络下，开 FlClash 能正常打开外网。
2. **排除 `VPN Hotspot` 防回环（⚠️ 90% 新手会漏开总开关！）**：
   - 点底部 **「工具」** → **「访问控制」**；
   - 选择 **「黑名单模式（排除所选应用）」**；
   - 在列表里勾选 **`VPN Hotspot`**；
   - **关键确认**：务必把页面**最顶部的「访问控制」总开关打开**！只勾选应用不开总开关是不会生效的。
3. **打开「允许局域网连接」（顺便做 HTTP/SOCKS5 兜底）**：
   - 点底部 **「工具」** → **「基本配置」**（注意：不在「网络」里）；
   - 打开 **「允许局域网连接」**（同页可见混合端口默认 `7890`）。
4. **DNS 设置（遇到“连上热点网页转圈”时看这里）**：
   - 保持 **「工具 → VPN → IPv6」关闭**；
   - 默认配置如果一切正常不用动；若下联设备能 ping 通 IP 但域名打不开，进入 **「工具 → DNS」** 打开顶部 **「覆写 DNS」** 开关，确保模式为 **`redir-host`**（或进入 **「工具 → VPN」** 打开 **「DNS 劫持」**）。

---

### Step 3：配置 `VPN Hotspot`（首次授权 Root）

1. 打开手机上的 **VPN Hotspot**；
2. 弹出 Magisk / KernelSU 授权请求时，点 **「永久允许」**；
3. 点右上角进入 **「设置 (Settings)」**：
   - 保持 **IPv6 共享关闭**；
   - 其余保持默认即可（若遇到某台 iPhone/Windows 提示无网络，可在设置里将上游 DNS 覆盖设为 `1.1.1.1` 或 `8.8.8.8`）。

---

### Step 4：4 种实战用法（按场景直接挑一个用）

#### 场景 ① 酒店 / 咖啡厅有 Wi-Fi（⭐ 最常用 · 无视 AP 隔离 · 只认证一次）

1. 手机先连上酒店 Wi-Fi，在浏览器里完成网页认证；
2. 打开 **FlClash** 启动代理；
3. 打开 **VPN Hotspot** → 开启 **「中继器 (Repeater)」**；
4. 点击中继器卡片右侧的 **二维码图标**，用 iPhone / 另一台手机**直接扫码连接**（Wi-Fi 名称通常为 `DIRECT-xx-你的机型名`）；
5. **下联设备无需改任何网关、DNS 或代理**，连上即全自动科学上网！

> **如果 iPhone 列表里搜不到 `DIRECT-xx-...` 怎么办？**
> * 优先直接用 **iPhone 相机扫 VPN Hotspot 的二维码** 连接；
> * 若部分机型驱动（如部分联发科芯片）对 5GHz Wi-Fi Direct 广播支持不好，直接用下面 **场景 ②**（如果手机支持 `STA+AP` 并发，开系统个人热点时上级 Wi-Fi 不会断开，且发出的是普通 Wi-Fi 名称，任何设备秒搜到！）。

#### 场景 ② 手机用 5G 流量（或支持 `STA+AP` 并发共享 Wi-Fi）

1. 打开手机系统自带的 **「个人热点」**（常见接口名 `ap0` / `softap0` / `wlan2`）；
2. 打开 **FlClash** 启动代理；
3. 打开 **VPN Hotspot** → 在主页接口列表里把 **`ap0`（WLAN 热点）** 后面的开关拨开即可；
4. 其他设备连上你的普通手机热点，即享透明代理。

#### 场景 ③ 外出单独给笔记本电脑用（⚡ 最快最稳 · 零无线损耗 · 顺便充电）

1. 用 Type-C 数据线把手机连到笔记本，在手机上开启 **「USB 网络共享」**（接口名 `rndis0` / `usb0`）；
2. 打开 **FlClash** 启动代理；
3. 打开 **VPN Hotspot** → 把 **`rndis0`（USB 网络共享）** 后面的开关拨开；
4. 笔记本插线即翻墙——哪怕是**公司锁死管理员权限、不让装任何代理软件的办公电脑**也能直接丝滑访问外网！

#### 场景 ④ 家里已有旁路由（OpenClash / HomeProxy）：不开 FlClash 秒变临时透明代理热点（零双层套娃）

如果手机在家平时连着**网关指向旁路由**的 Wi-Fi，临时有访客手机、Switch、电视盒等不方便手动改网关/DNS 的设备想访问外网，**完全不需要打开手机上的 FlClash**（避免“手机 FlClash + 家里旁路由”双层代理套娃）：

* **路径 A（最简 · 无需开定位、无需开 VPN Hotspot）**：前提是手机支持 `STA + AP` 并发且**未开启飞行模式** → 直接打开手机系统自带的 **「个人热点」**，下联设备连上即可。
* **路径 B（手机插海外卡长期开着飞行模式，系统个人热点被置灰时）**：开启系统定位 → 打开 `VPN Hotspot` 的 **「中继器 (Repeater)」**（保持默认的回退上游 `Fallback = 系统默认网络`，不要禁用）。

两种路径的数据流向完全一致：
> 下联设备 → 连手机热点/中继 → 手机 NAT 伪装成自身局域网 IP → 经 `wlan0` 发往家里旁路由网关 → 自动继承旁路由透明分流与 DNS 劫持访问外网。

> **前提提醒**：手机必须保持连接家里指向旁路由的 Wi-Fi（不要切换到蜂窝移动数据），且 `VPN Hotspot` 未手动关闭回退上游（Fallback）。

---

### Step 5：端到端验收——确认 100% 走代理且零泄露

连上一台测试手机（例如 iPhone）并刷几个网页后，在手机 Root 终端或电脑 ADB 运行本仓库的只读验收脚本 [`scripts/verify-proxy-hotspot.sh`](scripts/verify-proxy-hotspot.sh)：

* **Windows PowerShell**：
  ```powershell
  (Get-Content -Raw -Encoding UTF8 .\scripts\verify-proxy-hotspot.sh) -replace "`r","" | adb shell "su -c sh"
  ```
* **macOS / Linux**：
  ```bash
  tr -d '\r' < scripts/verify-proxy-hotspot.sh | adb shell "su -c sh"
  ```

#### 真机实测合格输出样例（已脱敏）

重点盯紧下面 **4 个铁证**，全部命中即代表完美通关：

```text
[PASS] 热点/中继接口已精准引流至 tun 代理表：
  20700: from all iif p2p0 lookup tun0

[vpnhotspot_masquerade（重点看 tun0 增长、wlan0/ccmni 应为 0）]
   pkts bytes target      out     source             destination
      0     0 MASQUERADE  wlan0   192.168.49.0/24    0.0.0.0/0   <-- 直连出口严格为 0（零泄露！）
    110 38718 MASQUERADE  tun0    192.168.49.0/24    0.0.0.0/0   <-- 100% 走 FlClash 隧道！

[vpnhotspot_dns_nat（DNS 拦截计数）]
     77  5180 DNAT        udp dpt:53 to::52682                   <-- DNS 已被接管，无污染！

[PASS] tether_offload_disabled=1
  BPF stats: <empty>                                             <-- BPF 卸载无逃逸！

[PASS] ip rule 已精准跳过 UID 10283，防回环生效
```

---

## 四、怎么彻底关闭？（2 步零残留）

用完想收工，只需按顺序点两下：

1. 先在 **VPN Hotspot** 里关掉 **「中继器」**（或关闭 `ap0` / `rndis0` 开关）—— 它会自动回收 `p2p0` 网卡、`dnsmasq`、策略路由 `20700` 和所有 `iptables` 规则；
2. 再在 **FlClash** 里停止代理 —— 销毁 `tun0`，手机瞬间恢复原状。

> **家里有旁路由的特别提醒**：如果你这台手机在家里的网关平时指向软路由（如 OpenClash/HomeProxy 旁路由），测试时为了避免双层代理套娃可临时把网关改指主路由；测试完回家记得把手机网关改回旁路由，并保持手机上的 FlClash 关闭。
>
> Step 1 做的底层项（`tether_offload_disabled=1` 与电池白名单）在不开热点时**零副作用、零耗电**，永久保留即可，以后出门 3 秒随开随用。

---

## 五、高频踩坑与排障速查表（10 大真实坑点）

| # | 现象 | 根因 | 解决办法 |
| :-: | :--- | :--- | :--- |
| 1 | 下联设备能上网，但查 IP 发现**没走代理**（还是本地 IP） | 没关 Android 热点 BPF 卸载，流量直接抄近道走 `wlan0`/`5G` 了 | 执行 `settings put global tether_offload_disabled 1` 并重启热点 |
| 2 | 在 FlClash 里排除了 `VPN Hotspot`，但一开就回环断网 | 勾选了黑名单，却**忘了开「访问控制」页面顶部的总开关** | 进 `FlClash → 工具 → 访问控制`，打开最上方开关，再用验收脚本确认 `ip rule` 跳过其 UID |
| 3 | 在 FlClash 里找不到「允许局域网」开关 | 新版 FlClash（0.9.x）不在「网络」里 | 正确路径：**`工具 → 基本配置 → 允许局域网连接`** |
| 4 | 连上热点能 ping 通外网 IP，但**网页打不开/转圈** | `Fake-IP` 与下联设备 DNS 冲突，或 DNS 未正确劫持 | 进 `FlClash → 工具 → DNS` 打开「覆写 DNS」切为 **`redir-host`**，或在 `VPN` 里开 **DNS 劫持** |
| 5 | 开了「无线中继 (Repeater)」，但 iPhone Wi-Fi 列表搜不到 | ① 名字叫 `DIRECT-xx-机型名` 没注意；② 部分联发科/国产驱动的 5GHz P2P 广播不兼容 iOS 扫描 | 先尝试用 iPhone 相机直接**扫 VPN Hotspot 的二维码**；仍不行则改用**系统标准热点 `ap0` + VPN Hotspot 勾选 `ap0`** |
| 6 | 手机一息屏，下联设备就断流或网速暴跌到几百 KB | ColorOS / MIUI 等国产系统 Doze 杀后台，或联发科 Wi-Fi 芯片休眠锁死 6Mbps | 按 Step 1 加电池白名单；若遇联发科息屏掉速问题，可参考本仓库 [`scripts/wifi_rx_guard_tether_safe.sh`](scripts/wifi_rx_guard_tether_safe.sh)（内置热点活跃检测，绝不在开中继时误重置 Wi-Fi 踢人下线） |
| 7 | 酒店 Wi-Fi 连上去打不开认证页面 | 先开了代理再连酒店 Wi-Fi，导致 Captive Portal 域名被代理劫持 | **先关 FlClash → 手机连酒店 Wi-Fi 过网页认证 → 再开 FlClash → 最后开 VPN Hotspot** |
| 8 | 点开「无线中继 (Repeater)」**必须打开系统定位**，关定位就报错或拉不起来 | 无线中继底层调用 Android Wi-Fi Direct（`WifiP2pManager`），Android 9+ 系统服务 `WifiP2pService` 把 P2P 建组与 MAC 扫描划为位置敏感接口，**关定位时系统直接拒绝 `createGroup()`**（并非 App 采集隐私） | ① 继续用中继器：打开系统定位开关并授予 `VPN Hotspot` 位置/附近设备权限；<br>② **免开定位替代**：若设备支持 `STA + AP` 并发，直接改用**系统自带「个人热点」**（需代理时再在 `VPN Hotspot` 中勾选 `ap0` 网卡），无需开定位 |
| 9 | 手机支持 `STA + AP` 并发且连着 Wi-Fi，但系统自带**「个人热点」按钮是灰色的**点不了 | 手机开启了**飞行模式（`airplane_mode_on=1`）**，ColorOS / MIUI 等系统 UI 会强制置灰系统个人热点入口 | ① **想免开定位用标准热点**：关闭飞行模式即可立即解锁系统个人热点（建议同时关闭移动数据与数据漫游）；<br>② **插有外卡必须保持飞行模式防误漫游**：保持飞行模式，改用「开定位 + `VPN Hotspot` 无线中继」（P2P 不受飞行模式置灰限制） |
| 10 | 闲置手机 7×24 插电挂机配合 Magisk **`ACC` 真旁路护电**时，电量偶发一路充到 100%，或切低上限后仍停在 100% 不掉电 | ① **切低上限后停在 100% 属于正常现象**：真旁路（`allow_idle_above_pcap=true`）停充后电池电流为 `0 mA`（`Not charging / Idle`），插电几乎不耗电；<br>② **偶发漏充到 100%**：`config.txt` 中 `chargingSwitch` 末尾**未加 `--` 锁定**，ACC 处于自动轮换模式，偶发电流读数波动会自动切到同目录无效节点（如 OPPO/OPLUS 驱动下的 `stop_charging_enable`） | ① 拔掉充电线放电到目标上限以下再插回即可重新锁区；<br>② 验证好真旁路有效开关后，务必用 **`--` 永久锁死开关**（如 OPPO/OPLUS 执行 `acc -s s="/sys/devices/virtual/oplus_chg/battery/mmi_charging_enable 1 0 --"`），禁止 ACC 自动换开关；排查时**切勿直接 `cat` 遍历整个厂商 `oplus_chg` sysfs 目录**，部分调试节点读取可能触发内核软重启 |

---

## 六、仓库文件目录

```text
android-travel-proxy-router/
├── README.md                              # 本保姆级教程（原理图解 + 部署 + 验收 + 排障）
├── LICENSE                                # MIT 开源协议
└── scripts/
    ├── setup-android-travel-proxy.sh      # 一键底层前置配置（关 BPF 卸载 / 禁 IPv6 / Doze 白名单）
    ├── verify-proxy-hotspot.sh            # 一键只读端到端验收脚本（查路由 / NAT 零泄露 / DNS / BPF）
    ├── wifi_rx_guard_tether_safe.sh       # 可选：联发科 CAM 常醒 + 热点防误重置守卫模板
    └── scan_secrets.sh                    # 仓库零泄露安全自检脚本
```

如果这份实战手册帮你打通了折腾很久的「安卓随身透明代理路由器」，欢迎点个 ⭐ Star！
