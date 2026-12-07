#!/usr/bin/env bash
# ================================================================
# mark-old-prerelease.sh —— 把同机型的旧 Release 标记为预发布
# 运行时机：新 Release 上传成功之后
# 效果：最新版本 = 正式版（醒目），历史版本 = 预发布（保留可下载）
#
# 用法：MARK_PREFIX='rtl9617c-youhua-pt1500-h10' \
#       KEEP_TAG='rtl9617c-youhua-pt1500-h10-20261207-1745' \
#       bash scripts/mark-old-prerelease.sh
# ================================================================
set -uo pipefail

PREFIX="${MARK_PREFIX:?需要 MARK_PREFIX}"
KEEP_TAG="${KEEP_TAG:?需要 KEEP_TAG}"

if [ -z "${GITHUB_TOKEN:-}" ]; then
  echo "::warning::GITHUB_TOKEN 未设置，跳过旧版预发布标记"
  exit 0
fi

API="https://api.github.com/repos/${GITHUB_REPOSITORY}"

# 列出所有 release，挑出 tag 前缀匹配、且不是本次保留 tag 的
page=1
marked=0
while :; do
  resp=$(curl -s --max-time 30 -H "Authorization: token ${GITHUB_TOKEN}" \
    -H "Accept: application/vnd.github+json" \
    "${API}/releases?per_page=100&page=${page}")
  [ -z "$resp" ] && break
  count=$(printf '%s' "$resp" | jq -r 'length' 2>/dev/null || echo 0)
  [ "$count" = "0" ] && break

  printf '%s' "$resp" | jq -r --arg p "$PREFIX" --arg k "$KEEP_TAG" \
    '.[] | select(.tag_name | startswith($p)) | select(.tag_name != $k) | .id' \
    2>/dev/null | while read -r rid; do
      [ -z "$rid" ] && continue
      # 已经是预发布的跳过（省 API 调用）
      cur=$(curl -s --max-time 20 -H "Authorization: token ${GITHUB_TOKEN}" \
        -H "Accept: application/vnd.github+json" "${API}/releases/${rid}" \
        | jq -r '.prerelease' 2>/dev/null)
      if [ "$cur" = "true" ]; then
        continue
      fi
      code=$(curl -s --max-time 20 -o /dev/null -w '%{http_code}' -X PATCH \
        -H "Authorization: token ${GITHUB_TOKEN}" \
        -H "Accept: application/vnd.github+json" \
        "${API}/releases/${rid}" -d '{"prerelease":true}')
      echo "  标记旧 Release ${rid} 为预发布: HTTP ${code}"
    done

  [ "$count" -lt 100 ] && break
  page=$((page + 1))
done

echo "旧版预发布标记完成（前缀 ${PREFIX}，保留 ${KEEP_TAG}）"
