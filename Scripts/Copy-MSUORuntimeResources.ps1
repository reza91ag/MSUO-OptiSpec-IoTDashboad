# Windows cloud placeholders are reparse points, but do not redirect paths.
# Reject actual links and unknown reparse tags rather than rejecting OneDrive.
function Test-MSUOUnsafeReparsePoint($item) {
  if (-not ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return $false }
  if ($item.LinkType -in @('SymbolicLink','Junction')) { return $true }
  if (-not ('MSUO.Publish.ReparseTag' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
namespace MSUO.Publish {
  public static class ReparseTag {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct FindData {
      public uint Attributes;
      public System.Runtime.InteropServices.ComTypes.FILETIME Creation, Access, Write;
      public uint SizeHigh, SizeLow, Reserved0, Reserved1;
      [MarshalAs(UnmanagedType.ByValTStr, SizeConst=260)] public string Name;
      [MarshalAs(UnmanagedType.ByValTStr, SizeConst=14)] public string AlternateName;
    }
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true, ExactSpelling=true)]
    private static extern IntPtr FindFirstFileW(string path, out FindData data);
    [DllImport("kernel32.dll", SetLastError=true)]
    private static extern bool FindClose(IntPtr handle);
    public static bool IsUnsafe(string path) {
      if (!path.StartsWith(@"\\?\", StringComparison.Ordinal)) {
        path = path.StartsWith(@"\\", StringComparison.Ordinal) ? @"\\?\UNC\" + path.Substring(2) : @"\\?\" + path;
      }
      FindData data;
      IntPtr h = FindFirstFileW(path, out data);
      if (h == new IntPtr(-1)) throw new Win32Exception(Marshal.GetLastWin32Error());
      try {
        if ((data.Attributes & 0x400u) == 0) return false;
        uint tag = data.Reserved0;
        // CLOUD and CLOUD_1 through CLOUD_F; legacy placeholders and OneDrive.
        return !((tag & 0xFFFF0FFFu) == 0x9000001Au || tag == 0x80000015u || tag == 0x80000021u);
      } finally { FindClose(h); }
    }
  }
}
'@
  }
  return [MSUO.Publish.ReparseTag]::IsUnsafe($item.FullName)
}

