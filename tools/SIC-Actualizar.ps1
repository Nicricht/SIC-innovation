# SIC Asistente: user-owned, CI-gated Windows updater. No admin or policy changes.
[CmdletBinding()]
param(
    [ValidateSet('Install','Run','Status','Uninstall','SelfTest','Native')]
    [string]$Mode = 'Install',
    [string]$ExtensionPath,
    [string]$BootstrapCommit,
    [string]$BootstrapWorkflowRun,
    [string]$Origin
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
$Receipt = Join-Path $HomeDir 'pending.json'
$NativeName = 'com.nicricht.sic_updater'
$NativeOrigin = 'chrome-extension://lflhmapnehihaaihccjhbnfjcpbaoecn/'
$NativeRegistry = "HKCU:\Software\Google\Chrome\NativeMessagingHosts\$NativeName"
$Log = Join-Path $HomeDir 'actualizacion.log'
$Api = "https://api.github.com/repos/$Repo"
$Raw = "https://raw.githubusercontent.com/$Repo"
$Headers = @{ Accept = 'application/vnd.github+json'; 'X-GitHub-Api-Version' = '2022-11-28' }

function Note([string]$Message) {
    $line = "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $Message"
    if ($Mode -ne 'Native') { Write-Host $line }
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
function Get-Candidates([version]$Installed, $Settings) {
    # A one-time candidate is explicitly pinned by the installer, never a moving PR.
    if ($Installed -lt [version]'0.4.12' -and $Settings.PSObject.Properties['bootstrapCommit'] -and $Settings.bootstrapCommit) {
        $pin = [string]$Settings.bootstrapCommit
        $runId = [string]$Settings.bootstrapRun
        if ($pin -cnotmatch '^[a-f0-9]{40}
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
function Install-Package([string]$Destination, [string]$Stage, [switch]$BrowserCoordinated) {
    if (-not $BrowserCoordinated -and (Is-ChromeOpen)) { Note 'Chrome is open; update deferred.'; return $false }
    $recovery = "$Destination.sic-recovery"
    if (Test-Path -LiteralPath $recovery) {
        Move-Item -LiteralPath $recovery -Destination "$Destination.sic-backup-$([guid]::NewGuid().ToString('N'))"
    }
    # Same-volume renames; live application is invoked only by the authorized extension when no course tab is open.
    if (-not $BrowserCoordinated -and (Is-ChromeOpen)) { return $false }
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
function Get-Fingerprint([string]$Folder) {
    if ((Get-Item -LiteralPath $Folder -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Unsafe stage directory.' }
    $entries = @(Get-ChildItem -LiteralPath $Folder -Recurse -Force)
    if ($entries.Count -gt 200 -or @($entries | Where-Object { $_.Attributes -band [IO.FileAttributes]::ReparsePoint }).Count) { throw 'Unsafe staged entries.' }
    $files = @($entries | Where-Object { -not $_.PSIsContainer } | Sort-Object FullName)
    if ($files.Count -lt 5 -or $files.Count -gt 100) { throw 'Invalid staged file count.' }
    $rows = foreach ($f in $files) {
        $relative = $f.FullName.Substring($Folder.Length+1).Replace('\','/')
        if (-not (Test-RelativePath $relative) -or $f.Length -gt 10MB) { throw 'Invalid staged file.' }
        "$relative|$((Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash)"
    }
    return ($rows -join "\n")
}
function Save-Pending([string]$Destination,[string]$Stage,[string]$Sha,[string]$Version) {
    $pending = "$Destination.sic-pending"
    $fingerprint = Get-Fingerprint $Stage
    if (Test-Path -LiteralPath $pending) {
        Move-Item -LiteralPath $pending -Destination "$pending.old-$([guid]::NewGuid().ToString('N'))"
    }
    Move-Item -LiteralPath $Stage -Destination $pending
    @{ sha=$Sha; version=$Version; fingerprint=$fingerprint } | ConvertTo-Json -Compress | Set-Content -LiteralPath "$Receipt.tmp" -Encoding UTF8
    Move-Item -LiteralPath "$Receipt.tmp" -Destination $Receipt -Force
    Note "Verified and staged $Version; waiting for SIC to be idle."
}
function Read-Pending([string]$Destination,[version]$Installed) {
    $pending = "$Destination.sic-pending"
    if (-not (Test-Path -LiteralPath $Receipt -PathType Leaf) -or -not (Test-Path -LiteralPath $pending -PathType Container)) { return $null }
    $r = Get-Content -LiteralPath $Receipt -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($r.sha -cnotmatch '^[a-f0-9]{40}
    if (-not (Test-Path -LiteralPath $Config -PathType Leaf)) { throw 'Run Install first.' }
    $lock = $null
    try { $lock = [IO.File]::Open((Join-Path $HomeDir 'update.lock'),'OpenOrCreate','ReadWrite','None') }
    catch [IO.IOException] { return }
    try {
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
        $existing = Read-Pending $dest $installed
        if ($null -ne $existing) {
            if (-not (Is-ChromeOpen)) { $null = Apply-Pending $dest $installed; return }
            # Refresh the channel candidate if needed, but do not redownload the same stage.
        }
        foreach ($sha in @(Get-Candidates $installed $cfg)) {
            $stage = "$dest.sic-stage-$([guid]::NewGuid().ToString('N'))"
            try {
                # Fetch only the manifest first, to avoid downloading unchanged packages.
                $candidate = Invoke-RestMethod -Uri "$Raw/$sha/extension/manifest.json" -TimeoutSec 20 -MaximumRedirection 0
                if ($candidate -is [string]) { $candidate = $candidate | ConvertFrom-Json }
                if ($candidate.name -cne 'SIC Asistente local' -or $candidate.version -notmatch '^\d{1,5}\.\d{1,5}\.\d{1,5}$') { throw 'Invalid candidate manifest.' }
                if ([version]$candidate.version -le $installed) { continue }
                if ($null -ne $existing -and [version]$existing.version -ge [version]$candidate.version) { return }
                New-Item -ItemType Directory -Path $stage | Out-Null
                $verified = Get-Package $sha $stage
                if ($verified.version -cne $candidate.version -or [version]$verified.version -le $installed) { throw 'Candidate version mismatch.' }
                Save-Pending $dest $stage $sha $verified.version
                if (-not (Is-ChromeOpen)) { $null = Apply-Pending $dest $installed }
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
    $settingsData = @{ extensionPath = $dest; channel = $Channel; bootstrapCommit = ''; bootstrapRun = '' }
    if ($BootstrapCommit -or $BootstrapWorkflowRun) {
        if ($BootstrapCommit -cnotmatch '^[a-f0-9]{40}
    $user = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    $action = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -Argument ('-NoProfile -NonInteractive -WindowStyle Hidden -File "' + $localScript + '" -Mode Run')
    $repeat = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Minutes 5) -RepetitionDuration (New-TimeSpan -Days 3650)
    $logon = New-ScheduledTaskTrigger -AtLogOn -User $user
    $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
    $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 4)
    Register-ScheduledTask -TaskName $Task -Action $action -Trigger @($repeat,$logon) -Principal $principal -Settings $settings -Description 'Updates only SIC from its CI-approved GitHub channel with coordinated Chrome extension reload.' -Force | Out-Null
    Note "Updater registered. Current extension: $($m.version). Checks every 5 minutes. Live reload requires extension 0.4.12 and no open course tabs."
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
    $ms = New-Object IO.MemoryStream
    Write-NativeMessage $ms @{op='apply';version='0.4.12'}
    $ms.Position = 0
    if (-not (Test-NativeRequest (Read-NativeMessage $ms))) { throw 'Native protocol roundtrip failed.' }
    $ms.Dispose()
    if (Test-NativeRequest ([pscustomobject]@{op='exec';version='0.4.12'})) { throw 'Unexpected native operation accepted.' }
    if (Test-NativeRequest ([pscustomobject]@{op='apply';version='0.4.12';path='C:\other'})) { throw 'Unexpected native parameter accepted.' }
    $temp = Join-Path ([IO.Path]::GetTempPath()) ('sic-test-'+[guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $temp | Out-Null
    try {
        foreach ($f in @('manifest.json','worker.js','panel.js','transcript-core.js','youtube.js')) {
            [IO.File]::WriteAllText((Join-Path $temp $f),'sample')
        }
        $one = Get-Fingerprint $temp
        [IO.File]::WriteAllText((Join-Path $temp 'worker.js'),'changed')
        if ($one -ceq (Get-Fingerprint $temp)) { throw 'Modified staged file not detected.' }
    } finally { Remove-Item -LiteralPath $temp -Recurse -Force }
    Write-Host 'SIC updater self-tests: OK'
}
# Do not change execution policy; TLS setting is for this process only.
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
switch ($Mode) {
    'Native' { Run-Native }
    'Install' { Install-Updater }
    'Run' { try { Run-Update } catch { Note "Update deferred: $($_.Exception.Message)"; exit 1 } }
    'Status' {
        Get-ScheduledTask -TaskName $Task -ErrorAction SilentlyContinue
        if (Test-Path -LiteralPath $Log) { Get-Content -LiteralPath $Log -Tail 12 }
    }
    'Uninstall' { Unregister-ScheduledTask -TaskName $Task -Confirm:$false -ErrorAction SilentlyContinue; if (Test-Path -LiteralPath $NativeRegistry) { Remove-Item -LiteralPath $NativeRegistry -Force }; Note 'Updater disabled. Extension and backups retained.' }
    'SelfTest' { Self-Test }
}
 -or $runId -notmatch '^\d{1,20}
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
) { throw 'Invalid bootstrap pin.' }
        $run = Get-Api "$Api/actions/runs/$runId"
        if (-not (Test-Approved $run $pin 'feat/sic-live-update' 'pull_request')) { throw 'Live update bootstrap has no passing CI.' }
        $pin
        return
    }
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
 -or $r.version -notmatch '^\d+\.\d+\.\d+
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
 -or $runId -notmatch '^\d{1,20}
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
) { throw 'Invalid bootstrap pin.' }
        $run = Get-Api "$Api/actions/runs/$runId"
        if (-not (Test-Approved $run $pin 'feat/sic-live-update' 'pull_request')) { throw 'Live update bootstrap has no passing CI.' }
        $pin
        return
    }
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
 -or [version]$r.version -le $Installed) { return $null }
    if ((Get-Fingerprint $pending) -cne $r.fingerprint) { throw 'Staged package integrity check failed.' }
    $m = Assert-Package $pending
    if ($m.version -cne $r.version) { throw 'Staged version mismatch.' }
    return $r
}
function Apply-Pending([string]$Destination,[version]$Installed,[switch]$BrowserCoordinated) {
    $r = Read-Pending $Destination $Installed
    if ($null -eq $r) { return $false }
    if (Install-Package $Destination "$Destination.sic-pending" -BrowserCoordinated:$BrowserCoordinated) {
        Remove-Item -LiteralPath $Receipt -Force
        Note "Installed $($r.version) from CI-approved commit $($r.sha)"
        return $true
    }
    return $false
}
function Read-Exact($Stream,[int]$Length) {
    $bytes = New-Object byte[] $Length
    $offset = 0
    while ($offset -lt $Length) {
        $n = $Stream.Read($bytes,$offset,$Length-$offset)
        if ($n -le 0) { throw 'Incomplete native message.' }
        $offset += $n
    }
    return ,$bytes
}
function Read-NativeMessage($Stream) {
    $length = [BitConverter]::ToUInt32((Read-Exact $Stream 4),0)
    if ($length -lt 2 -or $length -gt 4096) { throw 'Invalid native message size.' }
    return ([Text.Encoding]::UTF8.GetString((Read-Exact $Stream ([int]$length))) | ConvertFrom-Json)
}
function Write-NativeMessage($Stream,$Value) {
    $bytes = [Text.Encoding]::UTF8.GetBytes(($Value | ConvertTo-Json -Compress))
    $length = [BitConverter]::GetBytes([uint32]$bytes.Length)
    $Stream.Write($length,0,4); $Stream.Write($bytes,0,$bytes.Length); $Stream.Flush()
}
function Test-NativeRequest($Request) {
    return ($null -ne $Request -and @($Request.PSObject.Properties).Count -eq 2 -and
        $null -ne $Request.PSObject.Properties['op'] -and $null -ne $Request.PSObject.Properties['version'] -and
        $Request.op -ceq 'apply' -and $Request.version -match '^\d{1,5}\.\d{1,5}\.\d{1,5}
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
 -or $runId -notmatch '^\d{1,20}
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
) { throw 'Invalid bootstrap pin.' }
        $run = Get-Api "$Api/actions/runs/$runId"
        if (-not (Test-Approved $run $pin 'feat/sic-live-update' 'pull_request')) { throw 'Live update bootstrap has no passing CI.' }
        $pin
        return
    }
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
)
}
function Invoke-NativeUpdate($Request) {
    if (-not (Test-NativeRequest $Request)) { return @{ok=$false; error='INVALID_REQUEST'} }
    $lock = $null
    try { $lock = [IO.File]::Open((Join-Path $HomeDir 'update.lock'),'OpenOrCreate','ReadWrite','None') }
    catch [IO.IOException] { return @{ok=$false; error='BUSY'} }
    try {
        $cfg = Get-Content -LiteralPath $Config -Raw -Encoding UTF8 | ConvertFrom-Json
        $dest = Assert-Target ([string]$cfg.extensionPath)
        $m = Get-Manifest (Join-Path $dest 'manifest.json')
        if ([version]$m.version -lt [version]$Request.version) { throw 'Disk version behind browser.' }
        if ($m.version -ceq $Request.version) {
            $null = Apply-Pending $dest ([version]$m.version) -BrowserCoordinated
            $m = Get-Manifest (Join-Path $dest 'manifest.json')
        }
        return @{ok=$true; version=[string]$m.version}
    } finally { $lock.Dispose() }
}
function Run-Native {
    $out = [Console]::OpenStandardOutput()
    try {
        if ($Origin -cne $NativeOrigin) { throw 'Unexpected native caller.' }
        $message = Read-NativeMessage ([Console]::OpenStandardInput())
        $result = Invoke-NativeUpdate $message
        Write-NativeMessage $out $result
    } catch {
        Note "Native update deferred: $($_.Exception.Message)"
        Write-NativeMessage $out @{ok=$false; error='DEFERRED'}
    }
}
function Register-NativeHost {
    $hostManifest = Join-Path $HomeDir 'native-host.json'
    $launcher = Join-Path $HomeDir 'SIC-Native.cmd'
    $cmd = '@echo off' + [Environment]::NewLine + '"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -NonInteractive -File "%~dp0SIC-Actualizar.ps1" -Mode Native -Origin "%~1"' + [Environment]::NewLine
    [IO.File]::WriteAllText($launcher,$cmd,[Text.Encoding]::ASCII)
    $data = @{name=$NativeName;description='SIC approved-package updater';path=$launcher;type='stdio';allowed_origins=@($NativeOrigin)} | ConvertTo-Json -Compress
    [IO.File]::WriteAllText($hostManifest,$data,(New-Object Text.UTF8Encoding($false)))
    New-Item -Path $NativeRegistry -Force | Out-Null
    Set-Item -LiteralPath $NativeRegistry -Value $hostManifest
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
 -or $runId -notmatch '^\d{1,20}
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
) { throw 'Invalid bootstrap pin.' }
        $run = Get-Api "$Api/actions/runs/$runId"
        if (-not (Test-Approved $run $pin 'feat/sic-live-update' 'pull_request')) { throw 'Live update bootstrap has no passing CI.' }
        $pin
        return
    }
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
 -or $BootstrapWorkflowRun -notmatch '^\d{1,20}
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
 -or $runId -notmatch '^\d{1,20}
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
) { throw 'Invalid bootstrap pin.' }
        $run = Get-Api "$Api/actions/runs/$runId"
        if (-not (Test-Approved $run $pin 'feat/sic-live-update' 'pull_request')) { throw 'Live update bootstrap has no passing CI.' }
        $pin
        return
    }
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
 -or $r.version -notmatch '^\d+\.\d+\.\d+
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
 -or $runId -notmatch '^\d{1,20}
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
) { throw 'Invalid bootstrap pin.' }
        $run = Get-Api "$Api/actions/runs/$runId"
        if (-not (Test-Approved $run $pin 'feat/sic-live-update' 'pull_request')) { throw 'Live update bootstrap has no passing CI.' }
        $pin
        return
    }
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
 -or [version]$r.version -le $Installed) { return $null }
    if ((Get-Fingerprint $pending) -cne $r.fingerprint) { throw 'Staged package integrity check failed.' }
    $m = Assert-Package $pending
    if ($m.version -cne $r.version) { throw 'Staged version mismatch.' }
    return $r
}
function Apply-Pending([string]$Destination,[version]$Installed,[switch]$BrowserCoordinated) {
    $r = Read-Pending $Destination $Installed
    if ($null -eq $r) { return $false }
    if (Install-Package $Destination "$Destination.sic-pending" -BrowserCoordinated:$BrowserCoordinated) {
        Remove-Item -LiteralPath $Receipt -Force
        Note "Installed $($r.version) from CI-approved commit $($r.sha)"
        return $true
    }
    return $false
}
function Read-Exact($Stream,[int]$Length) {
    $bytes = New-Object byte[] $Length
    $offset = 0
    while ($offset -lt $Length) {
        $n = $Stream.Read($bytes,$offset,$Length-$offset)
        if ($n -le 0) { throw 'Incomplete native message.' }
        $offset += $n
    }
    return ,$bytes
}
function Read-NativeMessage($Stream) {
    $length = [BitConverter]::ToUInt32((Read-Exact $Stream 4),0)
    if ($length -lt 2 -or $length -gt 4096) { throw 'Invalid native message size.' }
    return ([Text.Encoding]::UTF8.GetString((Read-Exact $Stream ([int]$length))) | ConvertFrom-Json)
}
function Write-NativeMessage($Stream,$Value) {
    $bytes = [Text.Encoding]::UTF8.GetBytes(($Value | ConvertTo-Json -Compress))
    $length = [BitConverter]::GetBytes([uint32]$bytes.Length)
    $Stream.Write($length,0,4); $Stream.Write($bytes,0,$bytes.Length); $Stream.Flush()
}
function Test-NativeRequest($Request) {
    return ($null -ne $Request -and @($Request.PSObject.Properties).Count -eq 2 -and
        $null -ne $Request.PSObject.Properties['op'] -and $null -ne $Request.PSObject.Properties['version'] -and
        $Request.op -ceq 'apply' -and $Request.version -match '^\d{1,5}\.\d{1,5}\.\d{1,5}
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
 -or $runId -notmatch '^\d{1,20}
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
) { throw 'Invalid bootstrap pin.' }
        $run = Get-Api "$Api/actions/runs/$runId"
        if (-not (Test-Approved $run $pin 'feat/sic-live-update' 'pull_request')) { throw 'Live update bootstrap has no passing CI.' }
        $pin
        return
    }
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
)
}
function Invoke-NativeUpdate($Request) {
    if (-not (Test-NativeRequest $Request)) { return @{ok=$false; error='INVALID_REQUEST'} }
    $lock = $null
    try { $lock = [IO.File]::Open((Join-Path $HomeDir 'update.lock'),'OpenOrCreate','ReadWrite','None') }
    catch [IO.IOException] { return @{ok=$false; error='BUSY'} }
    try {
        $cfg = Get-Content -LiteralPath $Config -Raw -Encoding UTF8 | ConvertFrom-Json
        $dest = Assert-Target ([string]$cfg.extensionPath)
        $m = Get-Manifest (Join-Path $dest 'manifest.json')
        if ([version]$m.version -lt [version]$Request.version) { throw 'Disk version behind browser.' }
        if ($m.version -ceq $Request.version) {
            $null = Apply-Pending $dest ([version]$m.version) -BrowserCoordinated
            $m = Get-Manifest (Join-Path $dest 'manifest.json')
        }
        return @{ok=$true; version=[string]$m.version}
    } finally { $lock.Dispose() }
}
function Run-Native {
    $out = [Console]::OpenStandardOutput()
    try {
        if ($Origin -cne $NativeOrigin) { throw 'Unexpected native caller.' }
        $message = Read-NativeMessage ([Console]::OpenStandardInput())
        $result = Invoke-NativeUpdate $message
        Write-NativeMessage $out $result
    } catch {
        Note "Native update deferred: $($_.Exception.Message)"
        Write-NativeMessage $out @{ok=$false; error='DEFERRED'}
    }
}
function Register-NativeHost {
    $hostManifest = Join-Path $HomeDir 'native-host.json'
    $launcher = Join-Path $HomeDir 'SIC-Native.cmd'
    $cmd = '@echo off' + [Environment]::NewLine + '"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -NonInteractive -File "%~dp0SIC-Actualizar.ps1" -Mode Native -Origin "%~1"' + [Environment]::NewLine
    [IO.File]::WriteAllText($launcher,$cmd,[Text.Encoding]::ASCII)
    $data = @{name=$NativeName;description='SIC approved-package updater';path=$launcher;type='stdio';allowed_origins=@($NativeOrigin)} | ConvertTo-Json -Compress
    [IO.File]::WriteAllText($hostManifest,$data,(New-Object Text.UTF8Encoding($false)))
    New-Item -Path $NativeRegistry -Force | Out-Null
    Set-Item -LiteralPath $NativeRegistry -Value $hostManifest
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
 -or $runId -notmatch '^\d{1,20}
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
) { throw 'Invalid bootstrap pin.' }
        $run = Get-Api "$Api/actions/runs/$runId"
        if (-not (Test-Approved $run $pin 'feat/sic-live-update' 'pull_request')) { throw 'Live update bootstrap has no passing CI.' }
        $pin
        return
    }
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
) { throw 'Both immutable bootstrap commit and CI run are required.' }
        $run = Get-Api "$Api/actions/runs/$BootstrapWorkflowRun"
        if (-not (Test-Approved $run $BootstrapCommit 'feat/sic-live-update' 'pull_request')) { throw 'Bootstrap CI not approved.' }
        $settingsData.bootstrapCommit = $BootstrapCommit
        $settingsData.bootstrapRun = $BootstrapWorkflowRun
    }
    $settingsData | ConvertTo-Json | Set-Content -LiteralPath $Config -Encoding UTF8
    Register-NativeHost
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
 -or $runId -notmatch '^\d{1,20}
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
) { throw 'Invalid bootstrap pin.' }
        $run = Get-Api "$Api/actions/runs/$runId"
        if (-not (Test-Approved $run $pin 'feat/sic-live-update' 'pull_request')) { throw 'Live update bootstrap has no passing CI.' }
        $pin
        return
    }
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
 -or $r.version -notmatch '^\d+\.\d+\.\d+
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
 -or $runId -notmatch '^\d{1,20}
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
) { throw 'Invalid bootstrap pin.' }
        $run = Get-Api "$Api/actions/runs/$runId"
        if (-not (Test-Approved $run $pin 'feat/sic-live-update' 'pull_request')) { throw 'Live update bootstrap has no passing CI.' }
        $pin
        return
    }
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
 -or [version]$r.version -le $Installed) { return $null }
    if ((Get-Fingerprint $pending) -cne $r.fingerprint) { throw 'Staged package integrity check failed.' }
    $m = Assert-Package $pending
    if ($m.version -cne $r.version) { throw 'Staged version mismatch.' }
    return $r
}
function Apply-Pending([string]$Destination,[version]$Installed,[switch]$BrowserCoordinated) {
    $r = Read-Pending $Destination $Installed
    if ($null -eq $r) { return $false }
    if (Install-Package $Destination "$Destination.sic-pending" -BrowserCoordinated:$BrowserCoordinated) {
        Remove-Item -LiteralPath $Receipt -Force
        Note "Installed $($r.version) from CI-approved commit $($r.sha)"
        return $true
    }
    return $false
}
function Read-Exact($Stream,[int]$Length) {
    $bytes = New-Object byte[] $Length
    $offset = 0
    while ($offset -lt $Length) {
        $n = $Stream.Read($bytes,$offset,$Length-$offset)
        if ($n -le 0) { throw 'Incomplete native message.' }
        $offset += $n
    }
    return ,$bytes
}
function Read-NativeMessage($Stream) {
    $length = [BitConverter]::ToUInt32((Read-Exact $Stream 4),0)
    if ($length -lt 2 -or $length -gt 4096) { throw 'Invalid native message size.' }
    return ([Text.Encoding]::UTF8.GetString((Read-Exact $Stream ([int]$length))) | ConvertFrom-Json)
}
function Write-NativeMessage($Stream,$Value) {
    $bytes = [Text.Encoding]::UTF8.GetBytes(($Value | ConvertTo-Json -Compress))
    $length = [BitConverter]::GetBytes([uint32]$bytes.Length)
    $Stream.Write($length,0,4); $Stream.Write($bytes,0,$bytes.Length); $Stream.Flush()
}
function Test-NativeRequest($Request) {
    return ($null -ne $Request -and @($Request.PSObject.Properties).Count -eq 2 -and
        $null -ne $Request.PSObject.Properties['op'] -and $null -ne $Request.PSObject.Properties['version'] -and
        $Request.op -ceq 'apply' -and $Request.version -match '^\d{1,5}\.\d{1,5}\.\d{1,5}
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
 -or $runId -notmatch '^\d{1,20}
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
) { throw 'Invalid bootstrap pin.' }
        $run = Get-Api "$Api/actions/runs/$runId"
        if (-not (Test-Approved $run $pin 'feat/sic-live-update' 'pull_request')) { throw 'Live update bootstrap has no passing CI.' }
        $pin
        return
    }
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
)
}
function Invoke-NativeUpdate($Request) {
    if (-not (Test-NativeRequest $Request)) { return @{ok=$false; error='INVALID_REQUEST'} }
    $lock = $null
    try { $lock = [IO.File]::Open((Join-Path $HomeDir 'update.lock'),'OpenOrCreate','ReadWrite','None') }
    catch [IO.IOException] { return @{ok=$false; error='BUSY'} }
    try {
        $cfg = Get-Content -LiteralPath $Config -Raw -Encoding UTF8 | ConvertFrom-Json
        $dest = Assert-Target ([string]$cfg.extensionPath)
        $m = Get-Manifest (Join-Path $dest 'manifest.json')
        if ([version]$m.version -lt [version]$Request.version) { throw 'Disk version behind browser.' }
        if ($m.version -ceq $Request.version) {
            $null = Apply-Pending $dest ([version]$m.version) -BrowserCoordinated
            $m = Get-Manifest (Join-Path $dest 'manifest.json')
        }
        return @{ok=$true; version=[string]$m.version}
    } finally { $lock.Dispose() }
}
function Run-Native {
    $out = [Console]::OpenStandardOutput()
    try {
        if ($Origin -cne $NativeOrigin) { throw 'Unexpected native caller.' }
        $message = Read-NativeMessage ([Console]::OpenStandardInput())
        $result = Invoke-NativeUpdate $message
        Write-NativeMessage $out $result
    } catch {
        Note "Native update deferred: $($_.Exception.Message)"
        Write-NativeMessage $out @{ok=$false; error='DEFERRED'}
    }
}
function Register-NativeHost {
    $hostManifest = Join-Path $HomeDir 'native-host.json'
    $launcher = Join-Path $HomeDir 'SIC-Native.cmd'
    $cmd = '@echo off' + [Environment]::NewLine + '"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -NonInteractive -File "%~dp0SIC-Actualizar.ps1" -Mode Native -Origin "%~1"' + [Environment]::NewLine
    [IO.File]::WriteAllText($launcher,$cmd,[Text.Encoding]::ASCII)
    $data = @{name=$NativeName;description='SIC approved-package updater';path=$launcher;type='stdio';allowed_origins=@($NativeOrigin)} | ConvertTo-Json -Compress
    [IO.File]::WriteAllText($hostManifest,$data,(New-Object Text.UTF8Encoding($false)))
    New-Item -Path $NativeRegistry -Force | Out-Null
    Set-Item -LiteralPath $NativeRegistry -Value $hostManifest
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
 -or $runId -notmatch '^\d{1,20}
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
) { throw 'Invalid bootstrap pin.' }
        $run = Get-Api "$Api/actions/runs/$runId"
        if (-not (Test-Approved $run $pin 'feat/sic-live-update' 'pull_request')) { throw 'Live update bootstrap has no passing CI.' }
        $pin
        return
    }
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
