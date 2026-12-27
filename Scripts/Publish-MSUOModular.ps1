[CmdletBinding()]
param([string]$ProjectDirectory = (Get-Location).Path, [string]$ProjectFile, [string]$StandaloneDirectory)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Copy-MSUORuntimeResources.ps1')
. (Join-Path $PSScriptRoot 'Resolve-MSUOSharedDependencies.ps1')
$project = (Resolve-Path -LiteralPath $ProjectDirectory).Path
if (!$ProjectFile) {
  $projects = @(Get-ChildItem -LiteralPath $project -Filter '*.csproj' -File)
  if ($projects.Count -ne 1) { throw 'Specify -ProjectFile when there is not exactly one csproj.' }
  $ProjectFile = $projects[0].FullName
} else { $ProjectFile = (Resolve-Path -LiteralPath $ProjectFile).Path }
$configFile = Join-Path $project 'config.json'
$config = Get-Content -LiteralPath $configFile -Raw | ConvertFrom-Json
# Legacy explicit argument remains an override; config paths are independent.
if ([string]::IsNullOrWhiteSpace($StandaloneDirectory)) { $StandaloneDirectory = [string]$config.Kernel.Publish.Modular.Path }
if ([string]::IsNullOrWhiteSpace($StandaloneDirectory)) {
  $targetDir = (& dotnet msbuild $ProjectFile -nologo -getProperty:TargetDir -p:Configuration=Release -p:RuntimeIdentifier=win-x64 -p:SelfContained=false | Select-Object -Last 1)
  if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($targetDir)) { throw 'Unable to evaluate application TargetDir.' }
  $StandaloneDirectory = Join-Path $targetDir.Trim() 'publish-standalone'
}
if (![IO.Path]::IsPathRooted($StandaloneDirectory)) { $StandaloneDirectory = Join-Path $project $StandaloneDirectory }
$out = [IO.Path]::GetFullPath($StandaloneDirectory).TrimEnd('\','/')
if ($out -ieq $project) { throw 'Modular destination cannot be the project root.' }
New-Item -ItemType Directory -Force -Path $out | Out-Null
if (Test-MSUOUnsafeReparsePoint (Get-Item -LiteralPath $out -Force)) { throw 'Modular destination cannot be a symbolic link or junction.' }
Write-Host "MSUO: Modular Build destination: $out"
$appPath = [string]$config.App.Path
if (!$appPath -or [IO.Path]::IsPathRooted($appPath) -or [IO.Path]::GetExtension($appPath) -ine '.dll' -or $appPath -match ':|[*?]') { throw 'App.Path must be a portable relative DLL path.' }
$dest = [IO.Path]::GetFullPath((Join-Path $out $appPath))
$prefix = $out + [IO.Path]::DirectorySeparatorChar
if (!$dest.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase) -or $dest -ieq (Join-Path $out 'MSUO-Kernel.dll')) { throw 'Invalid application destination.' }
if ($appPath -match '(^|[/\\])\.\.([/\\]|$)') { throw 'App.Path cannot contain parent traversal.' }
$ancestorPath = $dest
while (!(Test-Path -LiteralPath $ancestorPath)) { $ancestorPath = Split-Path -Parent $ancestorPath }
$ancestor = Get-Item -LiteralPath $ancestorPath -Force
while ($ancestor -and $ancestor.FullName -ine $out) {
  if (Test-MSUOUnsafeReparsePoint $ancestor) { throw 'Application destination crosses a symbolic link or junction.' }
  $ancestor = Get-Item -LiteralPath (Split-Path -Parent $ancestor.FullName) -Force
}
# Build only; do not run the debug placer or provision the local runtime.
$assembly = (& dotnet msbuild $ProjectFile -nologo -getProperty:TargetFileName -p:Configuration=Release -p:RuntimeIdentifier=win-x64 | Select-Object -Last 1)
if ($LASTEXITCODE -ne 0 -or !$assembly -or $assembly.Trim() -notmatch '\.dll$') { throw 'Unable to evaluate TargetFileName.' }
$assembly = $assembly.Trim()
$temp = Join-Path ([IO.Path]::GetTempPath()) ('msuo-modular-' + [guid]::NewGuid().ToString('N'))
try {
  & dotnet build --disable-build-servers $ProjectFile -c Release -r win-x64 --self-contained false -o $temp -p:MSUOSkipPrerequisites=true -p:MSUOSkipAppPlacement=true -p:MSUOSkipRuntimeInstall=true -p:CopyLocalLockFileAssemblies=true
  if ($LASTEXITCODE -ne 0) { throw 'Modular build failed.' }
  $source = Join-Path $temp $assembly
  if (!(Test-Path -LiteralPath $source -PathType Leaf)) { throw "Compiled application missing: $source" }
  # Stage configured resources first; no deployed configuration changes on missing input.
  $resourceStage = Join-Path $temp 'msuo-resources'
  New-Item -ItemType Directory -Force -Path $resourceStage | Out-Null
  $packageRuntime = (& dotnet msbuild $ProjectFile -nologo -getProperty:_MSUORuntimeSource -p:Configuration=Release -p:RuntimeIdentifier=win-x64 | Select-Object -Last 1)
  if ($LASTEXITCODE -ne 0) { throw 'Unable to evaluate packaged runtime location.' }
  $runtime = Join-Path $project '.msuo\runtime'
  if ($packageRuntime -and (Test-Path -LiteralPath $packageRuntime.Trim() -PathType Container)) { $runtime = (Resolve-Path -LiteralPath $packageRuntime.Trim()).Path }
  Copy-MSUORuntimeResources -ConfigPath $configFile -OutputDirectory $resourceStage -ResourceRoots @($runtime,$out) -ExistingResourceDirectory $out
  $windowsAssets = Get-MSUOWindowsRuntimeAssets -RuntimeDirectory $runtime
  $appParent = Split-Path -Parent $dest
  $copies = @{}
  function Add-DeploymentFile([string]$from,[string]$to) {
    $to = [IO.Path]::GetFullPath($to)
    if (!$to.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase) -or $to -ieq (Join-Path $out 'MSUO-Kernel.exe') -or $to -ieq (Join-Path $out 'MSUO-Kernel.dll') -or $to -ieq (Join-Path $out 'config.json')) { throw "Protected or invalid deployment destination: $to" }
    if ($copies.ContainsKey($to)) { throw "Deployment resource collision: $to" }
    $a = $to
    while ($a -ine $out) {
      if (Test-Path -LiteralPath $a) {
        if (Test-MSUOUnsafeReparsePoint (Get-Item -LiteralPath $a -Force)) { throw "Deployment crosses a link: $a" }
      }
      $a = Split-Path -Parent $a
    }
    $copies[$to] = $from
  }
  foreach ($file in Get-ChildItem -LiteralPath $temp -Recurse -File -Force) {
    $rel = $file.FullName.Substring($temp.Length + 1)
    if ($file.FullName -ieq $source -or $rel -ieq 'MSUO-Kernel.dll' -or $file.Extension -in @('.pdb','.log','.pem','.key','.pfx','.p12') -or $file.Name -in @('config.json','credentials.json','.env') -or $rel -match '(^|[/\\])(Secrets|LicenseManager|firebase-data|\.msuo|msuo-resources)([/\\]|$)' -or $rel -match '\.(deps|runtimeconfig)\.json$' -or $rel -match '^(App|MSUOFirebaseDBSync|LatoFont)[/\\]') { continue }
    if ($file.Extension -eq '.json' -and (Get-Content -LiteralPath $file.FullName -Raw) -match '"private_key"\s*:|-----BEGIN .*PRIVATE KEY-----') { throw "Potential credential in app output: $rel" }
    if (Test-MSUOSharedDependency -AppFile $file.FullName -RelativePath $rel -RuntimeDirectory $runtime -WindowsAssets $windowsAssets) { continue }
    Add-DeploymentFile $file.FullName (Join-Path $appParent $rel)
  }
  foreach ($file in Get-ChildItem -LiteralPath $resourceStage -Recurse -File -Force) {
    Add-DeploymentFile $file.FullName (Join-Path $out $file.FullName.Substring($resourceStage.Length + 1))
  }
  Add-DeploymentFile $source $dest
  foreach ($folder in Get-ChildItem -LiteralPath $resourceStage -Recurse -Directory -Force) {
    $target = Join-Path $out $folder.FullName.Substring($resourceStage.Length + 1)
    # Check every existing ancestor before creating empty resource directories.
    $a = $target
    while ($a -ine $out) {
      if ((Test-Path -LiteralPath $a) -and (Test-MSUOUnsafeReparsePoint (Get-Item -LiteralPath $a -Force))) { throw "Deployment crosses a link: $a" }
      $a = Split-Path -Parent $a
    }
    New-Item -ItemType Directory -Force -Path $target | Out-Null
  }
  foreach ($target in $copies.Keys) {
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $target) | Out-Null
    Copy-Item -LiteralPath $copies[$target] -Destination $target -Force
  }
  $configTarget = Join-Path $out 'config.json'
  if ((Test-Path -LiteralPath $configTarget) -and (Test-MSUOUnsafeReparsePoint (Get-Item -LiteralPath $configTarget -Force))) { throw 'Deployed config is a symbolic link.' }
  Copy-Item -LiteralPath (Join-Path $project 'config.json') -Destination $configTarget -Force
  Write-Host "MSUO: Modular Build - updated $dest"
  Write-Host 'Application, config, configured resources and app dependencies deployed; kernel unchanged.' 
} finally { Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue }
