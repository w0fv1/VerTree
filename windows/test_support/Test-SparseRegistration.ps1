$ErrorActionPreference = "Stop"
$state = @{}

$install = Join-Path $PSScriptRoot "..\packaging\install_sparse_package.ps1"
$uninstall = Join-Path $PSScriptRoot "..\packaging\uninstall_sparse_package.ps1"

Add-Type -TypeDefinition @"
namespace Vertree
{
    public static class PackagePath
    {
        public static string Location = "";

        public static string GetExternalLocation(string packageFullName)
        {
            return Location;
        }
    }
}
"@

function Get-ItemProperty {
  param([string]$LiteralPath)
  return @{ CurrentBuildNumber = $state.windowsBuild; InstallationType = "Client" }
}

function Get-AppxPackage {
  param([string]$Name, [string]$Publisher)
  return $state.package
}

function Add-AppxPackage {
  [CmdletBinding(PositionalBinding = $false)]
  param(
    [Parameter(Mandatory = $true)]
    [string]$Path,
    [Parameter(Mandatory = $true)]
    [string]$ExternalLocation,
    [switch]$Register,
    [switch]$ForceUpdateFromAnyVersion,
    [switch]$ForceApplicationShutdown
  )

  $state.actions.Add("Add:${ExternalLocation}:${Register}:${ForceApplicationShutdown}")
  $state.packagePath = $Path
  switch ($state.deploymentSteps.Dequeue()) {
    "NoChange" { return }
    "Policy" { throw "Deployment failed with HRESULT: 0x80073CFF" }
    "AlreadyExists" { throw "Deployment failed with HRESULT: 0x80073CFB" }
    "Success" { Set-Package $ExternalLocation $Register.IsPresent (Split-Path -Parent $Path) }
    default { throw "Unexpected deployment step." }
  }
}

function Remove-AppxPackage {
  param([string]$Package)
  $state.actions.Add("Remove")
  $state.package = $null
  [Vertree.PackagePath]::Location = ""
}

function Set-Package([string]$Location, [bool]$IsDevelopmentMode, [string]$InstallLocation = $state.stagingFolder) {
  [Vertree.PackagePath]::Location = $Location
  $state.package = @{
    PackageFullName = "w0fv1.vertree_4.0.99.0_neutral__qsjpxh7a95vcm"
    InstallLocation = $InstallLocation
    IsDevelopmentMode = $IsDevelopmentMode
  }
}

function Reset-Scenario([string[]]$DeploymentSteps = @()) {
  [Vertree.PackagePath]::Location = ""
  $state.windowsBuild = 22631
  $state.package = $null
  $state.actions = [System.Collections.Generic.List[string]]::new()
  $state.deploymentSteps = [System.Collections.Generic.Queue[string]]::new()
  foreach ($step in $DeploymentSteps) {
    $state.deploymentSteps.Enqueue($step)
  }
}

function Assert-Equal($Actual, $Expected) {
  if ($Actual -ne $Expected) {
    throw "Expected [$Expected], received [$Actual]."
  }
}

function Assert-Fails([scriptblock]$Action, [string]$ExpectedMessage) {
  try {
    & $Action
  } catch {
    if ($_.Exception.Message.Contains($ExpectedMessage)) {
      return
    }
    throw
  }
  throw "Expected failure containing [$ExpectedMessage]."
}