# Local developer runtime and application publishing only. Never invoke during public NuGet packing.
function Copy-MSUORuntimeResources {
  param([string]$ConfigPath,[string]$OutputDirectory,[string[]]$ResourceRoots,[string]$ExistingResourceDirectory,[switch]$DevelopmentRuntime)
  $ErrorActionPreference = 'Stop'
  $project = Split-Path -Parent (Resolve-Path -LiteralPath $ConfigPath).Path
  $out = [IO.Path]::GetFullPath($OutputDirectory).TrimEnd('\','/')
  $prefix = $out + [IO.Path]::DirectorySeparatorChar
  $config = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json
  $roots = @(@($project,(Join-Path $project '.msuo\runtime')) + @($ResourceRoots) | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Container) } | ForEach-Object { (Resolve-Path -LiteralPath $_).Path.TrimEnd('\','/') } | Select-Object -Unique)
  function Resolve-RelativeResource([string]$path) {
    if ([IO.Path]::IsPathRooted($path) -or $path -match '(^|[/\\])\.\.([/\\]|$)|:|[*?]' -or $path -match '^\s*$') { throw "Resource must be a portable project-relative path: $path" }
    $target = [IO.Path]::GetFullPath((Join-Path $out $path))
    if (!$target.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase)) { throw "Resource escapes publish directory: $path" }
    if ($path -match '^(bin|obj|\.msuo|\.git)([/\\]|$)' -or $path -match '^(config\.json|MSUO-Kernel\.(exe|dll))$') { throw "Invalid runtime resource: $path" }
    return $target
  }
  function Copy-ResourceItem($item,[string]$target) {
    if ((Test-MSUOUnsafeReparsePoint $item)) { throw "Resource contains a symbolic link or junction: $($item.FullName)" }
    if ($item.FullName.TrimEnd('\','/') -ieq $target.TrimEnd('\','/')) { return }
    if ($DevelopmentRuntime) {
      $emulatorPath = [string]$config.Kernel.Database.Vendor.Firestore.EmulatorPath
      if ($emulatorPath -and $target -ieq (Resolve-RelativeResource $emulatorPath) -and (Test-Path -LiteralPath $target -PathType Container)) { return }
    }
    if ($item.PSIsContainer) {
      $sourcePrefix = $item.FullName.TrimEnd('\','/') + [IO.Path]::DirectorySeparatorChar
      if ($target.StartsWith($sourcePrefix,[StringComparison]::OrdinalIgnoreCase)) { throw 'Cannot publish a resource into itself.' }
      New-Item -ItemType Directory -Force -Path $target | Out-Null
      foreach ($child in Get-ChildItem -LiteralPath $item.FullName -Force) { Copy-ResourceItem $child (Join-Path $target $child.Name) }
      return
    }
    # Firebase service credentials are allowed in local deployment. Signing authority is not.
    if ($item.Extension -in @('.pem','.key','.pfx','.p12') -and ($item.Extension -in @('.pfx','.p12') -or $item.Name -match '(?i)private|signing' -and $item.Name -notmatch '(?i)public' -or (Get-Content -LiteralPath $item.FullName -Raw) -match '-----BEGIN .*PRIVATE KEY-----')) {
      Write-Warning "Excluded private key material: $($item.Name)"; return
    }
    if ($item.Name -match '(?i)signing.*private|private.*signing') { Write-Warning "Excluded signing key: $($item.Name)"; return }
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $target) | Out-Null
    if ($item.FullName -ine $target) { Copy-Item -LiteralPath $item.FullName -Destination $target -Force }
  }
  function Include-Resource([string]$path,[bool]$required=$true) {
    $target = Resolve-RelativeResource $path
    # Emulator data is mutable. Seed a missing directory, but never replace it on build.
    if ($DevelopmentRuntime) {
      $emulatorPath = [string]$config.Kernel.Database.Vendor.Firestore.EmulatorPath
      if ($emulatorPath -and $target -ieq (Resolve-RelativeResource $emulatorPath) -and (Test-Path -LiteralPath $target -PathType Container)) {
        Write-Host "MSUO resource: preserving existing emulator data: $path"
        return
      }
    }
    foreach ($root in $roots) {
      $candidate = Join-Path $root $path
      if (Test-Path -LiteralPath $candidate) {
        $item = Get-Item -LiteralPath $candidate -Force
        # Reject redirecting or unknown reparse points; allow cloud placeholders.
        $ancestor = $item
        while ($ancestor -and $ancestor.FullName -ine $root) {
          if ((Test-MSUOUnsafeReparsePoint $ancestor)) { throw "Resource crosses a symbolic link or junction: $path" }
          $ancestor = Get-Item -LiteralPath (Split-Path -Parent $ancestor.FullName) -Force
        }
        Copy-ResourceItem $item $target
        if ($required -and -not (Test-Path -LiteralPath $target)) { throw "Configured resource was not deployed: $path" }
        Write-Host "MSUO resource: $path (from $root)"
        return
      }
    }
    if (Test-Path -LiteralPath $target) { return }
    if ($ExistingResourceDirectory -and (Test-Path -LiteralPath (Join-Path $ExistingResourceDirectory $path))) { return }
    if ($required) { throw "Configured resource not found: $path. Searched: $($roots -join '; ')" }
  }
  function Visit-Config($node,[string]$scope) {
    if ($null -eq $node) { return }
    $enabled = $node.PSObject.Properties['Enabled']
    if ($enabled -and $enabled.Value -is [bool] -and -not $enabled.Value) { return }
    foreach ($property in $node.PSObject.Properties) {
      $name = $property.Name; $value = $property.Value
      $key = if ($scope) { "$scope.$name" } else { $name }
      if ($key -eq 'App' -or $key -like 'App.*' -or $key -like 'Kernel.Repository.*' -or $key -eq 'Publish' -or $key -eq 'Kernel.Publish') { continue }
      if ($value -is [string] -and $value.Trim() -and $name -match '(?i)Path$') {
        if ($key -eq 'Kernel.LogPath' -and $config.Kernel.Diagnostics.Enabled -is [bool] -and -not $config.Kernel.Diagnostics.Enabled) { continue }
        if ($key -in @('Kernel.LogPath','Kernel.Diagnostics.Path')) { New-Item -ItemType Directory -Force -Path (Resolve-RelativeResource $value) | Out-Null; continue }
        if ($value -match '^https?://') { continue }
        if ($name -eq 'DBSyncExePath') {
          $parent = Split-Path -Parent $value
          if ($parent) { Include-Resource $parent }
        }
        Include-Resource $value
      } elseif ($value -is [pscustomobject]) { Visit-Config $value $key }
    }
  }
  Visit-Config $config ''
  foreach ($path in @($config.Publish.Resources)) { if ($path) { Include-Resource ([string]$path) } }
}
