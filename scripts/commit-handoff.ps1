[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$LedgerDir,

    [Parameter(Mandatory = $true)]
    [ValidateSet('create', 'update')]
    [string]$Mode,

    [Parameter(Mandatory = $true)]
    [string]$ReviewId,

    [Parameter(Mandatory = $true)]
    [string]$ParentSha,

    [Parameter(Mandatory = $true)]
    [string]$HandoffPath,

    [Parameter(Mandatory = $true)]
    [string]$InputFile,

    [Parameter(Mandatory = $true)]
    [string]$Message,

    [switch]$KeepInput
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
        [string]$WorkingDirectory = '',
        [string]$GitIndexFile = '',
        [string]$StdInUtf8 = $null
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
    if ($null -ne $StdInUtf8) {
        $Psi.RedirectStandardInput = $true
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
    if (-not [string]::IsNullOrWhiteSpace($GitIndexFile)) {
        $Psi.EnvironmentVariables['GIT_INDEX_FILE'] = $GitIndexFile
    }

    $Proc = [System.Diagnostics.Process]::new()
    $Proc.StartInfo = $Psi
    try {
        [void]$Proc.Start()
        if ($null -ne $StdInUtf8) {
            $Bytes = $Utf8NoBom.GetBytes($StdInUtf8)
            $Proc.StandardInput.BaseStream.Write($Bytes, 0, $Bytes.Length)
            $Proc.StandardInput.BaseStream.Flush()
            $Proc.StandardInput.Close()
        }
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

$ResolvedLedger = [System.IO.Path]::GetFullPath(
    $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($LedgerDir)
)
$ResolvedInput = [System.IO.Path]::GetFullPath(
    $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($InputFile)
)

if (-not (Test-Path -LiteralPath $ResolvedLedger -PathType Container)) {
    throw "账本目录不存在: $ResolvedLedger"
}
if (-not (Test-Path -LiteralPath (Join-Path $ResolvedLedger '.git'))) {
    throw "指定路径不是独立的 Git 账本仓库根目录（缺少 .git），已保留草稿并中止: $ResolvedLedger"
}
if (-not (Test-Path -LiteralPath $ResolvedInput -PathType Leaf)) {
    throw "交接草稿文件不存在: $ResolvedInput"
}
if ([string]::IsNullOrWhiteSpace($HandoffPath) -or $HandoffPath.StartsWith('/') -or $HandoffPath.Contains('\') -or ($HandoffPath -split '/' -contains '..') -or ($HandoffPath -split '/' -contains '.') -or ($HandoffPath -split '/' -contains '')) {
    throw "非法的账本交接相对路径: $HandoffPath"
}
if ($ParentSha -cnotmatch '^[0-9a-f]{40}([0-9a-f]{24})?$') {
    throw "ParentSha 必须为 40 位或 64 位小写完整提交 SHA: $ParentSha"
}
if ([string]::IsNullOrWhiteSpace($Message)) {
    throw "提交消息不能为空"
}

$TmpWork = $null
$TmpWorkCreated = $false

try {
    $TopRes = Invoke-GitUtf8 -WorkingDirectory $ResolvedLedger -Arguments @('rev-parse', '--show-toplevel')
    if (($TopRes.ExitCode -ne 0) -or [string]::IsNullOrWhiteSpace($TopRes.StdOut)) {
        throw "无法解析账本 Git 顶层目录，已保留草稿并中止: $ResolvedLedger ($($TopRes.StdErr.Trim()))"
    }
    $ExpectedRoot = (Get-Item -LiteralPath $ResolvedLedger -Force).FullName.TrimEnd('\', '/')
    $ActualRoot = (Get-Item -LiteralPath $TopRes.StdOut.Trim() -Force).FullName.TrimEnd('\', '/')
    if (-not [string]::Equals($ExpectedRoot, $ActualRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "账本路径与 Git 实际顶层目录不匹配（期望: $ExpectedRoot，实际: $ActualRoot），已保留草稿并中止"
    }

    $TargetRef = "refs/heads/open/$ReviewId"
    $RefCheckRes = Invoke-GitUtf8 -WorkingDirectory $ResolvedLedger -Arguments @('check-ref-format', $TargetRef)
    if ($RefCheckRes.ExitCode -ne 0) {
        throw "非法的审查 ID（无法构成有效 Git 分支名）: $ReviewId"
    }

    $LegacySkillRes = Invoke-GitUtf8 -WorkingDirectory $ResolvedLedger -Arguments @('show', 'refs/heads/main:SKILL.md')
    $LegacyPs1Res = Invoke-GitUtf8 -WorkingDirectory $ResolvedLedger -Arguments @('show', 'refs/heads/main:scripts/commit-handoff.ps1')
    $LegacyShRes = Invoke-GitUtf8 -WorkingDirectory $ResolvedLedger -Arguments @('show', 'refs/heads/main:scripts/commit-handoff.sh')
    $IsLegacyMain = (
        (($LegacySkillRes.ExitCode -eq 0) -and ($LegacySkillRes.StdOut -match '(create|update) refs/ledger/open/|refs/ledger/open/<review[_]id>')) -or
        (($LegacyPs1Res.ExitCode -eq 0) -and ($LegacyPs1Res.StdOut -match '(create|update) refs/ledger/open/')) -or
        (($LegacyShRes.ExitCode -eq 0) -and ($LegacyShRes.StdOut -match '(create|update) refs/ledger/open/'))
    )
    if ($IsLegacyMain) {
        throw "账本主分支 main 仍为旧版 refs/ledger/open/ 协议入口，为防止红蓝双方协议错配，请先更新账本 main 的 SKILL.md、templates/ledger-readme.md 与 scripts/commit-handoff.*（并确保红蓝双方均已升级）后再继续，已保留草稿并中止"
    }

    $ParentRes = Invoke-GitUtf8 -WorkingDirectory $ResolvedLedger -Arguments @('rev-parse', '--verify', "${ParentSha}^{commit}")
    if (($ParentRes.ExitCode -ne 0) -or [string]::IsNullOrWhiteSpace($ParentRes.StdOut)) {
        throw "无法解析父提交 SHA: $ParentSha"
    }
    $ResolvedParent = $ParentRes.StdOut.Trim()
    if ($ResolvedParent -cne $ParentSha) {
        throw "ParentSha 必须为完整规范提交 SHA（期望: $ResolvedParent，传入: $ParentSha）"
    }

    $Token = [guid]::NewGuid().ToString('N')
    $TmpWork = Join-Path ([System.IO.Path]::GetTempPath()) "ledger-handoff-$Token"
    New-Item -ItemType Directory -Path $TmpWork -ErrorAction Stop | Out-Null
    $TmpWorkCreated = $true
    $TmpIndex = Join-Path $TmpWork 'index'

    $BlobRes = Invoke-GitUtf8 -WorkingDirectory $ResolvedLedger -Arguments @('hash-object', '-w', "--path=$HandoffPath", '--', $ResolvedInput)
    if (($BlobRes.ExitCode -ne 0) -or [string]::IsNullOrWhiteSpace($BlobRes.StdOut)) {
        throw "写入 Git blob 失败: $ResolvedInput ($($BlobRes.StdErr.Trim()))"
    }
    $BlobSha = $BlobRes.StdOut.Trim()

    $ReadTreeRes = Invoke-GitUtf8 -WorkingDirectory $ResolvedLedger -GitIndexFile $TmpIndex -Arguments @('read-tree', $ResolvedParent)
    if ($ReadTreeRes.ExitCode -ne 0) {
        throw "读取父提交树失败: $ResolvedParent ($($ReadTreeRes.StdErr.Trim()))"
    }

    $UpdateIdxRes = Invoke-GitUtf8 -WorkingDirectory $ResolvedLedger -GitIndexFile $TmpIndex -Arguments @('update-index', '--add', '--cacheinfo', "100644,$BlobSha,$HandoffPath")
    if ($UpdateIdxRes.ExitCode -ne 0) {
        throw "更新临时索引失败: $HandoffPath ($($UpdateIdxRes.StdErr.Trim()))"
    }

    $TreeRes = Invoke-GitUtf8 -WorkingDirectory $ResolvedLedger -GitIndexFile $TmpIndex -Arguments @('write-tree')
    if (($TreeRes.ExitCode -ne 0) -or [string]::IsNullOrWhiteSpace($TreeRes.StdOut)) {
        throw "生成账本提交树失败 ($($TreeRes.StdErr.Trim()))"
    }
    $TreeSha = $TreeRes.StdOut.Trim()
    Remove-Item -LiteralPath $TmpIndex -Force -ErrorAction SilentlyContinue

    $DiffRes = Invoke-GitUtf8 -WorkingDirectory $ResolvedLedger -Arguments @('-c', 'core.quotepath=false', 'diff-tree', '--name-only', '-r', $ResolvedParent, $TreeSha)
    if ($DiffRes.ExitCode -ne 0) {
        throw "核对账本提交路径失败 ($($DiffRes.StdErr.Trim()))"
    }
    $Changed = @($DiffRes.StdOut -split "`r?`n" | Where-Object { $_.Length -gt 0 })
    if (($Changed.Count -ne 1) -or ($Changed[0] -cne $HandoffPath)) {
        throw "账本提交路径校验不符（期望仅包含 $HandoffPath，实际: $($Changed -join ', ')），已保留草稿并中止"
    }

    $CommitRes = Invoke-GitUtf8 -WorkingDirectory $ResolvedLedger -Arguments @('commit-tree', $TreeSha, '-p', $ResolvedParent, '-m', $Message)
    if (($CommitRes.ExitCode -ne 0) -or [string]::IsNullOrWhiteSpace($CommitRes.StdOut)) {
        throw "创建账本提交对象失败 ($($CommitRes.StdErr.Trim()))"
    }
    $NewCommit = $CommitRes.StdOut.Trim()

    switch ($Mode) {
        'create' {
            $RefActionLines = "create $TargetRef $NewCommit"
        }
        'update' {
            $RefActionLines = "update $TargetRef $NewCommit $ResolvedParent"
        }
    }

    $WtListRes = Invoke-GitUtf8 -WorkingDirectory $ResolvedLedger -Arguments @('-c', 'core.quotepath=false', 'worktree', 'list', '--porcelain')
    if ($WtListRes.ExitCode -ne 0) {
        throw "无法检查账本 worktree 检出状态，已保留草稿并中止 ($($WtListRes.StdErr.Trim()))"
    }
    $CurrentWtPath = ''
    foreach ($Line in ($WtListRes.StdOut -split "`r?`n")) {
        if ($Line.StartsWith('worktree ')) {
            $CurrentWtPath = $Line.Substring(9)
        } elseif ($Line.Length -eq 0) {
            $CurrentWtPath = ''
        } elseif ($Line -ceq "branch $TargetRef") {
            throw "账本分支 open/$ReviewId 当前正在 worktree [$CurrentWtPath] 中检出，请先切回 main 或分离头指针后重试，已保留草稿并中止"
        }
    }

    $TxText = "verify refs/heads/closed/$ReviewId`nverify refs/heads/abandoned/$ReviewId`nverify refs/ledger/open/$ReviewId`n$RefActionLines`n"
    $TxRes = Invoke-GitUtf8 -WorkingDirectory $ResolvedLedger -Arguments @('update-ref', '--stdin') -StdInUtf8 $TxText
    if ($TxRes.ExitCode -ne 0) {
        throw "账本引用事务提交失败（ExitCode=$($TxRes.ExitCode): $($TxRes.StdErr.Trim())），已保留草稿并中止"
    }

    if (-not $KeepInput) {
        Remove-Item -LiteralPath $ResolvedInput -Force -ErrorAction SilentlyContinue
    }

    Write-Output $NewCommit
} finally {
    if ($TmpWorkCreated -and (-not [string]::IsNullOrWhiteSpace($TmpWork))) {
        Remove-Item -LiteralPath $TmpWork -Recurse -Force -ErrorAction SilentlyContinue
    }
}
