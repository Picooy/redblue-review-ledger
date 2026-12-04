[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [string]$Destination
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false

function Format-Win32Arg([string]$Arg) {
    if ($null -eq $Arg -or $Arg.Length -eq 0) { return '""' }
    if ($Arg -notmatch '[\s"]') { return $Arg }
    return '"' + ($Arg -replace '(\\*)"', '$1$1\"' -replace '(\\+)$', '$1$1') + '"'
}

function Invoke-GitUtf8 {
    param(
        [Parameter(Mandatory = $true)]
        [string[]]$Arguments,
        [string]$WorkingDirectory = ''
    )
    $Utf8NoBom = [System.Text.UTF8Encoding]::new($false)
    $Psi = [System.Diagnostics.ProcessStartInfo]::new()
    $Psi.FileName = 'git'
    $Psi.Arguments = (($Arguments | ForEach-Object { Format-Win32Arg $_ }) -join ' ')
    $Psi.UseShellExecute = $false
    $Psi.RedirectStandardOutput = $true
    $Psi.RedirectStandardError = $true
    $Psi.StandardOutputEncoding = $Utf8NoBom
    $Psi.StandardErrorEncoding = $Utf8NoBom
    if (-not [string]::IsNullOrWhiteSpace($WorkingDirectory)) {
        $Psi.WorkingDirectory = $WorkingDirectory
    }
    foreach ($VarName in @(
        'GIT_DIR',
        'GIT_WORK_TREE',
        'GIT_INDEX_FILE',
        'GIT_COMMON_DIR',
        'GIT_OBJECT_DIRECTORY',
        'GIT_ALTERNATE_OBJECT_DIRECTORIES'
    )) {
        [void]$Psi.EnvironmentVariables.Remove($VarName)
    }

    $Proc = [System.Diagnostics.Process]::new()
    $Proc.StartInfo = $Psi
    try {
        [void]$Proc.Start()
        $StdErrTask = $Proc.StandardError.ReadToEndAsync()
        $StdOut = $Proc.StandardOutput.ReadToEnd()
        $Proc.WaitForExit()
        $StdErr = $StdErrTask.GetAwaiter().GetResult()
        return [pscustomobject]@{
            ExitCode = $Proc.ExitCode
            StdOut   = $StdOut
            StdErr   = $StdErr
        }
    } finally {
        $Proc.Dispose()
    }
}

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
$ProtocolScriptFiles = @(
    'commit-handoff.ps1',
    'commit-handoff.sh'
)
[string[]]$ExpectedFiles = @(
    '.gitattributes',
    'README.md',
    'SKILL.md',
    'scripts/commit-handoff.ps1',
    'scripts/commit-handoff.sh',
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
) + @(
    $ProtocolScriptFiles | ForEach-Object {
        Join-Path (Join-Path $TemplateRoot 'scripts') $_
    }
)
foreach ($SrcPath in $RequiredSources) {
    if (-not (Test-Path -LiteralPath $SrcPath -PathType Leaf)) {
        throw "模板源目录缺少必需的协议文件，已中止初始化: $SrcPath"
    }
}

$CreatedDir = $false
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

$InitMainRes = Invoke-GitUtf8 -WorkingDirectory $ResolvedDest -Arguments @('init', '--quiet', '-b', 'main')
if ($InitMainRes.ExitCode -ne 0) {
    $InitFallbackRes = Invoke-GitUtf8 -WorkingDirectory $ResolvedDest -Arguments @('init', '--quiet')
    if ($InitFallbackRes.ExitCode -ne 0) {
        if ($CreatedDir) {
            Remove-Item -LiteralPath $ResolvedDest -Force -ErrorAction SilentlyContinue
        }
        throw "Git 仓库初始化失败，已中止以保护外层仓库: $ResolvedDest ($($InitFallbackRes.StdErr.Trim()))"
    }
    $SymRes = Invoke-GitUtf8 -WorkingDirectory $ResolvedDest -Arguments @('symbolic-ref', 'HEAD', 'refs/heads/main')
    if ($SymRes.ExitCode -ne 0) {
        throw "设置默认分支 main 失败: $ResolvedDest ($($SymRes.StdErr.Trim()))"
    }
}

$HeadFile = Join-Path (Join-Path $ResolvedDest '.git') 'HEAD'
if (-not (Test-Path -LiteralPath $HeadFile -PathType Leaf)) {
    throw "未检测到独立的 .git/HEAD，已中止以保护外层仓库: $ResolvedDest"
}

$GitDirRes = Invoke-GitUtf8 -WorkingDirectory $ResolvedDest -Arguments @('rev-parse', '--git-dir')
if (($GitDirRes.ExitCode -ne 0) -or ($GitDirRes.StdOut.Trim() -cne '.git')) {
    throw "Git 仓库边界校验失败（--git-dir: $($GitDirRes.StdOut.Trim())），已中止以保护外层仓库: $ResolvedDest"
}

$TopLevelRes = Invoke-GitUtf8 -WorkingDirectory $ResolvedDest -Arguments @('rev-parse', '--show-toplevel')
if (($TopLevelRes.ExitCode -ne 0) -or [string]::IsNullOrWhiteSpace($TopLevelRes.StdOut)) {
    throw "无法解析 Git 顶层目录，已中止以保护外层仓库: $ResolvedDest"
}

$ExpectedRoot = (Get-Item -LiteralPath $ResolvedDest -Force).FullName.TrimEnd('\', '/')
$ActualRoot = (Get-Item -LiteralPath $TopLevelRes.StdOut.Trim() -Force).FullName.TrimEnd('\', '/')
if (-not [string]::Equals($ExpectedRoot, $ActualRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
    throw "Git 顶层目录不匹配（期望: $ExpectedRoot，实际: $ActualRoot），已中止以保护外层仓库。"
}

$TemplatesSrc = Join-Path $TemplateRoot 'templates'
$TemplatesDst = Join-Path $ResolvedDest 'templates'
$ScriptsSrc = Join-Path $TemplateRoot 'scripts'
$ScriptsDst = Join-Path $ResolvedDest 'scripts'
New-Item -ItemType Directory -Path $TemplatesDst -Force -ErrorAction Stop | Out-Null
New-Item -ItemType Directory -Path $ScriptsDst -Force -ErrorAction Stop | Out-Null

Copy-Item -LiteralPath (Join-Path $TemplateRoot '.gitattributes') -Destination (Join-Path $ResolvedDest '.gitattributes') -Force
Copy-Item -LiteralPath (Join-Path $TemplateRoot 'SKILL.md') -Destination (Join-Path $ResolvedDest 'SKILL.md') -Force
foreach ($TplName in $ProtocolTemplateFiles) {
    Copy-Item -LiteralPath (Join-Path $TemplatesSrc $TplName) -Destination (Join-Path $TemplatesDst $TplName) -Force
}
foreach ($ScriptName in $ProtocolScriptFiles) {
    Copy-Item -LiteralPath (Join-Path $ScriptsSrc $ScriptName) -Destination (Join-Path $ScriptsDst $ScriptName) -Force
}
Copy-Item -LiteralPath (Join-Path $TemplatesSrc 'ledger-readme.md') -Destination (Join-Path $ResolvedDest 'README.md') -Force

$NameRes = Invoke-GitUtf8 -WorkingDirectory $ResolvedDest -Arguments @('config', 'user.name')
if (($NameRes.ExitCode -ne 0) -or [string]::IsNullOrWhiteSpace($NameRes.StdOut)) {
    $SetNameRes = Invoke-GitUtf8 -WorkingDirectory $ResolvedDest -Arguments @('config', '--local', 'user.name', 'Review Ledger')
    if ($SetNameRes.ExitCode -ne 0) {
        throw "配置本地 Git user.name 失败: $ResolvedDest"
    }
}
$EmailRes = Invoke-GitUtf8 -WorkingDirectory $ResolvedDest -Arguments @('config', 'user.email')
if (($EmailRes.ExitCode -ne 0) -or [string]::IsNullOrWhiteSpace($EmailRes.StdOut)) {
    $SetEmailRes = Invoke-GitUtf8 -WorkingDirectory $ResolvedDest -Arguments @('config', '--local', 'user.email', 'review-ledger@example.invalid')
    if ($SetEmailRes.ExitCode -ne 0) {
        throw "配置本地 Git user.email 失败: $ResolvedDest"
    }
}

$LedgerId = [guid]::NewGuid().ToString('N').Substring(0, 12)
$IdRes = Invoke-GitUtf8 -WorkingDirectory $ResolvedDest -Arguments @('config', '--local', 'review.ledgerId', $LedgerId)
if ($IdRes.ExitCode -ne 0) {
    throw "配置账本唯一标识 review.ledgerId 失败: $ResolvedDest"
}

$AddArgs = @('add', '-f', '--') + $ExpectedFiles
$AddRes = Invoke-GitUtf8 -WorkingDirectory $ResolvedDest -Arguments $AddArgs
if ($AddRes.ExitCode -ne 0) {
    throw "强制暂存账本协议文件失败: $ResolvedDest ($($AddRes.StdErr.Trim()))"
}

$CommitRes = Invoke-GitUtf8 -WorkingDirectory $ResolvedDest -Arguments @('commit', '--quiet', '-m', 'Initialize review ledger')
if ($CommitRes.ExitCode -ne 0) {
    throw "Git 初始提交失败，请检查目标目录: $ResolvedDest ($($CommitRes.StdErr.Trim()))"
}

$LsTreeRes = Invoke-GitUtf8 -WorkingDirectory $ResolvedDest -Arguments @('-c', 'core.quotepath=false', 'ls-tree', '-r', '--name-only', 'HEAD')
[string[]]$CommittedFiles = @($LsTreeRes.StdOut -split "`r?`n" | Where-Object { $_.Length -gt 0 })
[System.Array]::Sort($CommittedFiles, [System.StringComparer]::Ordinal)
if (($LsTreeRes.ExitCode -ne 0) -or (($CommittedFiles -join "`n") -cne ($ExpectedFiles -join "`n"))) {
    throw "初始提交文件清单校验失败（期望: $($ExpectedFiles -join ', ')；实际: $($CommittedFiles -join ', ')）"
}

Write-Host "已创建干净的审查账本仓库: $ResolvedDest" -ForegroundColor Green
Write-Host ""
Write-Host "在红蓝两个独立会话（不同 Agent 或同一工具的两个新对话）中发送以下提示即可接入："
Write-Host "  审查账本路径是 $ResolvedDest ，请先阅读其中的 SKILL.md，后续红蓝对抗审查按该规范执行。"
