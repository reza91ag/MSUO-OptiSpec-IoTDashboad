# MSUO Windows template prerequisites. Run explicitly using the VS Code setup task or the script directly.
# User-scoped: does not modify machine PATH or require elevation.
[CmdletBinding()]
param([switch]$Force)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$root = Join-Path $env:LOCALAPPDATA 'MSUO\bootstrap'
$installRoot = Join-Path $root 'tools'
$downloadRoot = Join-Path $root 'downloads'
$manifest = Join-Path $root 'environment.json'
$logFile = Join-Path $root 'bootstrap.log'
New-Item -ItemType Directory -Force -Path $installRoot,$downloadRoot | Out-Null

function Log([string]$message) {
    $entry = "[$(Get-Date -Format o)] $message"
    Add-Content -LiteralPath $logFile -Value $entry -Encoding UTF8
    Write-Host "[MSUO Setup] $message"
}
function Command-Path([string]$name) {
    $cmd = Get-Command $name -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd) { return $cmd.Source }
    return $null
}
function Get-NativeVersion([string]$path, [string]$argument) {
    # Windows PowerShell 5.1 can treat stderr as a terminating error under Stop.
    # java -version normally writes to stderr; check the actual exit code instead.
    $ErrorActionPreference = 'Continue'
    $output = (& $path $argument 2>&1 | Out-String).Trim()
    if ($LASTEXITCODE -ne 0) { throw "Version check failed for $path (exit $LASTEXITCODE): $output" }
    return $output
}
function Get-MajorVersion([string]$text) {
    if ($text -match '(?:^|[^0-9])(?:v|version\s+\"?)(\d+)') { return [int]$matches[1] }
    if ($text -match '^(\d+)') { return [int]$matches[1] }
    return -1
}
function Download-File([string]$uri,[string]$destination) {
    Log "Downloading $uri"
    Invoke-WebRequest -Uri $uri -OutFile $destination -UseBasicParsing
}
function Get-EmulatorDirectory {
    if ($env:FIREBASE_EMULATORS_PATH) { return $env:FIREBASE_EMULATORS_PATH }
    return (Join-Path $env:USERPROFILE '.cache\firebase\emulators')
}
function Test-CachedEnvironment {
    if ($Force -or -not (Test-Path -LiteralPath $manifest -PathType Leaf)) { return $false }
    try {
        $cached = Get-Content -LiteralPath $manifest -Raw | ConvertFrom-Json
        if ($cached.bootstrapSchema -ne 2) { return $false }
        $javaExe = Join-Path $cached.javaHome 'bin\java.exe'
        $npmExe = Join-Path (Split-Path -Parent $cached.nodePath) 'npm.cmd'
        foreach ($file in @($cached.nodePath, $npmExe, $javaExe, $cached.firebasePath)) {
            if ([string]::IsNullOrWhiteSpace($file) -or -not (Test-Path -LiteralPath $file -PathType Leaf)) { return $false }
        }
        if (-not (Test-Path -LiteralPath $cached.firebaseDirectory -PathType Container)) { return $false }
        if ($cached.emulatorDirectory -ne (Get-EmulatorDirectory)) { return $false }
        if (-not $cached.emulatorFiles) { return $false }
        foreach ($jar in $cached.emulatorFiles) {
            if (-not (Test-Path -LiteralPath $jar.path -PathType Leaf)) { return $false }
            if ((Get-Item -LiteralPath $jar.path).Length -ne $jar.length) { return $false }
        }
        if ((Get-MajorVersion (Get-NativeVersion $cached.nodePath '--version')) -lt 22) { return $false }
        if ((Get-MajorVersion (Get-NativeVersion $javaExe '-version')) -lt 21) { return $false }
        # Check the selected CLI in its own tool environment, not the parent shell PATH.
        $savedPath = $env:PATH
        $savedJava = $env:JAVA_HOME
        try {
            $env:PATH = "$(Split-Path -Parent $cached.nodePath);$(Split-Path -Parent $javaExe);$($cached.firebaseDirectory);$savedPath"
            $env:JAVA_HOME = $cached.javaHome
            $version = Get-NativeVersion $cached.firebasePath '--version'
            if ($version -ne $cached.firebaseVersion) { return $false }
        } finally { $env:PATH = $savedPath; $env:JAVA_HOME = $savedJava }
        return $true
    } catch { return $false }
}
# Serialize provisioning across builds in the same Windows session.
$mutex = New-Object System.Threading.Mutex($false, 'Local\MSUO-PrerequisiteBootstrap-v2')
$locked = $false
try {
    try { $locked = $mutex.WaitOne([TimeSpan]::FromMinutes(15)) }
    catch [System.Threading.AbandonedMutexException] { $locked = $true }
    if (-not $locked) { throw 'Timed out waiting for another MSUO prerequisite installation.' }
    if (Test-CachedEnvironment) {
        Write-Host '[MSUO Setup] Existing prerequisites validated; no downloads or installation required.'
        exit 0
    }
    Log 'Checking Windows prerequisites' 
    # NODE.JS: prefer a compatible installed copy; otherwise use a pinned portable ZIP.
    $node = Command-Path 'node.exe'
    $nodeMajor = -1
    if ($node) {
        $nodeMajor = Get-MajorVersion (Get-NativeVersion $node '--version')
    }
    if ($nodeMajor -lt 22) {
        $nodeVersion = '22.23.2'
        $nodeDir = Join-Path $installRoot "node-v$nodeVersion-win-x64"
        $node = Join-Path $nodeDir 'node.exe'
        if (-not (Test-Path -LiteralPath $node)) {
            $archive = Join-Path $downloadRoot 'node.zip'
            Download-File "https://nodejs.org/dist/v$nodeVersion/node-v$nodeVersion-win-x64.zip" $archive
            Expand-Archive -LiteralPath $archive -DestinationPath $installRoot -Force
            Remove-Item -LiteralPath $archive -Force
        }
        if (-not (Test-Path -LiteralPath $node)) { throw "Node executable not found: $node" }
        Log "Using MSUO portable Node.js $nodeVersion"
    } else { Log "Using system Node.js: $node" }
    $nodeDir = Split-Path -Parent $node
    $env:PATH = "$nodeDir;$env:PATH"
    $npm = Join-Path $nodeDir 'npm.cmd'
    if (-not (Test-Path -LiteralPath $npm)) { $npm = Command-Path 'npm.cmd' }
    if (-not $npm) { throw 'npm.cmd is missing from the selected Node.js installation.' }
    & $node --version | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'Node.js version check failed.' }
    & $npm --version | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'npm version check failed.' }

    # JAVA: Firestore Emulator requires Java 21+; use user-scoped Microsoft OpenJDK 21 when missing.
    $java = Command-Path 'java.exe'
    # Prefer the last MSUO-managed portable JDK when the current shell has an old PATH.
    $cachedJava = Get-ChildItem -LiteralPath (Join-Path $installRoot 'java21') -Filter 'java.exe' -Recurse -File -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cachedJava -and -not $java) { $java = $cachedJava.FullName }
    $javaMajor = -1
    if ($java) {
        $javaOutput = (Get-NativeVersion $java '-version')
        $javaMajor = Get-MajorVersion $javaOutput
    }
    if ($javaMajor -lt 21) {
        $javaRoot = Join-Path $installRoot 'java21'
        $existing = Get-ChildItem -LiteralPath $javaRoot -Filter 'java.exe' -Recurse -File -ErrorAction SilentlyContinue | Select-Object -First 1
        if (-not $existing) {
            New-Item -ItemType Directory -Force -Path $javaRoot | Out-Null
            $archive = Join-Path $downloadRoot 'microsoft-jdk21.zip'
            Download-File 'https://aka.ms/download-jdk/microsoft-jdk-21-windows-x64.zip' $archive
            Expand-Archive -LiteralPath $archive -DestinationPath $javaRoot -Force
            Remove-Item -LiteralPath $archive -Force
            $existing = Get-ChildItem -LiteralPath $javaRoot -Filter 'java.exe' -Recurse -File | Select-Object -First 1
        }
        if (-not $existing) { throw 'Java 21 executable missing after JDK extraction.' }
        $java = $existing.FullName
        Log "Using MSUO portable Java 21: $java"
    } else { Log "Using system Java: $java" }
    $javaBin = Split-Path -Parent $java
    $javaHome = Split-Path -Parent $javaBin
    $env:JAVA_HOME = $javaHome
    $env:PATH = "$javaBin;$env:PATH"
    $javaMajor = Get-MajorVersion ((Get-NativeVersion $java '-version'))
    if ($javaMajor -lt 21) { throw "Java 21+ required, detected major version $javaMajor" }

    # FIREBASE CLI: reuse a working CLI; otherwise install locally (not global npm).
    $firebase = Command-Path 'firebase.cmd'
    if (-not $firebase) { $firebase = Command-Path 'firebase.exe' }
    $firebaseRoot = Join-Path $installRoot 'firebase-cli'
    $localFirebase = Join-Path $firebaseRoot 'node_modules\.bin\firebase.cmd'
    if (-not $firebase -and (Test-Path -LiteralPath $localFirebase)) { $firebase = $localFirebase }
    if ($firebase) {
        try { $null = Get-NativeVersion $firebase '--version' }
        catch { Log "Existing Firebase CLI failed validation: $($_.Exception.Message)"; $firebase = $null }
    }
    if (-not $firebase) {
        # Reinstall a missing or invalid local CLI instead of trusting an existing shim.
            New-Item -ItemType Directory -Force -Path $firebaseRoot | Out-Null
            Log 'Installing Firebase CLI into MSUO user directory'
            & $npm install --prefix $firebaseRoot --no-audit --no-fund firebase-tools
            if ($LASTEXITCODE -ne 0) { throw "npm firebase-tools install failed with exit code $LASTEXITCODE" }
        $firebase = $localFirebase
    }
    if (-not (Test-Path -LiteralPath $firebase)) { throw "Firebase CLI is missing: $firebase" }
    $firebaseVersion = Get-NativeVersion $firebase '--version'
    Log "Using Firebase CLI: $firebase"

    # Firebase downloads/caches the Firestore emulator JAR; no Google sign-in required.
    Log 'Preparing Firestore Emulator (cached download if already present)'
    & $firebase setup:emulators:firestore
    if ($LASTEXITCODE -ne 0) { throw "Firestore Emulator preparation failed with exit code $LASTEXITCODE" }

    $emulatorDirectory = Get-EmulatorDirectory
    $emulatorFiles = @(Get-ChildItem -LiteralPath $emulatorDirectory -Filter 'cloud-firestore-emulator-*.jar' -File -ErrorAction SilentlyContinue | Where-Object { $_.Length -gt 0 } | ForEach-Object { @{ path = $_.FullName; length = $_.Length } })
    if ($emulatorFiles.Count -eq 0) { throw "Firestore emulator JAR not found in $emulatorDirectory after setup." }

    # Persist only non-secret paths. The parent .NET process reads this manifest
    # and prepends the directories to its own PATH for the existing launcher.
    $info = [ordered]@{
        bootstrapSchema = 2
        firebaseVersion = $firebaseVersion
        emulatorDirectory = $emulatorDirectory
        emulatorFiles = $emulatorFiles
        nodePath = $node
        javaHome = $javaHome
        firebasePath = $firebase
        firebaseDirectory = Split-Path -Parent $firebase
    }
    # Make tools available in future terminal sessions without requiring elevation.
    # Windows does not update the environment of an already-running parent shell.
    $requiredUserPaths = @($nodeDir, $javaBin, (Split-Path -Parent $firebase))
    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    $userSegments = @($userPath -split ';' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    foreach ($path in $requiredUserPaths) {
        if (-not ($userSegments | Where-Object { $_.TrimEnd('\') -ieq $path.TrimEnd('\') })) {
            $userSegments += $path
        }
    }
    [Environment]::SetEnvironmentVariable('Path', ($userSegments -join ';'), 'User')
    [Environment]::SetEnvironmentVariable('JAVA_HOME', $javaHome, 'User')
    # Write the success manifest only after every provisioning step succeeds.
    $tempManifest = $manifest + '.tmp'
    $info | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $tempManifest -Encoding UTF8
    Move-Item -LiteralPath $tempManifest -Destination $manifest -Force
    Log 'Prerequisites prepared; restart VS Code before first F5 if tools were newly installed'
    exit 0
} catch {
    Log "FAILED: $($_.Exception.ToString())"
    Write-Host "MSUO prerequisite setup failed: $($_.Exception.Message)"
    Write-Host "See $logFile for details."
    exit 1
} finally {
    if ($locked) { $mutex.ReleaseMutex() }
    $mutex.Dispose()
}
