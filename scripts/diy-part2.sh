#!/bin/bash
# ================================================================
# diy-part2.sh —— 默认值定制（PT1500 联通公网主路由版）
#   1) 时区 CST-8 / Asia/Shanghai
#   2) 无 Wi-Fi 机型：不做任何无线定制
#   3) 固件版本追加作者与构建时间
#   4) 把预置的 files/ 覆盖层（含组播拦截 nft 规则）确认到位
#
# 运行目录：上游源码根目录；时机：.config 已写入、make defconfig 之前。
# ================================================================

set -euo pipefail

FW_AUTHOR="${FW_AUTHOR:-MOSS}"
FW_BUILD_TIME="${FW_BUILD_TIME:-}"
FW_DESC_SUFFIX="${FW_DESC_SUFFIX:-}"

echo "=========================================="
echo "默认值定制 (diy-part2.sh) — PT1500 联通主路由"
echo "作者: $FW_AUTHOR"
echo "=========================================="

# 1. 首次开机生成的 /etc/config/system
CFG="package/base-files/files/bin/config_generate"
if [ -f "$CFG" ]; then
  sed -i "s/option timezone.*/option timezone 'CST-8'/" "$CFG"
  sed -i "s/option zonename.*/option zonename 'Asia\/Shanghai'/" "$CFG"
  echo "✅ config_generate 默认时区 -> CST-8 / Asia/Shanghai"
else
  echo "::warning::未找到 $CFG，跳过"
fi

mkdir -p files/etc/uci-defaults
cat > files/etc/uci-defaults/99-timezone-cn <<'EOF'
#!/bin/sh
uci -q batch <<'UCI'
set system.@system[0].zonename='Asia/Shanghai'
set system.@system[0].timezone='CST-8'
commit system
UCI
exit 0
EOF
chmod +x files/etc/uci-defaults/99-timezone-cn
echo "✅ uci-defaults 时区脚本已写入"

# 2. 无 Wi-Fi 机型：不安装 iw，不做 5G 定制
if [ -f .config ]; then
  sed -i "/^CONFIG_PACKAGE_iw=/d; /^# CONFIG_PACKAGE_iw is not set/d" .config
  echo "# CONFIG_PACKAGE_iw is not set" >> .config
  echo "✅ iw 已显式关闭（本机型无 Wi-Fi）"
fi

# 3. 预置覆盖层自检：组播拦截规则必须在
MCAST="files/usr/share/nftables.d/ruleset-pre/88-moss-mcast.nft"
if [ -f "$MCAST" ]; then
  echo "✅ 组播拦截规则已就位：$MCAST"
  echo "---- 规则内容 ----"
  cat "$MCAST"
  echo "------------------"
  if grep -q 'table bridge moss_mcast' "$MCAST"; then
    echo "✅ 规则为顶层 table（未被嵌进 fw4 表）"
  else
    echo "::warning::规则似乎不是顶层 table 定义，请人工确认"
  fi
else
  echo "::warning::缺少 $MCAST，组播拦截不会生效"
fi

# 4. 固件版本信息：作者 + 构建时间
[ -z "$FW_BUILD_TIME" ] && FW_BUILD_TIME="$(TZ="${TZ:-Asia/Shanghai}" date '+%Y-%m-%d %H:%M')"
VER_CODE="$(sed -n 's/^CONFIG_VERSION_CODE="\(.*\)"$/\1/p' .config 2>/dev/null || true)"
if [ -n "$VER_CODE" ]; then
  DESC_BODY='%D %V %C'
else
  DESC_BODY='%D %V'
fi
[ -z "$FW_DESC_SUFFIX" ] && FW_DESC_SUFFIX="· ${FW_AUTHOR} · ${FW_BUILD_TIME}"

FW_DESC_LINE="DISTRIB_DESCRIPTION='${DESC_BODY} ${FW_DESC_SUFFIX}'"
OSREL_LINE="OPENWRT_RELEASE=\"${DESC_BODY} ${FW_DESC_SUFFIX}\""
export FW_DESC_LINE OSREL_LINE

RELEASE_TPL="package/base-files/files/etc/openwrt_release"
OSREL_TPL="package/base-files/files/usr/lib/os-release"
replace_line() {
  local file="$1" pattern="$2" value="$3"
  if command -v perl >/dev/null 2>&1; then
    REPLACE_FILE="$file" REPLACE_PATTERN="$pattern" REPLACE_VALUE="$value" \
      perl -i -pe 's/$ENV{REPLACE_PATTERN}/$ENV{REPLACE_VALUE}/' "$file"
  else
    REPLACE_FILE="$file" REPLACE_PATTERN="$pattern" REPLACE_VALUE="$value" \
      python3 -c 'import os,re
p=os.environ["REPLACE_FILE"]
s=open(p,encoding="utf-8").read()
s=re.sub(os.environ["REPLACE_PATTERN"],lambda m:os.environ["REPLACE_VALUE"],s,flags=re.M)
open(p,"w",encoding="utf-8").write(s)'
  fi
}

if [ -f "$RELEASE_TPL" ]; then
  replace_line "$RELEASE_TPL" '^DISTRIB_DESCRIPTION=.*' "$FW_DESC_LINE"
  echo "✅ 固件版本 -> $FW_DESC_LINE"
else
  echo "::warning::未找到 $RELEASE_TPL"
fi
if [ -f "$OSREL_TPL" ]; then
  replace_line "$OSREL_TPL" '^OPENWRT_RELEASE=.*' "$OSREL_LINE"
  echo "✅ os-release 已同步"
fi

echo "🎉 diy-part2.sh 完成 (author=$FW_AUTHOR)"
