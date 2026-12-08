#!/bin/bash
# ================================================
# diy-part1.sh —— 拉取/清理编译所需的第三方包
# 运行目录：上游源码根目录；时机：feeds install 之后、加载 .config 之前
#
# 本仓库固定动作：
#   1. mwan3 nftables 版（dl12345 移植）→ package/custom/mwan3-nft
#   2. luci-app-mwan3-nft（dl12345）     → package/custom/luci-app-mwan3-nft
#   3. 移除 feeds 里的老 iptables 版 mwan3 与 luci-app-mwan3，避免包名冲突
#   4. nikki / mihomo-meta / luci-app-nikki → package/custom/nikki-feed
#   5. easytier-noweb / luci-app-easytier  → package/custom/easytier-feed
#   6. 预置 files/ 覆盖层（组播拦截等）由 prepare-config.sh 复制
# ================================================

set -u

PKG_DIR="package/custom"
mkdir -p "$PKG_DIR"

echo "================ diy-part1.sh 开始 ================"

# ---------- 0. 移除 feeds 中的老 iptables 版 mwan3 ----------
# 关键：mwan3 包名在 nft 版与 iptables 版中同为 "mwan3"，
# 只要老版还在 feeds 里，就会和 package/custom/mwan3-nft 抢同一个包名，
# 编译时可能静默装成 iptables 版。
for d in feeds/packages/net/mwan3 feeds/luci/applications/luci-app-mwan3; do
  if [ -d "$d" ]; then
    rm -rf "$d"
    echo "✅ 已移除老 iptables 版：$d"
  fi
done
for l in package/feeds/packages/mwan3 package/feeds/luci/luci-app-mwan3; do
  [ -e "$l" ] && { rm -f "$l"; echo "✅ 已清理软链：$l"; }
done

# 复查：feeds 里不能还有 mwan3 残留
if find package/feeds -maxdepth 3 -name 'mwan3*' 2>/dev/null | grep -q .; then
  echo "::warning::package/feeds 下仍有 mwan3 残留，检查："
  find package/feeds -maxdepth 3 -name 'mwan3*' 2>/dev/null
fi

# ---------- 通用：克隆单包到 package/custom ----------
clone_pkg() {
  local name="$1" url="$2" br="$3" sub="$4"
  local tmp src=""
  tmp="$(mktemp -d)/src"

  if [ -n "$br" ]; then
    git clone --depth 1 -b "$br" "$url" "$tmp" >/dev/null 2>&1 || { echo "::warning::$name 拉取失败，跳过"; rm -rf "$(dirname "$tmp")"; return 0; }
  else
    git clone --depth 1 "$url" "$tmp" >/dev/null 2>&1 || { echo "::warning::$name 拉取失败，跳过"; rm -rf "$(dirname "$tmp")"; return 0; }
  fi

  if [ -n "$sub" ] && [ -f "$tmp/$sub/Makefile" ]; then
    src="$tmp/$sub"
  elif [ -f "$tmp/$name/Makefile" ]; then
    src="$tmp/$name"
  elif [ -f "$tmp/Makefile" ]; then
    src="$tmp"
  fi

  if [ -z "$src" ]; then
    echo "::warning::$name 未找到 Makefile，跳过"
    rm -rf "$(dirname "$tmp")"
    return 0
  fi

  rm -rf "$PKG_DIR/$name"
  cp -r "$src" "$PKG_DIR/$name"
  rm -rf "$PKG_DIR/$name/.git"
  echo "✅ $name -> $PKG_DIR/$name"
  rm -rf "$(dirname "$tmp")"
}

# ---------- 1. mwan3 nftables 版 ----------
clone_pkg "mwan3-nft" "https://github.com/dl12345/mwan3" "openwrt-25.12" ""

# ---------- 2. luci-app-mwan3 (nft 版界面) ----------
# 目录名带 -nft，luci.mk 会用目录名当包名 → luci-app-mwan3-nft
clone_pkg "luci-app-mwan3-nft" "https://github.com/dl12345/luci-app-mwan3" "openwrt-25.12" ""

# luci.mk 的相对路径在本树里算不到，改成绝对路径
if [ -f "$PKG_DIR/luci-app-mwan3-nft/Makefile" ]; then
  sed -i 's|^include \.\./\.\./luci\.mk|include $(TOPDIR)/feeds/luci/luci.mk|' \
    "$PKG_DIR/luci-app-mwan3-nft/Makefile"
  grep -q 'feeds/luci/luci.mk' "$PKG_DIR/luci-app-mwan3-nft/Makefile" \
    && echo "✅ luci-app-mwan3-nft: luci.mk 路径已修正" \
    || echo "::warning::luci-app-mwan3-nft: luci.mk 路径修正失败"
fi

# ---------- 3. nikki（mihomo 内核，多包仓库） ----------
NIKKI_DIR="$PKG_DIR/nikki-feed"
rm -rf "$NIKKI_DIR"
if git clone --depth 1 https://github.com/nikkinikki-org/OpenWrt-nikki.git "$NIKKI_DIR" >/dev/null 2>&1; then
  rm -rf "$NIKKI_DIR/.git"
  echo "✅ nikki feed -> $NIKKI_DIR"
else
  echo "::warning::nikki 拉取失败"
fi

# ---------- 4. EasyTier（noweb 变体：core + cli，无 8.6MB web） ----------
ET_DIR="$PKG_DIR/easytier-feed"
rm -rf "$ET_DIR"
mkdir -p "$ET_DIR"
if git clone --depth 1 https://github.com/EasyTier/luci-app-easytier.git "$ET_DIR" >/dev/null 2>&1; then
  rm -rf "$ET_DIR/.git"
  echo "✅ easytier feed -> $ET_DIR（使用 easytier-noweb 子包）"
else
  echo "::warning::easytier 拉取失败"
fi

# ---------- 5. 自检：确认关键包源码都在 ----------
echo "---- 关键包源码自检 ----"
for p in mwan3-nft luci-app-mwan3-nft nikki-feed/nikki mihomo-meta easytier-feed/easytier-noweb; do
  if [ -f "$PKG_DIR/$p/Makefile" ]; then
    echo "OK   $p"
  else
    echo "::warning::缺少 $PKG_DIR/$p/Makefile"
  fi
done

# ---------- 6. 修正 yq 包定义（避免 19MB 示例二进制混入固件） ----------
# yq 的 module 根目录本身就是 main 包，但 examples/ 下还有另一个 main
# （examples/library）。默认 GO_PKG/... 会把示例也编译出来，而
# golang-build.sh 的 install_bin 用 `install $GO_BUILD_BIN_DIR/*`，
# 于是 examples/library 也会被打进固件，白白多吃十几 MB。
YQ_MK="feeds/packages/utils/yq/Makefile"
if [ -f "$YQ_MK" ] && ! grep -q 'GO_PKG_BUILD_PKG:=github.com/mikefarah/yq/v4' "$YQ_MK"; then
  sed -i '/^include \$(INCLUDE_DIR)\/package.mk/i\
# 只编译 yq 主程序，不要 examples/library（会把示例二进制装进固件）\
GO_PKG_BUILD_PKG:=github.com/mikefarah/yq/v4\n' "$YQ_MK"
  echo "✅ yq: GO_PKG_BUILD_PKG 已收紧为单 main 包"
else
  echo "ℹ️ yq 包定义无需修改"
fi

echo "================ diy-part1.sh 完成 ================"
