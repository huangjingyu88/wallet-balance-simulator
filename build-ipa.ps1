# build-ipa.ps1 — 在 Windows 上一键通过 GitHub Actions(macOS runner) 产出未签名 IPA
# 用法:  powershell -ExecutionPolicy Bypass -File .\build-ipa.ps1
param(
  [string]$RepoName = "wallet-balance-simulator",
  [string]$Workflow = "build-ios.yml",
  [string]$ArtifactName = "WalletBalanceSimulator-unsigned-IPA"
)
$ErrorActionPreference = "Continue"
$root = $PSScriptRoot
Set-Location $root

function Need-Gh {
  if (-not (Get-Command gh -ErrorAction SilentlyContinue)) {
    Write-Host "未找到 GitHub CLI (gh)。请先安装: winget install --id GitHub.cli" -ForegroundColor Yellow
    exit 1
  }
}

Need-Gh
gh auth status *> $null
if ($LASTEXITCODE -ne 0) {
  Write-Host "首次使用需要登录一次 GitHub（浏览器授权，免费）:" -ForegroundColor Cyan
  Write-Host "  gh auth login   # 选 GitHub.com -> HTTPS -> Login with a web browser -> 浏览器里点 Confirm"
  exit 1
}

# 1) 提交本地改动
git add -A
git -c user.name="builder" -c user.email="builder@local" commit -m "wallet simulator + ios workflow" 2>$null | Out-Null
git branch -M main

# 2) 确保远程仓库存在并推送
gh repo view $RepoName *> $null
if ($LASTEXITCODE -ne 0) {
  Write-Host "创建 GitHub 仓库 $RepoName 并推送 ..." -ForegroundColor Cyan
  gh repo create $RepoName --public --source=. --push --remote=origin
} else {
  $me = (gh api user -q .login)
  git remote remove origin 2>$null
  git remote add origin "https://github.com/$me/$RepoName.git"
  git push -u origin main
}

# 3) 触发 workflow（push 也会自动触发，这里确保有运行）
Start-Sleep -Seconds 4
$runId = $null
for ($i = 0; $i -lt 12 -and -not $runId; $i++) {
  $runId = gh run list --repo (gh repo view --json nameWithOwner -q .nameWithOwner) --workflow $Workflow --limit 1 --json databaseId -q ".[0].databaseId" 2>$null
  if (-not $runId) { Start-Sleep -Seconds 5 }
}
if (-not $runId) {
  Write-Host "未发现运行记录，手动触发 ..." -ForegroundColor Yellow
  gh workflow run $Workflow --ref main
  Start-Sleep -Seconds 8
  $runId = gh run list --workflow $Workflow --limit 1 --json databaseId -q ".[0].databaseId"
}
if (-not $runId) { throw "找不到 workflow 运行记录，请打开仓库 Actions 页查看" }

Write-Host "等待构建完成 (run $runId) ..." -ForegroundColor Cyan
gh run watch $runId --exit-status
if ($LASTEXITCODE -ne 0) { throw "构建失败，请到仓库 Actions 里看日志" }

# 4) 下载产物并取出 IPA 到桌面
$outDir = Join-Path $env:USERPROFILE "Desktop\WalletSim-IPA"
Remove-Item $outDir -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force -Path $outDir | Out-Null
gh run download $runId -n $ArtifactName -D $outDir
$ipa = Get-ChildItem $outDir -Recurse -Filter *.ipa | Select-Object -First 1
if (-not $ipa) { throw "artifact 里没找到 .ipa" }
$dest = Join-Path ([Environment]::GetFolderPath('Desktop')) $ipa.Name
Copy-Item $ipa.FullName $dest -Force
Write-Host ""
Write-Host "完成，IPA 位于:" -ForegroundColor Green
Write-Host "  $dest"
Write-Host ""
Write-Host "下一步（windows 上自签安装）：用 Sideloadly 拖入这个 IPA，填你的 Apple ID，连上 iPhone 安装。"
