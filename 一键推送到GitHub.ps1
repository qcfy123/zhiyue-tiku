# 智阅题库 —— 一键推送到 GitHub（Windows 上无需 Mac）
# 用法：右键「使用 PowerShell 运行」，或在 PowerShell 里执行  .\一键推送到GitHub.ps1
$ErrorActionPreference = "Stop"
$root = $PSScriptRoot
if (-not $root) { $root = (Get-Location).Path }
Set-Location $root

Write-Host ""
Write-Host "===== 智阅题库：一键推送到 GitHub =====" -ForegroundColor Cyan
Write-Host "先在浏览器打开 https://github.com/new 新建一个空仓库"
Write-Host "（Repository name 随便填，例如 zhiyue-tiku；不要勾 README / .gitignore / license）"
Write-Host ""
$url = Read-Host "把你的仓库地址粘到这里（形如 https://github.com/用户名/zhiyue-tiku.git）"
if ([string]::IsNullOrWhiteSpace($url)) { Write-Host "没有输入地址，已退出。" -ForegroundColor Red; exit 1 }

if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
  Write-Host "本机还没装 git，请先装： https://git-scm.com/download/win" -ForegroundColor Red
  Write-Host "装完后关闭本窗口，重新运行本脚本。"
  exit 1
}

if (-not (Test-Path (Join-Path $root ".git"))) {
  git init | Out-Null
  Write-Host "已初始化本地仓库" -ForegroundColor DarkGray
}

$un = (git config user.name)
if ([string]::IsNullOrWhiteSpace($un)) { git config user.name "zhiyue-tiku" | Out-Null }
$ue = (git config user.email)
if ([string]::IsNullOrWhiteSpace($ue)) { git config user.email "zhiyue-tiku@local" | Out-Null }

$gi = Join-Path $root ".gitignore"
if (-not (Test-Path $gi)) {
  $lines = @(".DS_Store", "Thumbs.db", "build/", "out/", "_*", "%SystemDrive%")
  Set-Content -Path $gi -Value $lines -Encoding UTF8
}

git add -A
$msg = "更新智阅题库网页 " + (Get-Date -Format "yyyy-MM-dd HH:mm")
git commit -m $msg | Out-Null
if ($LASTEXITCODE -ne 0) { Write-Host "没有新改动，直接推送现有提交。" -ForegroundColor Yellow }

git branch -M main
$remotes = @(git remote)
if ($remotes -contains "origin") { git remote set-url origin $url } else { git remote add origin $url }

Write-Host ""
Write-Host "正在推送……首次推送会弹出浏览器让你登录 GitHub 并授权。" -ForegroundColor Cyan
git push -u origin main

Write-Host ""
Write-Host "===== 推送完成，接下来 4 步 =====" -ForegroundColor Green
Write-Host "1. 打开 github.com 你的仓库，点上方 Actions"
Write-Host "2. 左侧选「构建 iOS 安装包」，右侧点 Run workflow，再点绿色按钮"
Write-Host "3. 等 3~5 分钟，点进那次运行记录，页面最下面 Artifacts 下载 ZhiyueTiku-ipa-r*.zip"
Write-Host "4. 解压出 .ipa，用 Sideloadly 拖进 iPhone（详见 iOS打包指南.md）"
Write-Host ""
Write-Host "以后改了网页，只要再运行一次本脚本，就会自动重新打包。" -ForegroundColor Cyan
