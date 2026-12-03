[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [string]$Destination
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false

$TemplateRoot = Split-Path -Parent $PSScriptRoot
$ResolvedDest = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Destination)

if (Test-Path -LiteralPath $ResolvedDest) {
    $ExistingItems = Get-ChildItem -LiteralPath $ResolvedDest -Force
    if ($ExistingItems.Count -gt 0) {
        throw "目标目录已存在且非空，为防止误覆盖已中止: $ResolvedDest"
    }
} else {
    New-Item -ItemType Directory -Path $ResolvedDest -Force | Out-Null
}

Copy-Item -LiteralPath (Join-Path $TemplateRoot '.gitattributes') -Destination $ResolvedDest -Force
Copy-Item -LiteralPath (Join-Path $TemplateRoot 'SKILL.md') -Destination $ResolvedDest -Force
$TemplatesSrc = Join-Path $TemplateRoot 'templates'
Copy-Item -LiteralPath $TemplatesSrc -Destination (Join-Path $ResolvedDest 'templates') -Recurse -Force
Copy-Item -LiteralPath (Join-Path $TemplatesSrc 'ledger-readme.md') -Destination (Join-Path $ResolvedDest 'README.md') -Force

& git -C $ResolvedDest init -b main | Out-Null
if ($LASTEXITCODE -ne 0) {
    & git -C $ResolvedDest init | Out-Null
    & git -C $ResolvedDest symbolic-ref HEAD refs/heads/main
}

$UserName = & git -C $ResolvedDest config user.name
if ([string]::IsNullOrWhiteSpace($UserName)) {
    & git -C $ResolvedDest config user.name 'Review Ledger'
}
$UserEmail = & git -C $ResolvedDest config user.email
if ([string]::IsNullOrWhiteSpace($UserEmail)) {
    & git -C $ResolvedDest config user.email 'review-ledger@example.invalid'
}

& git -C $ResolvedDest add .
& git -C $ResolvedDest commit -m 'Initialize review ledger' | Out-Null
if ($LASTEXITCODE -ne 0) {
    throw "Git 初始提交失败，请检查目标目录: $ResolvedDest"
}

Write-Host "已创建干净的审查账本仓库: $ResolvedDest" -ForegroundColor Green
Write-Host ""
Write-Host "在红蓝两个独立会话（不同 Agent 或同一工具的两个新对话）中发送以下提示即可接入："
Write-Host "  审查账本路径是 $ResolvedDest ，请先阅读其中的 SKILL.md，后续红蓝对抗审查按该规范执行。"
