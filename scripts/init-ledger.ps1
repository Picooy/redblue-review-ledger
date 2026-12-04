[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [string]$Destination
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false

$TemplateRoot = Split-Path -Parent $PSScriptRoot
$ResolvedDest = [System.IO.Path]::GetFullPath(
    $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Destination)
)

$ProtocolTemplateFiles = @(
    'closure.md',
    'ledger-readme.md',
    'request.md',
    'result.md',
    'review.md'
)
[string[]]$ExpectedFiles = @(
    '.gitattributes',
    'README.md',
    'SKILL.md',
    'templates/closure.md',
    'templates/ledger-readme.md',
    'templates/request.md',
    'templates/result.md',
    'templates/review.md'
)
[System.Array]::Sort($ExpectedFiles, [System.StringComparer]::Ordinal)

$RequiredSources = @(
    (Join-Path $TemplateRoot '.gitattributes'),
    (Join-Path $TemplateRoot 'SKILL.md')
) + @(
    $ProtocolTemplateFiles | ForEach-Object {
        Join-Path (Join-Path $TemplateRoot 'templates') $_
    }
)
foreach ($SrcPath in $RequiredSources) {
    if (-not (Test-Path -LiteralPath $SrcPath -PathType Leaf)) {
        throw "模板源目录缺少必需的协议文件，已中止初始化: $SrcPath"
    }
}

$SavedGitEnv = @{}
$GitEnvVars = @(
    'GIT_DIR',
    'GIT_WORK_TREE',
    'GIT_INDEX_FILE',
    'GIT_COMMON_DIR',
    'GIT_OBJECT_DIRECTORY',
    'GIT_ALTERNATE_OBJECT_DIRECTORIES'
)
foreach ($VarName in $GitEnvVars) {
    $ExistingVal = [Environment]::GetEnvironmentVariable($VarName, 'Process')
    if ($null -ne $ExistingVal) {
        $SavedGitEnv[$VarName] = $ExistingVal
        [Environment]::SetEnvironmentVariable($VarName, $null, 'Process')
    }
}