$temp = (Resolve-Path -LiteralPath ([System.IO.Path]::GetTempPath())).ProviderPath
$testRoot = Join-Path $temp ("vertree sparse tests " + [guid]::NewGuid().ToString("N"))
$previousLocalAppData = $env:LOCALAPPDATA
try {
  $oldLocation = Join-Path $testRoot "previous install"
  $targetLocation = Join-Path $testRoot "new install"
  $devLocation = Join-Path $testRoot "developer install"
  $state.stagingFolder = Join-Path $testRoot "staged manifest"
  $env:LOCALAPPDATA = (New-Item -ItemType Directory -Path (Join-Path $testRoot "Local AppData") -Force).FullName

  foreach ($location in @($oldLocation, $targetLocation)) {
    $packaging = New-Item -ItemType Directory -Path (Join-Path $location "win11_packaging") -Force
    New-Item -ItemType File -Path (Join-Path $packaging.FullName "VertreeSparse.msix") | Out-Null
  }
  New-Item -ItemType Directory -Path $devLocation, $state.stagingFolder | Out-Null
  New-Item -ItemType File -Path (Join-Path $state.stagingFolder "AppxManifest.xml") | Out-Null

  Reset-Scenario
  $state.windowsBuild = 19045
  Assert-Fails { & $install -ExternalLocation $targetLocation } "VERTREE_WIN11_REQUIRED"
  Assert-Equal $state.actions.Count 0

  $emptyPackaging = New-Item -ItemType Directory -Path (Join-Path $devLocation "win11_packaging")
  Copy-Item -LiteralPath $install -Destination $emptyPackaging.FullName
  Copy-Item -LiteralPath (Join-Path (Split-Path -Parent $install) "sparse_package_registration.ps1") -Destination $emptyPackaging.FullName
  Copy-Item -LiteralPath (Join-Path (Split-Path -Parent $install) "sparse_package_deployment.ps1") -Destination $emptyPackaging.FullName
  $emptyInstall = Join-Path $emptyPackaging.FullName "install_sparse_package.ps1"
  Reset-Scenario
  Assert-Fails { & $emptyInstall -ExternalLocation $devLocation } "VERTREE_SPARSE_PACKAGE_MISSING"
  Assert-Equal $state.actions.Count 0

  Reset-Scenario @("Success")
  & $install -ExternalLocation $devLocation -CloseRunningApps
  Assert-Equal ($state.actions -join "|") "Add:${devLocation}:True:True"
  $firstManifest = $state.packagePath
  Assert-Equal ($firstManifest.StartsWith("$env:LOCALAPPDATA\Vertree\win11_packaging\")) $true
  Assert-Equal (Test-Path -LiteralPath (Join-Path (Split-Path -Parent $firstManifest) "resources.pri")) $true
  & $install -ExternalLocation $devLocation -EnsureRegistration
  Assert-Equal $state.actions.Count 1

  $manualRoot = Join-Path $env:LOCALAPPDATA "Vertree\win11_packaging\manual\sparse"
  New-Item -ItemType Directory -Path (Split-Path -Parent $manualRoot) -Force | Out-Null
  Copy-Item -LiteralPath (Split-Path -Parent $firstManifest) -Destination $manualRoot -Recurse
  New-Item -ItemType Directory -Path (Join-Path $manualRoot "microsoft.system.package.metadata") | Out-Null
  New-Item -ItemType File -Path (Join-Path $manualRoot "microsoft.system.package.metadata\metadata.bin") | Out-Null
  Reset-Scenario
  Set-Package $devLocation $true $manualRoot
  & $install -ExternalLocation $devLocation -EnsureRegistration
  Assert-Equal $state.actions.Count 0

  $fixtureSource = Join-Path (Split-Path -Parent $install) "sparse"
  $fixtureLoose = Join-Path $emptyPackaging.FullName "sparse"
  Copy-Item -LiteralPath $fixtureSource -Destination $fixtureLoose -Recurse
  Add-Content -LiteralPath (Join-Path $fixtureLoose "AppxManifest.xml") -Value " "
  Reset-Scenario @("AlreadyExists", "Success")
  Set-Package $devLocation $true $manualRoot
  & $emptyInstall -ExternalLocation $devLocation -EnsureRegistration
  Assert-Equal ($state.actions -join "|") "Add:${devLocation}:True:False|Remove|Add:${devLocation}:True:False"
  Assert-Equal ($state.packagePath -eq $firstManifest) $false
  Assert-Equal (Test-Path -LiteralPath $firstManifest) $true
  Assert-Equal (Test-Path -LiteralPath (Join-Path $manualRoot "AppxManifest.xml")) $true

  Reset-Scenario @("Policy")
  Assert-Fails { & $install -ExternalLocation $devLocation -EnsureRegistration } "0x80073CFF"
  Assert-Equal ($state.actions -join "|") "Add:${devLocation}:True:False"
  Assert-Equal ([Vertree.PackagePath]::Location) ""

  Reset-Scenario @("NoChange")
  Assert-Fails { & $install -ExternalLocation $devLocation } "VERTREE_SPARSE_LOCATION_MISMATCH"
  Assert-Equal ($state.actions -join "|") "Add:${devLocation}:True:False"

  Reset-Scenario @("Success")
  Set-Package $targetLocation $true
  & $install -ExternalLocation $targetLocation -EnsureRegistration -AllowUnsigned
  Assert-Equal ($state.actions -join "|") "Add:${targetLocation}:False:False"
  Assert-Equal $state.package.IsDevelopmentMode $false

  Reset-Scenario @("Policy")
  Set-Package $oldLocation $false
  Assert-Fails { & $install -ExternalLocation $targetLocation } "0x80073CFF"
  Assert-Equal ($state.actions -join "|") "Add:${targetLocation}:False:False"
  Assert-Equal ([Vertree.PackagePath]::Location) $oldLocation

  Reset-Scenario @("NoChange", "Success")
  Set-Package $oldLocation $false
  & $install -ExternalLocation $targetLocation -CloseRunningApps
  Assert-Equal ($state.actions -join "|") "Add:${targetLocation}:False:True|Remove|Add:${targetLocation}:False:True"
  Assert-Equal ([Vertree.PackagePath]::Location) $targetLocation

  Reset-Scenario @("AlreadyExists", "Policy", "Success")
  Set-Package $oldLocation $true
  Assert-Fails { & $install -ExternalLocation $targetLocation } "0x80073CFF"
  Assert-Equal ($state.actions -join "|") "Add:${targetLocation}:False:False|Remove|Add:${targetLocation}:False:False|Add:${oldLocation}:True:False"
  Assert-Equal ([Vertree.PackagePath]::Location) $oldLocation
  Assert-Equal $state.package.IsDevelopmentMode $true

  Reset-Scenario
  Set-Package "" $false
  & $uninstall -ExternalLocation $oldLocation
  Set-Package $targetLocation $false
  & $uninstall -ExternalLocation $oldLocation
  Assert-Equal $state.actions.Count 0
  & $uninstall -ExternalLocation $targetLocation
  Assert-Equal ($state.actions -join "|") "Remove"

  Write-Host "Sparse registration tests passed."
} finally {
  $env:LOCALAPPDATA = $previousLocalAppData
  if (Test-Path -LiteralPath $testRoot) {
    $resolved = (Resolve-Path -LiteralPath $testRoot).ProviderPath
    if ((Split-Path -Parent $resolved) -eq $temp.TrimEnd('\')) {
      Remove-Item -LiteralPath $resolved -Recurse -Force
    }
  }
}
