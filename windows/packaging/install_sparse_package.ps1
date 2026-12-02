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

$explicitPackagePath = -not [string]::IsNullOrWhiteSpace($IdentityPackagePath)
if (-not $explicitPackagePath) {
  $IdentityPackagePath = Join-Path $ExternalLocation "win11_packaging\VertreeSparse.msix"
}

$manifestPath = Join-Path $PSScriptRoot "sparse\AppxManifest.xml"
$useLooseManifest = -not (Test-Path -LiteralPath $IdentityPackagePath -PathType Leaf)
if ($explicitPackagePath -and $useLooseManifest) {
  throw "VERTREE_SPARSE_PACKAGE_MISSING: Win11 context menu package not found at $IdentityPackagePath."
}

$existing = $registered.Package
if ($currentLocation -eq $ExternalLocation) {
  if ($useLooseManifest -and (-not $Force -or -not $existing.IsDevelopmentMode)) {
    return
  }
  if ($EnsureRegistration -and -not $existing.IsDevelopmentMode) {
    return
  }
}

if ($useLooseManifest) {
  if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
    throw "VERTREE_SPARSE_PACKAGE_MISSING: Win11 context menu package files are missing."
  }
  if ($null -ne $existing -and -not $existing.IsDevelopmentMode) {
    throw "A signed Vertree identity is registered for $currentLocation. Use the signed package to move it."
  }
}

$packagePath = if ($useLooseManifest) { $manifestPath } else { $IdentityPackagePath }
$packagePath = (Resolve-Path -LiteralPath $packagePath).ProviderPath
$deploymentOptions = @{ ForceUpdateFromAnyVersion = $true }
if ($useLooseManifest) {
  $deploymentOptions.Register = $true
}
if ($CloseRunningApps) {
  $deploymentOptions.ForceApplicationShutdown = $true
}

function Test-DesiredBinding($Registration) {
  return $Registration.Location -eq $ExternalLocation -and
    $Registration.Package.IsDevelopmentMode -eq $useLooseManifest
}

$didDeploy = $false
try {
  Add-AppxPackage -Path $packagePath -ExternalLocation $ExternalLocation @deploymentOptions
  $didDeploy = $true
} catch {
  if (-not $currentLocation -or $_.Exception.Message -notmatch '\b0x80073CFB\b') {
    throw
  }
  if ((Test-DesiredBinding $registered) -and -not $Force) {
    return
  }
}

$bindingError = "VERTREE_SPARSE_LOCATION_MISMATCH: Windows did not register the package at $ExternalLocation."
if ($didDeploy) {
  $deployed = Get-RegisteredSparsePackage
  if (Test-DesiredBinding $deployed) {
    return
  }
  if (-not $currentLocation -or $deployed.Package.PackageFullName -ne $existing.PackageFullName) {
    throw $bindingError
  }
}

$previousPackagePath = if ($existing.IsDevelopmentMode) {
  Join-Path $existing.InstallLocation "AppxManifest.xml"
} else {
  Join-Path $currentLocation "win11_packaging\VertreeSparse.msix"
}
Remove-AppxPackage -Package $existing.PackageFullName
try {
  Add-AppxPackage -Path $packagePath -ExternalLocation $ExternalLocation @deploymentOptions
  if (-not (Test-DesiredBinding (Get-RegisteredSparsePackage))) {
    throw $bindingError
  }
} catch {
  if (Test-Path -LiteralPath $previousPackagePath -PathType Leaf) {
    try {
      $deploymentOptions.Remove("Register")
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