$CreatedDir = $false
try {
    if ([System.IO.Directory]::Exists($ResolvedDest) -or [System.IO.File]::Exists($ResolvedDest)) {
        $ExistingDestItem = Get-Item -LiteralPath $ResolvedDest -Force -ErrorAction Stop
        if ($ExistingDestItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) {
            throw "目标路径是符号链接或重解析点，为防止误覆盖已中止: $ResolvedDest"
        }
        if (-not $ExistingDestItem.PSIsContainer) {
            throw "目标路径已存在且不是目录，为防止误覆盖已中止: $ResolvedDest"
        }
        $ExistingItems = @(Get-ChildItem -LiteralPath $ResolvedDest -Force -ErrorAction Stop)
        if ($ExistingItems.Count -gt 0) {
            throw "目标目录已存在且非空，为防止误覆盖已中止: $ResolvedDest"
        }
    } else {
        $DanglingItem = Get-Item -LiteralPath $ResolvedDest -Force -ErrorAction SilentlyContinue
        if ($null -ne $DanglingItem) {
            throw "目标路径已存在（如悬空符号链接），为防止误覆盖已中止: $ResolvedDest"
        }
        New-Item -ItemType Directory -Path $ResolvedDest -ErrorAction Stop | Out-Null
        $CreatedDir = $true
    }

    $PrevEap = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        & git -C $ResolvedDest init --quiet -b main 2>$null | Out-Null
        $InitMainExit = $LASTEXITCODE
        if ($InitMainExit -ne 0) {
            & git -C $ResolvedDest init --quiet 2>$null | Out-Null
            $InitFallbackExit = $LASTEXITCODE
        }
    } finally {
        $ErrorActionPreference = $PrevEap
    }
    if ($InitMainExit -ne 0) {
        if ($InitFallbackExit -ne 0) {
            if ($CreatedDir) {
                Remove-Item -LiteralPath $ResolvedDest -Force -ErrorAction SilentlyContinue
            }
            throw "Git 仓库初始化失败，已中止以保护外层仓库: $ResolvedDest"
        }
        & git -C $ResolvedDest symbolic-ref HEAD refs/heads/main
        if ($LASTEXITCODE -ne 0) {
            throw "设置默认分支 main 失败: $ResolvedDest"
        }
    }

    $HeadFile = Join-Path (Join-Path $ResolvedDest '.git') 'HEAD'
    if (-not (Test-Path -LiteralPath $HeadFile -PathType Leaf)) {
        throw "未检测到独立的 .git/HEAD，已中止以保护外层仓库: $ResolvedDest"
    }

    $GitDirOut = & git -C $ResolvedDest rev-parse --git-dir
    if (($LASTEXITCODE -ne 0) -or ("$GitDirOut".Trim() -ne '.git')) {
        throw "Git 仓库边界校验失败（--git-dir: $GitDirOut），已中止以保护外层仓库: $ResolvedDest"
    }

    $TopLevelOut = & git -C $ResolvedDest rev-parse --show-toplevel
    if (($LASTEXITCODE -ne 0) -or [string]::IsNullOrWhiteSpace("$TopLevelOut")) {
        throw "无法解析 Git 顶层目录，已中止以保护外层仓库: $ResolvedDest"
    }

    $ExpectedRoot = (Get-Item -LiteralPath $ResolvedDest -Force).FullName.TrimEnd('\', '/')
    $ActualRoot = (Get-Item -LiteralPath "$TopLevelOut".Trim() -Force).FullName.TrimEnd('\', '/')
    if (-not [string]::Equals($ExpectedRoot, $ActualRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "Git 顶层目录不匹配（期望: $ExpectedRoot，实际: $ActualRoot），已中止以保护外层仓库。"
    }

    $TemplatesSrc = Join-Path $TemplateRoot 'templates'
    $TemplatesDst = Join-Path $ResolvedDest 'templates'
    New-Item -ItemType Directory -Path $TemplatesDst -Force -ErrorAction Stop | Out-Null

    Copy-Item -LiteralPath (Join-Path $TemplateRoot '.gitattributes') -Destination (Join-Path $ResolvedDest '.gitattributes') -Force
    Copy-Item -LiteralPath (Join-Path $TemplateRoot 'SKILL.md') -Destination (Join-Path $ResolvedDest 'SKILL.md') -Force
    foreach ($TplName in $ProtocolTemplateFiles) {
        Copy-Item -LiteralPath (Join-Path $TemplatesSrc $TplName) -Destination (Join-Path $TemplatesDst $TplName) -Force
    }
    Copy-Item -LiteralPath (Join-Path $TemplatesSrc 'ledger-readme.md') -Destination (Join-Path $ResolvedDest 'README.md') -Force

    $UserName = & git -C $ResolvedDest config user.name
    if ([string]::IsNullOrWhiteSpace("$UserName")) {
        & git -C $ResolvedDest config --local user.name 'Review Ledger'
        if ($LASTEXITCODE -ne 0) {
            throw "配置本地 Git user.name 失败: $ResolvedDest"
        }
    }
    $UserEmail = & git -C $ResolvedDest config user.email
    if ([string]::IsNullOrWhiteSpace("$UserEmail")) {
        & git -C $ResolvedDest config --local user.email 'review-ledger@example.invalid'
        if ($LASTEXITCODE -ne 0) {
            throw "配置本地 Git user.email 失败: $ResolvedDest"
        }
    }

    $LedgerId = [guid]::NewGuid().ToString('N').Substring(0, 12)
    & git -C $ResolvedDest config --local review.ledgerId $LedgerId
    if ($LASTEXITCODE -ne 0) {
        throw "配置账本唯一标识 review.ledgerId 失败: $ResolvedDest"
    }

    & git -C $ResolvedDest add -f -- $ExpectedFiles
    if ($LASTEXITCODE -ne 0) {
        throw "强制暂存账本协议文件失败: $ResolvedDest"
    }

    & git -C $ResolvedDest commit --quiet -m 'Initialize review ledger' | Out-Null
    if ($LASTEXITCODE -ne 0) {
        throw "Git 初始提交失败，请检查目标目录: $ResolvedDest"
    }

    [string[]]$CommittedFiles = @(& git -C $ResolvedDest ls-tree -r --name-only HEAD)
    $LsTreeExit = $LASTEXITCODE
    [System.Array]::Sort($CommittedFiles, [System.StringComparer]::Ordinal)
    if (($LsTreeExit -ne 0) -or (($CommittedFiles -join "`n") -ne ($ExpectedFiles -join "`n"))) {
        throw "初始提交文件清单校验失败（期望: $($ExpectedFiles -join ', ')；实际: $($CommittedFiles -join ', ')）"
    }
} finally {
    foreach ($Entry in $SavedGitEnv.GetEnumerator()) {
        [Environment]::SetEnvironmentVariable($Entry.Key, $Entry.Value, 'Process')
    }
}

Write-Host "已创建干净的审查账本仓库: $ResolvedDest" -ForegroundColor Green
Write-Host ""
Write-Host "在红蓝两个独立会话（不同 Agent 或同一工具的两个新对话）中发送以下提示即可接入："
Write-Host "  审查账本路径是 $ResolvedDest ，请先阅读其中的 SKILL.md，后续红蓝对抗审查按该规范执行。"
