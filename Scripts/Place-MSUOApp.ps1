
param(
    [Parameter(Mandatory = $true)]
    [string]$ConfigPath,

    [Parameter(Mandatory = $true)]
    [string]$ProjectDirectory,

    [Parameter(Mandatory = $true)]
    [string]$SourceDll
)

$ErrorActionPreference = "Stop"

# 1. The developer's project-root config.json is authoritative.
$rootConfig = Join-Path $ProjectDirectory "config.json"
if (-not (Test-Path -LiteralPath $rootConfig -PathType Leaf)) {
    throw "MSUO project configuration not found: $rootConfig"
}
$rootConfig = (Resolve-Path -LiteralPath $rootConfig).Path
$config = Get-Content -LiteralPath $rootConfig -Raw | ConvertFrom-Json

# ConfigPath is the runtime destination passed by the existing build target.
$configFile = [System.IO.Path]::GetFullPath($ConfigPath)
$configDirectory = Split-Path -Parent $configFile

# 2. Read App.Path
$appPath = $config.App.Path

if ([string]::IsNullOrWhiteSpace($appPath)) {
    throw "App.Path is missing from MSUO configuration."
}

# 3. Resolve App.Path relative to config.json
if ([System.IO.Path]::IsPathRooted($appPath)) {
    $destination = [System.IO.Path]::GetFullPath($appPath)
}
else {
    $destination = [System.IO.Path]::GetFullPath(
        [System.IO.Path]::Combine($configDirectory, $appPath)
    )
}

# 4. Create destination directory
$destinationDirectory = [System.IO.Path]::GetDirectoryName(
    $destination
)

New-Item -ItemType Directory -Force `
    -Path $destinationDirectory | Out-Null

# 5. Verify compiled developer DLL
if (-not (Test-Path -LiteralPath $SourceDll)) {
    throw "Developer DLL not found: $SourceDll"
}

$sourceFile = (Resolve-Path -LiteralPath $SourceDll).Path

# Resolve and copy configured resources before deploying the new configuration.
$resourceScript = Join-Path $PSScriptRoot 'Copy-MSUORuntimeResources.ps1'
if (-not (Test-Path -LiteralPath $resourceScript -PathType Leaf)) {
    throw "MSUO resource-copy helper missing: $resourceScript"
}
. $resourceScript
Copy-MSUORuntimeResources -ConfigPath $rootConfig -OutputDirectory $configDirectory -DevelopmentRuntime

# Deploy the root configuration on every successful application build.
New-Item -ItemType Directory -Force -Path $configDirectory | Out-Null
if (-not [string]::Equals($rootConfig, $configFile,
    [System.StringComparison]::OrdinalIgnoreCase)) {
    Copy-Item -LiteralPath $rootConfig -Destination $configFile -Force
}
Write-Host "MSUO configuration placed at: $configFile"

# 6. Copy DLL to configured destination
if (-not [string]::Equals(
    $sourceFile,
    $destination,
    [System.StringComparison]::OrdinalIgnoreCase
)) {
    Copy-Item -LiteralPath $sourceFile `
        -Destination $destination -Force
}

# 7. Copy debugging symbols
$sourcePdb = [System.IO.Path]::ChangeExtension(
    $sourceFile, ".pdb"
)

$destinationPdb = [System.IO.Path]::ChangeExtension(
    $destination, ".pdb"
)

if (Test-Path -LiteralPath $sourcePdb) {
    if (-not [string]::Equals(
        $sourcePdb,
        $destinationPdb,
        [System.StringComparison]::OrdinalIgnoreCase
    )) {
        Copy-Item -LiteralPath $sourcePdb `
            -Destination $destinationPdb -Force
    }
}

# 8. Report successful placement
Write-Host "MSUO developer DLL placed at: $destination"
