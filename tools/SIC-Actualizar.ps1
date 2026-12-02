# SIC Asistente: user-owned, CI-gated Windows updater. No admin or policy changes.
[CmdletBinding()]
param(
    [ValidateSet('Install','Run','Status','Uninstall','SelfTest')]
    [string]$Mode = 'Install',
    [string]$ExtensionPath
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$Repo = 'Nicricht/SIC-innovation'
$Channel = 'dev/sic-asistente'
$Workflow = '437954689'
$Bootstrap = '2547ee6edf6a81ce6b5be4630c7dbdd95186ebe1'
$BootstrapRun = '46856484039'
$Task = 'SIC Asistente - Actualizador'
$HomeDir = Join-Path $env:LOCALAPPDATA 'SIC-Asistente-Updater'
$Config = Join-Path $HomeDir 'config.json'
$Log = Join-Path $HomeDir 'actualizacion.log'
$Api = "https://api.github.com/repos/$Repo"
$Raw = "https://raw.githubusercontent.com/$Repo"
$Headers = @{ Accept = 'application/vnd.github+json'; 'X-GitHub-Api-Version' = '2022-11-28' }

function Note([string]$Message) {
    $line = "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $Message"
    Write-Host $line
    if (Test-Path -LiteralPath $HomeDir) {
        if ((Test-Path -LiteralPath $Log) -and (Get-Item -LiteralPath $Log).Length -gt 1MB) {
            Move-Item -LiteralPath $Log -Destination "$Log.previous" -Force
        }
        Add-Content -LiteralPath $Log -Value $line -Encoding UTF8
    }
}
function Get-Api([string]$Url) {
    Invoke-RestMethod -Uri $Url -Headers $Headers -UserAgent 'SIC-Asistente-Updater/1.0' -TimeoutSec 25 -MaximumRedirection 0
}
function Get-Manifest([string]$Path) {
    $m = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($m.name -cne 'SIC Asistente local' -or $m.manifest_version -ne 3 -or $m.version -notmatch '^\d{1,5}\.\d{1,5}\.\d{1,5}$') {
        throw 'Unexpected SIC manifest.'
    }
    return $m
}
function Test-Approved($Run, [string]$Sha, [string]$Branch, [string]$Event) {
    return ($Run.head_sha -ceq $Sha -and $Run.head_branch -ceq $Branch -and
        [string]$Run.workflow_id -eq $Workflow -and $Run.repository.full_name -ieq $Repo -and
        $Run.event -ceq $Event -and $Run.status -ceq 'completed' -and $Run.conclusion -ceq 'success')
}
function Get-Candidates([version]$Installed) {
    # Only the exact current head of the fixed development channel with passing PUSH CI.
    $ref = Get-Api "$Api/git/ref/heads/$Channel"
    $sha = [string]$ref.object.sha
    if ($sha -cnotmatch '^[a-f0-9]{40}$') { throw 'Invalid Git commit.' }
    $q = [uri]::EscapeDataString($Channel)
    $runs = Get-Api "$Api/actions/workflows/$Workflow/runs?branch=$q&event=push&head_sha=$sha&per_page=10"
    $latest = @($runs.workflow_runs | Sort-Object { [long]$_.id } -Descending | Select-Object -First 1)
    if ($latest.Count -eq 1 -and (Test-Approved $latest[0] $sha $Channel 'push')) { $sha }
    else { Note 'Channel head has no successful push CI; leaving it uninstalled.' }
    # Known passing 0.4.11 candidate, until the regular channel catches up.
    if ($Installed -lt [version]'0.4.11' -and $sha -ne $Bootstrap) {
        $run = Get-Api "$Api/actions/runs/$BootstrapRun"
        if (Test-Approved $run $Bootstrap 'fix/sic-embedded-player-0411' 'pull_request') { $Bootstrap }
    }
}
function Get-BlobHash([byte[]]$Bytes) {
    $prefix = [Text.Encoding]::ASCII.GetBytes("blob $($Bytes.Length)" + [char]0)
    $sha1 = [Security.Cryptography.SHA1]::Create()
    try { return ([BitConverter]::ToString($sha1.ComputeHash([byte[]]($prefix + $Bytes)))).Replace('-','').ToLowerInvariant() }
    finally { $sha1.Dispose() }
}
function Test-RelativePath([string]$Path) {
    if (-not $Path -or $Path.Length -gt 200) { return $false }
    foreach ($part in ($Path -split '/')) {
        if ($part -notmatch '^[A-Za-z0-9_][A-Za-z0-9_.-]*$' -or $part.EndsWith('.') -or
            $part -match '^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(\.|$)') { return $false }
    }
    return $true
}
function Is-ChromeOpen {
    return (@(Get-Process -Name chrome -ErrorAction SilentlyContinue).Count -gt 0)
}
function Assert-Target([string]$Path) {
    if (-not [IO.Path]::IsPathRooted($Path)) { throw 'Use an absolute extension path.' }
    $full = [IO.Path]::GetFullPath($Path).TrimEnd('\')
    $profile = [IO.Path]::GetFullPath($env:USERPROFILE).TrimEnd('\') + '\'
    if (-not $full.StartsWith($profile,[StringComparison]::OrdinalIgnoreCase) -or
        (Split-Path -Leaf $full) -cne 'extension') { throw 'Expected the SIC extension directory under your profile.' }
    # Reject junctions and symlinks from target to user profile.
    $probe = $full
    while ($probe.StartsWith($profile,[StringComparison]::OrdinalIgnoreCase)) {
        if ((Test-Path -LiteralPath $probe) -and ((Get-Item -LiteralPath $probe -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw 'Reparse points are not supported.'
        }
        $probe = Split-Path -Parent $probe
    }
    return $full
}
function Assert-Package([string]$Folder) {
    $m = Get-Manifest (Join-Path $Folder 'manifest.json')
    $required = @('manifest.json', 'worker.js', 'panel.js', 'transcript-core.js', 'youtube.js')
    foreach ($f in $required) {
        if (-not (Test-Path -LiteralPath (Join-Path $Folder $f) -PathType Leaf)) { throw "Missing package file: $f" }
    }
    return $m
}
function Get-Package([string]$Sha, [string]$Folder) {
    if ($Sha -cnotmatch '^[a-f0-9]{40}$') { throw 'Invalid package SHA.' }
    $commit = Get-Api "$Api/git/commits/$Sha"
    $treeSha = [string]$commit.tree.sha
    if ($treeSha -cnotmatch '^[a-f0-9]{40}$') { throw 'Invalid tree.' }
    $tree = Get-Api "$Api/git/trees/$($treeSha)?recursive=1"
    if ($tree.truncated) { throw 'Incomplete repository tree.' }
    $items = @($tree.tree | Where-Object { $_.path -clike 'extension/*' -and $_.type -ne 'tree' })
    if ($items.Count -lt 5 -or $items.Count -gt 100) { throw 'Unexpected package file count.' }
    $total = 0
    $seen = @{}
    foreach ($item in $items) {
        $relative = $item.path.Substring('extension/'.Length)
        if ($item.type -ne 'blob' -or $item.mode -ne '100644' -or -not (Test-RelativePath $relative) -or $seen.ContainsKey($relative) -or
            $item.sha -cnotmatch '^[a-f0-9]{40}$' -or $item.size -lt 0 -or $item.size -gt 10MB) { throw 'Unsafe package entry.' }
        $seen[$relative] = $true
        $total += [long]$item.size
        if ($total -gt 20MB) { throw 'Package exceeds size limit.' }
        $target = Join-Path $Folder ($relative.Replace('/','\'))
        $parent = Split-Path -Parent $target
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
        $encoded = (($relative -split '/') | ForEach-Object { [uri]::EscapeDataString($_) }) -join '/'
        Invoke-WebRequest -UseBasicParsing -Uri "$Raw/$Sha/extension/$encoded" -OutFile $target -TimeoutSec 30 -MaximumRedirection 0
        $bytes = [IO.File]::ReadAllBytes($target)
        if ($bytes.Length -ne $item.size -or (Get-BlobHash $bytes) -cne $item.sha) { throw "Integrity check failed: $relative" }
    }
    return (Assert-Package $Folder)
}
function Install-Package([string]$Destination, [string]$Stage) {
    if (Is-ChromeOpen) { Note 'Chrome is open; update deferred.'; return $false }
    $recovery = "$Destination.sic-recovery"
    if (Test-Path -LiteralPath $recovery) {
        Move-Item -LiteralPath $recovery -Destination "$Destination.sic-backup-$([guid]::NewGuid().ToString('N'))"
    }
    # Same-volume directory renames; never change files of a running Chrome instance intentionally.
    if (Is-ChromeOpen) { return $false }
    Move-Item -LiteralPath $Destination -Destination $recovery
    try {
        Move-Item -LiteralPath $Stage -Destination $Destination
        $null = Assert-Package $Destination
    } catch {
        if (Test-Path -LiteralPath $Destination) {
            Move-Item -LiteralPath $Destination -Destination "$Destination.sic-failed-$([guid]::NewGuid().ToString('N'))"
        }
        Move-Item -LiteralPath $recovery -Destination $Destination
        throw
    }
    return $true
}
function Run-Update {
    if (-not (Test-Path -LiteralPath $Config -PathType Leaf)) { throw 'Run Install first.' }
    $lock = $null
    try { $lock = [IO.File]::Open((Join-Path $HomeDir 'update.lock'),'OpenOrCreate','ReadWrite','None') }
    catch [IO.IOException] { return }
    try {
        if (Is-ChromeOpen) { return }
        $cfg = Get-Content -LiteralPath $Config -Raw -Encoding UTF8 | ConvertFrom-Json
        $dest = Assert-Target ([string]$cfg.extensionPath)
        if (-not (Test-Path -LiteralPath $dest)) {
            if (-not (Test-Path -LiteralPath "$dest.sic-recovery" -PathType Container)) { throw 'Extension folder not found.' }
            if (Is-ChromeOpen) { return }
            Move-Item -LiteralPath "$dest.sic-recovery" -Destination $dest
            Note 'Restored previous package after interrupted update.'
        }
        $current = Get-Manifest (Join-Path $dest 'manifest.json')
        $installed = [version]$current.version
        foreach ($sha in @(Get-Candidates $installed)) {
            $stage = "$dest.sic-stage-$([guid]::NewGuid().ToString('N'))"
            try {
                # Fetch only the manifest first, to avoid downloading unchanged packages.
                $candidate = Invoke-RestMethod -Uri "$Raw/$sha/extension/manifest.json" -TimeoutSec 20 -MaximumRedirection 0
                if ($candidate -is [string]) { $candidate = $candidate | ConvertFrom-Json }
                if ($candidate.name -cne 'SIC Asistente local' -or $candidate.version -notmatch '^\d{1,5}\.\d{1,5}\.\d{1,5}$') { throw 'Invalid candidate manifest.' }
                if ([version]$candidate.version -le $installed) { continue }
                if (Is-ChromeOpen) { return }
                New-Item -ItemType Directory -Path $stage | Out-Null
                $verified = Get-Package $sha $stage
                if ($verified.version -cne $candidate.version -or [version]$verified.version -le $installed) { throw 'Candidate version mismatch.' }
                if (Install-Package $dest $stage) { Note "Installed $($verified.version) from CI-approved commit $sha"; return }
                return
            } finally {
                if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
            }
        }
        Note "No newer approved version. Installed: $installed."
    } finally { $lock.Dispose() }
}
function Install-Updater {
    if (-not $ExtensionPath) {
        $snapshot = 'SIC-innovation-626027b7d5cfbead5ad79d0bb7306ac468318dac'
        $ExtensionPath = Join-Path (Join-Path (Join-Path $env:USERPROFILE 'Downloads') $snapshot) "$snapshot\extension"
    }
    $dest = Assert-Target $ExtensionPath
    $m = Get-Manifest (Join-Path $dest 'manifest.json')
    New-Item -ItemType Directory -Path $HomeDir -Force | Out-Null
    $localScript = Join-Path $HomeDir 'SIC-Actualizar.ps1'
    if ([IO.Path]::GetFullPath($PSCommandPath) -ine [IO.Path]::GetFullPath($localScript)) {
        Copy-Item -LiteralPath $PSCommandPath -Destination $localScript -Force
    }
    @{ extensionPath = $dest; channel = $Channel } | ConvertTo-Json | Set-Content -LiteralPath $Config -Encoding UTF8
    $user = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    $action = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -Argument ('-NoProfile -NonInteractive -WindowStyle Hidden -File "' + $localScript + '" -Mode Run')
    $repeat = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Minutes 5) -RepetitionDuration (New-TimeSpan -Days 3650)
    $logon = New-ScheduledTaskTrigger -AtLogOn -User $user
    $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
    $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 4)
    Register-ScheduledTask -TaskName $Task -Action $action -Trigger @($repeat,$logon) -Principal $principal -Settings $settings -Description 'Updates only SIC from its CI-approved GitHub channel when Chrome is closed.' -Force | Out-Null
    Note "Updater registered. Current extension: $($m.version). Checks every 5 minutes when Chrome is closed."
    Start-ScheduledTask -TaskName $Task
}
function Self-Test {
    if ((Get-BlobHash ([Text.Encoding]::ASCII.GetBytes('hello'))) -cne 'b6fc4c620b67d95f953a5c1c1230aaab5db5a1b0') { throw 'Blob hash test failed.' }
    foreach ($p in @('manifest.json','icons/icon-128.png','nested/file.js')) {
        if (-not (Test-RelativePath $p)) { throw "Rejected valid path: $p" }
    }
    foreach ($p in @('../worker.js','x/../y','/worker.js','x\y','CON.js','a.','x:ads','//host/share','')) {
        if (Test-RelativePath $p) { throw "Accepted unsafe path: $p" }
    }
    $run = [pscustomobject]@{head_sha=$Bootstrap;head_branch=$Channel;workflow_id=[long]$Workflow;repository=[pscustomobject]@{full_name=$Repo};event='push';status='completed';conclusion='success'}
    if (-not (Test-Approved $run $Bootstrap $Channel 'push')) { throw 'Approved CI rejected.' }
    foreach ($bad in @('failure','cancelled','skipped','neutral')) {
        $run.conclusion=$bad
        if (Test-Approved $run $Bootstrap $Channel 'push') { throw 'Bad CI accepted.' }
    }
    $run.conclusion='success'
    if (Test-Approved $run ('0'*40) $Channel 'push') { throw 'Wrong commit accepted.' }
    if (Test-Approved $run $Bootstrap 'other-branch' 'push') { throw 'Wrong branch accepted.' }
    if (Test-Approved $run $Bootstrap $Channel 'pull_request') { throw 'Wrong event accepted.' }
    Write-Host 'SIC updater self-tests: OK'
}
# Do not change execution policy; TLS setting is for this process only.
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
switch ($Mode) {
    'Install' { Install-Updater }
    'Run' { try { Run-Update } catch { Note "Update deferred: $($_.Exception.Message)"; exit 1 } }
    'Status' {
        Get-ScheduledTask -TaskName $Task -ErrorAction SilentlyContinue
        if (Test-Path -LiteralPath $Log) { Get-Content -LiteralPath $Log -Tail 12 }
    }
    'Uninstall' { Unregister-ScheduledTask -TaskName $Task -Confirm:$false -ErrorAction SilentlyContinue; Note 'Updater disabled. Extension and backups retained.' }
    'SelfTest' { Self-Test }
}
