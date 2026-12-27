# Windows PowerShell 5.1+; project-scoped cleanup. No global process-name kills.
[CmdletBinding(SupportsShouldProcess=$true)]
param([Parameter(Mandatory=$true)][string]$ProjectRoot,
      [ValidateSet('Debug','Reset')][string]$Mode='Debug',
      [switch]$ForceConfiguredPorts,
      [switch]$SkipHandleScan)
$ErrorActionPreference='Stop'
$ProjectRoot=(Resolve-Path -LiteralPath $ProjectRoot).Path.TrimEnd('\','/')
if ($ProjectRoot -eq [IO.Path]::GetPathRoot($ProjectRoot).TrimEnd('\','/')) { throw 'Refusing to clean a drive root.' }
if (!(Test-Path -LiteralPath $ProjectRoot -PathType Container)) { throw 'Project directory not found.' }
if (!(Get-ChildItem -LiteralPath $ProjectRoot -Filter '*.csproj' -File -ErrorAction SilentlyContinue)) { throw 'Refusing cleanup outside a developer project.' }
if (!$PSCmdlet.ShouldProcess($ProjectRoot,"Stop MSUO processes ($Mode mode)")) { return }
# Snapshot once per pass; never terminate editors, terminals or unrelated tools.
$runtime = Join-Path $ProjectRoot '.msuo\runtime'
$projectPattern=[regex]::Escape($ProjectRoot)+'(?=[\\/"\s]|$)'
$runtimePattern=[regex]::Escape($runtime)+'(?=[\\/"\s]|$)'
$runtimeNames='^(dotnet|MSUO-Kernel|MSUOFirebaseDBSync|MSUOStandalone|cloudflared|java|javaw|node|firebase|git)(\.exe)?$'
$excluded='^(Code|Code - Insiders|atom|devenv|explorer|WindowsTerminal|OpenConsole|conhost|System|Registry|smss|csrss|wininit|winlogon|services|lsass|svchost|dwm|fontdrvhost|MsMpEng|SecurityHealthService|WmiPrvSE|audiodg|OneDrive)(\.exe)?$'
$shellNames='^(powershell|pwsh|cmd)(\.exe)?$'
function Get-ProcessSnapshot {
    $items=@(Get-CimInstance Win32_Process -Property ProcessId,ParentProcessId,CreationDate,Name,CommandLine,ExecutablePath)
    $index=@{}
    foreach ($item in $items) { $index[[int]$item.ProcessId]=$item }
    $protected=@([int]$PID,0,4)
    $cursor=[int]$PID
    while ($index.ContainsKey($cursor)) {
        $cursor=[int]$index[$cursor].ParentProcessId
        if ($protected -contains $cursor) { break }
        $protected += $cursor
    }
    [pscustomobject]@{ Items=$items; Index=$index; Protected=$protected }
}
function Get-HandleTool {
    # Optional diagnostics only: never download tools on debugger shutdown or rename failure.
    $cmd=Get-Command handle64.exe,handle.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    $exe=if ($cmd) { $cmd.Source } else { Join-Path $env:LOCALAPPDATA 'MSUO\Tools\Handle\handle64.exe' }
    if (!(Test-Path -LiteralPath $exe -PathType Leaf)) { return }
    $sig=Get-AuthenticodeSignature -LiteralPath $exe
    if ($sig.Status -eq 'Valid' -and $sig.SignerCertificate.Subject -match 'Microsoft Corporation') { return $exe }
    Write-Warning 'Skipping Handle: Microsoft signature could not be verified.'
}
function Get-LockOwners {
    $identity=[Security.Principal.WindowsIdentity]::GetCurrent()
    $principal=[Security.Principal.WindowsPrincipal]::new($identity)
    if (!$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { Write-Warning 'Optional Handle diagnostics require an elevated terminal.'; return }
    try { $tool=Get-HandleTool } catch { Write-Warning "Handle tool verification failed: $($_.Exception.Message)"; return }
    if (!$tool) { Write-Warning 'Sysinternals Handle is not installed or verified; skipping optional diagnostics.'; return }
    # Bound the optional external scan so a blocked tool cannot stall Reset.
    $stdout=[IO.Path]::GetTempFileName(); $stderr=[IO.Path]::GetTempFileName()
    $scan=$null
    try {
        $scan=Start-Process -FilePath $tool -ArgumentList @('-accepteula','-nobanner',('"'+$ProjectRoot+'"')) -RedirectStandardOutput $stdout -RedirectStandardError $stderr -WindowStyle Hidden -PassThru
        if (!$scan.WaitForExit(3500)) { $scan.Kill(); Write-Warning 'Handle scan exceeded 3.5 seconds; skipping.'; return }
        foreach ($line in @(Get-Content -LiteralPath $stdout)) {
            if ($line -match $projectPattern -and $line -match '\bpid:\s*(\d+)\b') {
                Write-Host "Project handle: $line"
                [int]$Matches[1]
            }
        }
        if ($scan.ExitCode -ne 0) { Write-Warning "Handle exited with code $($scan.ExitCode)." }
    } catch { Write-Warning "Handle diagnostics unavailable: $($_.Exception.Message)" }
    finally {
        if ($scan) { $scan.Dispose() }
        Remove-Item -LiteralPath $stdout,$stderr -Force -ErrorAction SilentlyContinue
    }
}

# Read the actual developer configuration and the runtime copy, not the template.
$ports = @{}
function Add-ConfiguredPort {
    param($Value,[string]$Label)
    $n = 0
    if ([int]::TryParse([string]$Value,[ref]$n) -and $n -ge 1 -and $n -le 65535) { $ports[$n] = $Label }
}
function Read-LocalEndpoint {
    param($Value,[string]$Label)
    $endpoint = [string]$Value
    if ($endpoint -match '^(?:https?://)?(?:localhost|127(?:\.\d{1,3}){3}|\[::1\]|0\.0\.0\.0|\[::\]):(\d{1,5})/?$') {
        Add-ConfiguredPort $Matches[1] $Label
    } elseif ($endpoint) { Write-Host "Skipping non-local or invalid endpoint ($Label)." }
}
foreach ($configPath in @((Join-Path $ProjectRoot 'config.json'),(Join-Path $runtime 'config.json'))) {
    if (!(Test-Path -LiteralPath $configPath -PathType Leaf)) { continue }
    try {
        $cfg = Get-Content -LiteralPath $configPath -Raw | ConvertFrom-Json
        Add-ConfiguredPort $cfg.Kernel.Port 'Kernel'
        Read-LocalEndpoint $cfg.Kernel.Database.Vendor.Firestore.EmulatorHost 'Firestore emulator'
    } catch { Write-Warning "Could not parse $configPath : $($_.Exception.Message)" }
}
# Firebase CLI may also open UI, hub, logging or other emulator ports.
foreach ($firebasePath in @((Join-Path $ProjectRoot 'firebase.json'),(Join-Path $runtime 'firebase.json'),(Join-Path $runtime 'firebase-data\firebase.json'))) {
    if (!(Test-Path -LiteralPath $firebasePath -PathType Leaf)) { continue }
    try {
        $fb = Get-Content -LiteralPath $firebasePath -Raw | ConvertFrom-Json
        foreach ($entry in $fb.emulators.PSObject.Properties) {
            Add-ConfiguredPort $entry.Value.port "Firebase $($entry.Name)"
        }
    } catch { Write-Warning "Could not parse $firebasePath : $($_.Exception.Message)" }
}
function Get-MSUOListeners {
    # netstat works without the NetTCPIP CIM provider and shows IPv4 and IPv6.
    # -p tcp may exclude TCPv6 on some Windows versions; enumerate all protocols.
    $lines = @(& "$env:SystemRoot\System32\netstat.exe" -ano 2>&1)
    if ($LASTEXITCODE -ne 0) { throw "netstat listener scan failed (exit $LASTEXITCODE)." }
    foreach ($line in $lines) {
        if ([string]$line -match '^\s*TCP\s+(\S+):(\d+)\s+(0\.0\.0\.0:0|\[::\]:0)\s+\S+\s+(\d+)\s*$') {
            $address=$Matches[1]; $port=[int]$Matches[2]; $ownerId=[int]$Matches[4]
            if ($ports.ContainsKey($port)) {
                [pscustomobject]@{ LocalAddress=$address; LocalPort=$port; OwningProcess=$ownerId }
            }
        }
    }
}
function Test-MSUORuntimeProcess {
    param($Process,$Snapshot)
    $identity=([string]$Process.CommandLine + ' ' + [string]$Process.ExecutablePath).Replace('/','\')
    if ($Process.Name -match $excluded -or $Process.Name -match $shellNames -or $Snapshot.Protected -contains [int]$Process.ProcessId) { return $false }
    if ($Process.Name -match '^(MSUO-Kernel|MSUOFirebaseDBSync|MSUOStandalone)(\.exe)?$' -and $identity -match $projectPattern) { return $true }
    if ($Process.Name -match $runtimeNames -and $identity -match $runtimePattern) { return $true }
    if ($Process.Name -match $runtimeNames -and $identity -match $projectPattern -and $identity -match '(?i)MSUO-Kernel|MSUOFirebaseDBSync|firebase-data|firestore|cloudflared|MSUOStandalone') { return $true }
    return $false
}
function Get-CleanupTargets {
    param($Snapshot,[int[]]$LockOwners=@(),[hashtable]$Tracked=@{})
    $selected=@{}
    foreach ($p in $Snapshot.Items) {
        $id=[int]$p.ProcessId
        if ($Snapshot.Protected -contains $id -or $p.Name -match $excluded) { continue }
        if ($Tracked.ContainsKey($id) -and $p.CreationDate -and $Tracked[$id] -eq $p.CreationDate) { $selected[$id]=0; continue }
        if (Test-MSUORuntimeProcess $p $Snapshot) { $selected[$id]=0; continue }
        if ($LockOwners -contains $id -and $Snapshot.Protected -notcontains $id -and $p.Name -notmatch $excluded) {
            $identity=[string]$p.CommandLine+' '+[string]$p.ExecutablePath
            # A confirmed project handle alone is not permission to kill an arbitrary process.
            if ($p.Name -match '^(MSUO-Kernel|MSUOFirebaseDBSync|MSUOStandalone)(\.exe)?$' -or ($p.Name -match $runtimeNames -and $identity -match '(?i)MSUO-Kernel|MSUOFirebaseDBSync|MSUOStandalone|cloud-firestore-emulator|firebase-tools|firebase.*emulator|firestore.*\.jar')) { $selected[$id]=0 }
            elseif ($Mode -eq 'Reset' -and $p.Name -match '^(vsdbg|MSBuild|VBCSCompiler|dotnet)(\.exe)?$' -and $identity.Replace('/','\') -match $projectPattern) { $selected[$id]=0 }
            else { Write-Warning "Not stopping unverified lock owner $($p.Name) (PID $id); close it manually if the rename fails." }
        }
    }
    # Follow only descendants of verified runtime roots, with creation-time checks.
    do {
        $added=$false
        foreach ($p in $Snapshot.Items) {
            $id=[int]$p.ProcessId; $parentId=[int]$p.ParentProcessId
            if ($selected.ContainsKey($id) -or !$selected.ContainsKey($parentId) -or $Snapshot.Protected -contains $id -or $p.Name -match $excluded) { continue }
            $parentProc=$Snapshot.Index[$parentId]
            if ($parentProc -and $p.CreationDate -and $parentProc.CreationDate -and $p.CreationDate -ge $parentProc.CreationDate) { $selected[$id]=1+$selected[$parentId]; $added=$true }
        }
    } while ($added)
    return $selected
}
function Stop-CleanupTargets {
    param($Snapshot,$Selected)
    $opened=New-Object 'System.Collections.Generic.List[System.Diagnostics.Process]'
    try {
        foreach ($id in @($Selected.Keys | Sort-Object { $Selected[$_] } -Descending)) {
            $original=$Snapshot.Index[$id]
            $proc=Get-Process -Id $id -ErrorAction SilentlyContinue
            if (!$proc) { continue }
            try {
                $null=$proc.Handle
                # Validate creation time against the snapshot using the opened process handle.
                if (!$original.CreationDate -or [Math]::Abs(($proc.StartTime.ToUniversalTime() - ([datetime]$original.CreationDate).ToUniversalTime()).TotalMilliseconds) -gt 10 -or $proc.HasExited) { $proc.Dispose(); continue }
                $opened.Add($proc)
                Write-Host "MSUO cleanup: stopping $($original.Name) (PID $id)"
                $proc.Kill()
            } catch { Write-Warning "Could not stop PID ${id}: $($_.Exception.Message)"; if (!$opened.Contains($proc)) { $proc.Dispose() } }
        }
        # One shared wait budget for the entire batch, not one timeout per process.
        $timer=[Diagnostics.Stopwatch]::StartNew()
        foreach ($proc in $opened) {
            $left=[Math]::Max(0,1200-[int]$timer.ElapsedMilliseconds)
            if (!$proc.HasExited -and $left -gt 0) { [void]$proc.WaitForExit($left) }
        }
    } finally { foreach ($proc in $opened) { $proc.Dispose() } }
}
if ($ForceConfiguredPorts) { Write-Warning 'ForceConfiguredPorts is retained for compatibility; unverified port owners are no longer terminated.' }
if (!$ports.Count -and $Mode -eq 'Debug') { Write-Warning 'No valid local runtime ports found; checking project-scoped processes only.' }
$tracked=@{}
$lockOwners=@()
$snapshot=Get-ProcessSnapshot
if ($Mode -eq 'Reset' -and !$SkipHandleScan) { $lockOwners=@(Get-LockOwners) }
# Normal shutdown: no handle scan and no fixed wait when there is nothing to stop.
# Retain identities of verified descendants across passes even if their parent exits.
for ($pass=1; $pass -le 3; $pass++) {
    $selected=Get-CleanupTargets $snapshot $lockOwners $tracked
    if (!$selected.Count) { break }
    foreach ($id in $selected.Keys) { $tracked[$id]=$snapshot.Index[$id].CreationDate }
    Stop-CleanupTargets $snapshot $selected
    Start-Sleep -Milliseconds 100
    $snapshot=Get-ProcessSnapshot
    $lockOwners=@()
}
$remaining=Get-CleanupTargets $snapshot @() $tracked
$listeners=@()
if ($ports.Count -and $Mode -eq 'Debug') { $listeners=@(Get-MSUOListeners) }
# Rare fallback: a detached emulator may use a global executable and relative arguments.
# If it still owns a configured port, attempt one bounded, optional handle scan; stop it
# only when the scan proves project ownership. Never use a port alone as authority.
if ($Mode -eq 'Debug' -and $listeners.Count) {
    $orphanCandidates=@($listeners | Where-Object {
        $owner=$snapshot.Index[[int]$_.OwningProcess]
        if ($owner) {
            $identity=[string]$owner.CommandLine+' '+[string]$owner.ExecutablePath
            ($owner.Name -match '^(MSUO-Kernel|MSUOFirebaseDBSync|MSUOStandalone)(\.exe)?$') -or ($owner.Name -match $runtimeNames -and $identity -match '(?i)MSUO-Kernel|MSUOFirebaseDBSync|MSUOStandalone|cloud-firestore-emulator|firebase-tools|firebase.*emulator|firestore.*\.jar')
        } else { $false }
    })
    if ($orphanCandidates.Count) {
        $candidateIds=@($orphanCandidates | ForEach-Object { [int]$_.OwningProcess })
        $lockOwners=@(Get-LockOwners | Where-Object { $candidateIds -contains $_ })
        if ($lockOwners.Count) {
            $selected=Get-CleanupTargets $snapshot $lockOwners $tracked
            if ($selected.Count) {
                foreach ($id in $selected.Keys) { $tracked[$id]=$snapshot.Index[$id].CreationDate }
                Stop-CleanupTargets $snapshot $selected
                $snapshot=Get-ProcessSnapshot
                $remaining=Get-CleanupTargets $snapshot @() $tracked
                $listeners=@(Get-MSUOListeners)
            }
        }
    }
}
if ($remaining.Count) {
    foreach ($id in $remaining.Keys) { Write-Warning "Runtime process still running: $($snapshot.Index[$id].Name) (PID $id)" }
}
foreach ($listener in $listeners) {
    $owner=$snapshot.Index[[int]$listener.OwningProcess]
    $name=if ($owner) { $owner.Name } else { 'unknown' }
    Write-Warning "Configured port $($listener.LocalPort) still listening: $name (PID $($listener.OwningProcess)); unverified owners are not terminated."
}
if ($remaining.Count -or ($Mode -eq 'Debug' -and $listeners.Count)) { throw 'MSUO cleanup incomplete: see remaining runtime processes or port owners above.' }
if ($Mode -eq 'Reset') { Write-Host 'Targeted reset cleanup finished; directory rename will verify filesystem access.' }
else { Write-Host 'MSUO cleanup: no matching runtime processes or configured local listeners remain.' -ForegroundColor Green }
