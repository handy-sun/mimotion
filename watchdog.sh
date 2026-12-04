#!/usr/bin/env bash
# GitHub 的 schedule 触发偶发会静默失效：workflow 状态仍是 active、cron 表达式也合法，
# 但就是不再产生定时执行记录。本脚本由 Random Cron 每小时执行一次做兜底：
# 计划内的小时如果一直没跑，就用 workflow_dispatch 手动触发一次刷步数。
set -uo pipefail

workflow_file=".github/workflows/run.yml"
workflow="run.yml"
repo="${GITHUB_REPOSITORY:-}"
ref="${GITHUB_REF_NAME:-master}"
api="https://api.github.com/repos/${repo}/actions/workflows/${workflow}"

utc_hour=$(TZ=UTC date '+%-H')
utc_minute=$(TZ=UTC date '+%M')

# 计划执行的小时（UTC）：优先取 CRON_HOURS 变量，没配置就从 run.yml 的 cron 里解析
hours="${CRON_HOURS:-}"
if [ -z "$hours" ] && [ -f "$workflow_file" ]; then
  hours=$(grep -m1 -E '^[[:space:]]*-[[:space:]]*cron:' "$workflow_file" \
    | sed -E "s/^[^']*'([^']*)'.*/\\1/" | awk '{print $2}')
fi
hours=$(echo "$hours" | tr -d '[:space:]')

echo "UTC 时间 ${utc_hour}:${utc_minute}，计划小时：${hours:-无（不做小时限制）}"

if [ -n "$hours" ] && ! printf ',%s,' "$hours" | grep -q ",${utc_hour},"; then
  echo "当前小时不在计划内，跳过"
  exit 0
fi

if [ -z "${PAT:-}" ]; then
  echo "缺少 PAT secret，无法查询或触发工作流"
  exit 1
fi

headers=(
  -H "Authorization: Bearer ${PAT}"
  -H "Accept: application/vnd.github+json"
  -H "X-GitHub-Api-Version: 2022-11-28"
)

latest=$(curl -sf "${headers[@]}" "${api}/runs?per_page=1") || latest=""
if [ -z "$latest" ] || ! echo "$latest" | jq -e '.workflow_runs' >/dev/null 2>&1; then
  echo "读取刷步数执行记录失败"
  exit 1
fi

last_status=$(echo "$latest" | jq -r '.workflow_runs[0].status // ""')
last_conclusion=$(echo "$latest" | jq -r '.workflow_runs[0].conclusion // ""')
last_created=$(echo "$latest" | jq -r '.workflow_runs[0].created_at // ""')

case "$last_status" in
  queued|in_progress|waiting|requested|pending)
    echo "刷步数正在执行（${last_status}），跳过"
    exit 0
    ;;
esac

age=999999
if [ -n "$last_created" ] && created_epoch=$(date -u -d "$last_created" +%s 2>/dev/null); then
  age=$(( ( $(date -u +%s) - created_epoch ) / 60 ))
fi

# 一次执行约 40 分钟：50 分钟内跑过就不再重复；上次失败则等 3 小时再补
delay=50
if [ "$last_conclusion" = "failure" ] || [ "$last_conclusion" = "cancelled" ]; then
  delay=180
fi

if [ "$age" -lt "$delay" ]; then
  echo "最近一次执行在 ${age} 分钟前（< ${delay}），跳过"
  exit 0
fi

echo "刷步数已 ${age} 分钟没有执行，触发一次"
code=$(curl -s -o /dev/null -w '%{http_code}' -X POST "${headers[@]}" \
  "${api}/dispatches" -d "{\"ref\":\"${ref}\"}")

echo "触发结果：HTTP ${code}"
[ "$code" = "204" ] || exit 1
