# Resolve shared kernel dependencies by actual packaged bytes, including .NET RID assets.
# This is intentionally not an assembly-version-only comparison.
function Get-MSUOWindowsRuntimeAssets([string]$RuntimeDirectory) {
  $manifest = Join-Path $RuntimeDirectory 'MSUO-Kernel.deps.json'
  if (!(Test-Path -LiteralPath $manifest -PathType Leaf)) { throw "Kernel dependency manifest missing: $manifest" }
  $deps = Get-Content -LiteralPath $manifest -Raw | ConvertFrom-Json
  $target = $deps.targets.PSObject.Properties[[string]$deps.runtimeTarget.name]
  if (!$target) { throw 'Kernel dependency manifest has no active runtime target.' }
  $index = @{}
  foreach ($library in $target.Value.PSObject.Properties) {
    if (!$library.Value.runtimeTargets) { continue }
    foreach ($asset in $library.Value.runtimeTargets.PSObject.Properties) {
      $rid = [string]$asset.Value.rid
      if ($rid -notin @('win-x64','win') -or $asset.Value.assetType -notin @('runtime','native')) { continue }
      $relative = $asset.Name.Replace([char]'/', [IO.Path]::DirectorySeparatorChar)
      if ([IO.Path]::IsPathRooted($relative) -or $relative -match '(^|[/\\])\.\.([/\\]|$)') { throw 'Unsafe kernel runtime asset path.' }
      $path = Join-Path $RuntimeDirectory $relative
      if (!(Test-Path -LiteralPath $path -PathType Leaf)) { continue }
      $name = [IO.Path]::GetFileName($relative)
      if (!$index.ContainsKey($name)) { $index[$name] = @() }
      $index[$name] += [pscustomobject]@{ Rid=$rid; Path=$path; Library=$library.Name }
    }
  }
  return ,$index
}

# True means the app binary is already supplied by the kernel. False means app-only.
# A differing shared binary still fails; no blanket ignore or overwrite.
function Test-MSUOSharedDependency([string]$AppFile, [string]$RelativePath, [string]$RuntimeDirectory, [hashtable]$WindowsAssets) {
  $shared = Join-Path $RuntimeDirectory $RelativePath
  $exact = Test-Path -LiteralPath $shared -PathType Leaf
  $name = [IO.Path]::GetFileName($RelativePath)
  $ridAssets = @()
  # A RID-specific app build flattens runtime assets into the output root.
  if ($RelativePath -ieq $name -and $WindowsAssets.ContainsKey($name)) {
    $ridAssets = @($WindowsAssets[$name] | Where-Object { $_.Rid -eq 'win-x64' })
    if ($ridAssets.Count -eq 0) { $ridAssets = @($WindowsAssets[$name] | Where-Object { $_.Rid -eq 'win' }) }
  }
  if (!$exact -and $ridAssets.Count -eq 0) { return $false }
  $hash = (Get-FileHash -LiteralPath $AppFile -Algorithm SHA256).Hash
  if ($ridAssets.Count -gt 0) {
    $hashes = @($ridAssets | ForEach-Object { (Get-FileHash -LiteralPath $_.Path -Algorithm SHA256).Hash } | Select-Object -Unique)
    if ($hashes.Count -ne 1) { throw "Ambiguous kernel Windows runtime assets: $RelativePath" }
    if ($hash -eq $hashes[0]) { return $true }
    # The host for win-x64 uses the RID asset, not the generic fallback.
    if ([IO.Path]::GetExtension($RelativePath) -in @('.dll','.exe')) {
      throw "App/kernel dependency conflict: $RelativePath (win-x64 asset differs; app SHA256 $hash; kernel SHA256 $($hashes[0]); package $($ridAssets[0].Library)). Align NuGet dependency versions."
    }
  }
  if ($exact) {
    $kernelHash = (Get-FileHash -LiteralPath $shared -Algorithm SHA256).Hash
    if ($hash -eq $kernelHash) { return $true }
    if ([IO.Path]::GetExtension($RelativePath) -in @('.dll','.exe')) {
      throw "App/kernel dependency conflict: $RelativePath (app SHA256 $hash; kernel SHA256 $kernelHash). Align NuGet dependency versions."
    }
  }
  return $false
}
