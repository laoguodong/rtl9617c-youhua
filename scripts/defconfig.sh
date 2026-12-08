#!/usr/bin/env bash
# Run make defconfig once, then verify:
#   1. target/subtarget/profile 正确且唯一
#   2. 必装组件全部 =y（清单驱动）
#   3. 禁装组件全部未选中（含无线全家桶、iptables 老 mwan3、重型插件）
#   4. dnsmasq 没有被 defconfig 自动勾回（必须是 dnsmasq-full）
set -euo pipefail

SRC="${1:-$(pwd)}"
cd "$SRC"

make defconfig

FAIL=0
err()  { echo "::error::$*"; FAIL=1; }
warn() { echo "::warning::$*"; }

# ---------- 1. 平台与机型 ----------
grep -q '^CONFIG_TARGET_rtl9617c=y' .config \
  || err "目标平台未选中 CONFIG_TARGET_rtl9617c"
grep -q '^CONFIG_TARGET_rtl9617c_generic=y' .config \
  || err "Subtarget 未选中 CONFIG_TARGET_rtl9617c_generic"

N=$(grep -c '^CONFIG_TARGET_rtl9617c_generic_DEVICE_.*=y' .config || true)
if [ "$N" -ne 1 ]; then
  err "应只选中 1 个机型，实际 $N 个"
  grep '^CONFIG_TARGET_rtl9617c_generic_DEVICE_' .config || true
fi
echo "机型: $(grep '^CONFIG_TARGET_rtl9617c_generic_DEVICE_.*=y' .config || echo 未选中)"

# ---------- 2. 必装组件 ----------
NEED=(
  PACKAGE_rtl9617c-pon-control
  PACKAGE_luci-app-rtl9617c-pon
  PACKAGE_firewall4
  PACKAGE_nftables-json
  PACKAGE_kmod-nft-offload
  PACKAGE_kmod-nft-tproxy
  PACKAGE_kmod-tun
  PACKAGE_kmod-nft-bridge
  PACKAGE_kmod-zram
  PACKAGE_zram-swap
  PACKAGE_kmod-nf-conntrack-netlink
  PACKAGE_conntrack
  PACKAGE_dnsmasq-full
  PACKAGE_dnsmasq_full_nftset
  PACKAGE_ip-full
  PACKAGE_ucode
  PACKAGE_keepalived
  PACKAGE_luci-app-keepalived
  PACKAGE_smartdns
  PACKAGE_luci-app-smartdns
  PACKAGE_ddns-scripts
  PACKAGE_luci-app-ddns
  PACKAGE_ddns-scripts-dnspod
  PACKAGE_nikki
  PACKAGE_luci-app-nikki
  PACKAGE_mihomo-meta
  PACKAGE_frpc
  PACKAGE_luci-app-frpc
  PACKAGE_easytier-noweb
  PACKAGE_luci-app-easytier
  PACKAGE_curl
  PACKAGE_ca-bundle
  PACKAGE_openssh-sftp-server
  PACKAGE_htop
  PACKAGE_iperf3
)
MISSING=()
for s in "${NEED[@]}"; do
  grep -q "^CONFIG_${s}=y$" .config || MISSING+=("$s")
done
if [ ${#MISSING[@]} -gt 0 ]; then
  err "以下必装组件未选中: ${MISSING[*]}"
else
  echo "必装组件校验通过（${#NEED[@]} 项）"
fi

# ---------- 3. dnsmasq 必须只有 full 一个 ----------
if grep -q '^CONFIG_PACKAGE_dnsmasq=y' .config; then
  err "dnsmasq（默认版）被勾选，会与 dnsmasq-full 冲突"
fi
if ! grep -q '^CONFIG_PACKAGE_dnsmasq-full=y' .config; then
  err "dnsmasq-full 未选中"
fi
echo "dnsmasq 家族: $(grep -E '^CONFIG_PACKAGE_dnsmasq=' .config | tr '\n' ' ')"

# ---------- 4. mwan3 必须是 nft 版 ----------
if grep -q '^CONFIG_PACKAGE_mwan3=y' .config; then
  echo "mwan3 已选中"
else
  err "mwan3 未选中"
fi
if [ -f package/custom/mwan3-nft/Makefile ]; then
  V=$(sed -n 's/^PKG_VERSION:=//p' package/custom/mwan3-nft/Makefile | head -1)
  echo "mwan3 源码版本: $V"
  case "$V" in
    3.*) echo "✅ mwan3 为 nftables 版（3.x）" ;;
    *)   err "mwan3 版本 $V 不是 nftables 版（应为 3.x）" ;;
  esac
else
  err "缺少 package/custom/mwan3-nft，mwan3 可能来自 iptables 老版"
fi
if grep -q '^CONFIG_PACKAGE_luci-app-mwan3-nft=y' .config; then
  echo "luci-app-mwan3-nft 已选中"
else
  warn "luci-app-mwan3-nft 未选中（界面缺失，但包本身可用）"
fi

# ---------- 5. 禁装组件 ----------
BAN=(
  PACKAGE_wpad PACKAGE_wpad-basic PACKAGE_wpad-mbedtls
  PACKAGE_hostapd PACKAGE_hostapd-basic PACKAGE_hostapd-common
  PACKAGE_iw PACKAGE_iwinfo PACKAGE_kmod-mac80211
  PACKAGE_easytier
  PACKAGE_natmap
  PACKAGE_adguardhome PACKAGE_luci-app-adguardhome
  PACKAGE_luci-app-passwall PACKAGE_luci-app-passwall2 PACKAGE_luci-app-openclash
  PACKAGE_python3 PACKAGE_python3-base
  PACKAGE_nginx
  PACKAGE_samba4-server PACKAGE_luci-app-samba4
  PACKAGE_transmission-daemon PACKAGE_luci-app-transmission
  PACKAGE_tailscale PACKAGE_zerotier
  PACKAGE_qmodem PACKAGE_luci-app-qmodem-next
)
HIT=()
for s in "${BAN[@]}"; do
  grep -q "^CONFIG_${s}=y$" .config && HIT+=("$s")
done
if [ ${#HIT[@]} -gt 0 ]; then
  err "以下禁装组件被选中: ${HIT[*]}"
else
  echo "禁装组件校验通过（${#BAN[@]} 项全部未选中）"
fi

# ---------- 6. 组播拦截预置文件 ----------
M="files/usr/share/nftables.d/ruleset-pre/88-moss-mcast.nft"
[ -f "$M" ] && echo "✅ 组播拦截规则已就位" || err "缺少 $M"

# ---------- 7. 主题数量 ----------
TC=$(grep -c '^CONFIG_PACKAGE_luci-theme-.*=y' .config || true)
echo "启用主题数: $TC"
[ "$TC" -le 2 ] || warn "主题数 $TC 偏多，占用 NAND"

if [ "$FAIL" -ne 0 ]; then
  echo "::error::配置校验未通过"
  exit 1
fi
echo "✅ 配置校验全部通过"
