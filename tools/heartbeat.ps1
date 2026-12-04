# 本机心跳：更新 .heartbeat 并推送，用来触发 GitHub Actions 里的 刷步数 工作流。
# 背景：该仓库的 schedule 触发在 GitHub 侧已停摆（3 天 0 次），改用 push 触发绕开。
# 用法：pwsh -NoProfile -File tools/heartbeat.ps1
param([string]$Repo = (Split-Path -Parent $PSScriptRoot))
$ErrorActionPreference = "Stop"
Set-Location $Repo

git fetch origin --prune --quiet
if ($LASTEXITCODE -ne 0) { throw "git fetch 失败" }

# 工作区不干净就跳过，避免把本地改动冲掉
$dirty = git status --porcelain
if ($dirty) { Write-Output "工作区有未提交的改动，跳过本次心跳"; exit 0 }

# 远端可能被 workflow 提交推进了，先对齐再改
git reset --hard origin/master --quiet

$stamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss zzz"
Set-Content -Path .heartbeat -Value "$stamp heartbeat" -Encoding utf8
git add .heartbeat
git commit -m "chore(heartbeat): $stamp" --quiet
if ($LASTEXITCODE -ne 0) { throw "git commit 失败" }
git push origin master --quiet
if ($LASTEXITCODE -ne 0) { throw "git push 失败" }
Write-Output "已推送心跳：$stamp"
