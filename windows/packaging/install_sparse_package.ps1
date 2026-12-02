param(
  [string]$ExternalLocation = "",
  [string]$IdentityPackagePath = "",
  [switch]$AllowUnsigned,
  [switch]$Force,
  [switch]$CheckRegistration,
  [switch]$EnsureRegistration,
  [switch]$CloseRunningApps
)

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)

$windows = Get-ItemProperty -LiteralPath "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion"
if ([int]$windows.CurrentBuildNumber -lt 22000 -or $windows.InstallationType -ne "Client") {
  throw "VERTREE_WIN11_REQUIRED: The modern context menu requires Windows 11."
}

. (Join-Path $PSScriptRoot "sparse_package_registration.ps1")

if ([string]::IsNullOrWhiteSpace($ExternalLocation)) {
  $ExternalLocation = Join-Path $PSScriptRoot "..\..\build\windows\x64\runner\Debug"
}
$ExternalLocation = (Resolve-Path -LiteralPath $ExternalLocation).ProviderPath.TrimEnd('\')

$registered = Get-RegisteredSparsePackage
$currentLocation = $registered.Location

if ($CheckRegistration) {
  if ($currentLocation -eq $ExternalLocation) {
    exit 0
  }
  exit 1
}

if ([string]::IsNullOrWhiteSpace($IdentityPackagePath)) {
  $IdentityPackagePath = Join-Path $ExternalLocation "win11_packaging\VertreeSparse.msix"
}
$hasSignedPackage = Test-Path -LiteralPath $IdentityPackagePath -PathType Leaf
$existing = $registered.Package
if ($EnsureRegistration -and $currentLocation -eq $ExternalLocation -and
    (-not $existing.IsDevelopmentMode -or -not $hasSignedPackage)) {
  return
}

$deploymentOptions = @{ ForceUpdateFromAnyVersion = $true }
if ($CloseRunningApps) {
  $deploymentOptions.ForceApplicationShutdown = $true
}

if ($hasSignedPackage) {
  $packagePath = (Resolve-Path -LiteralPath $IdentityPackagePath).ProviderPath
  $didDeploy = $false
  try {
    Add-AppxPackage -Path $packagePath -ExternalLocation $ExternalLocation @deploymentOptions
    $didDeploy = $true
  } catch {
    if (-not $currentLocation -or $_.Exception.Message -notmatch '\b0x80073CFB\b') {
      throw
    }
    if ($currentLocation -eq $ExternalLocation -and -not $existing.IsDevelopmentMode) {
      return
    }
  }

  if ($didDeploy) {
    $deployed = Get-RegisteredSparsePackage
    if ($deployed.Location -eq $ExternalLocation -and -not $deployed.Package.IsDevelopmentMode) {
      return
    }
    if (-not $currentLocation -or $deployed.Package.PackageFullName -ne $existing.PackageFullName) {
      throw "VERTREE_SPARSE_LOCATION_MISMATCH: Windows did not register the signed package at $ExternalLocation."
    }
  }

  $previousPackagePath = Join-Path $currentLocation "win11_packaging\VertreeSparse.msix"
  if ($existing.IsDevelopmentMode) {
    $previousPackagePath = Join-Path $existing.InstallLocation "AppxManifest.xml"
  }
  Remove-AppxPackage -Package $existing.PackageFullName
  try {
    Add-AppxPackage -Path $packagePath -ExternalLocation $ExternalLocation @deploymentOptions
    $deployed = Get-RegisteredSparsePackage
    if ($deployed.Location -ne $ExternalLocation -or $deployed.Package.IsDevelopmentMode) {
      throw "VERTREE_SPARSE_LOCATION_MISMATCH: Windows did not register the signed package at $ExternalLocation."
    }
  } catch {
    if (Test-Path -LiteralPath $previousPackagePath -PathType Leaf) {
      try {
        if ($existing.IsDevelopmentMode) {
          $deploymentOptions.Register = $true
        }
        Add-AppxPackage -Path $previousPackagePath -ExternalLocation $currentLocation @deploymentOptions
      } catch {
        Write-Warning "Could not restore the previous Vertree package registration: $($_.Exception.Message)"
      }
    }
    throw
  }
  return
}

if (-not $AllowUnsigned) {
  throw "VERTREE_SPARSE_PACKAGE_MISSING: Signed Win11 context menu package not found at $IdentityPackagePath."
}

$manifestPath = Join-Path $PSScriptRoot "sparse\AppxManifest.xml"
if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
  throw "Development manifest not found at $manifestPath."
}
if ($currentLocation -eq $ExternalLocation -and -not $Force) {
  return
}
if ($null -ne $existing -and -not $existing.IsDevelopmentMode) {
  throw "A signed Vertree identity is already registered. Unregister it before switching to loose development registration."
}

Add-AppxPackage -Register -Path $manifestPath -ExternalLocation $ExternalLocation @deploymentOptions
