param(
  [Parameter(Mandatory = $true)]
  [string]$ExternalLocation
)

$ErrorActionPreference = "Stop"

. (Join-Path $PSScriptRoot "sparse_package_registration.ps1")
. (Join-Path $PSScriptRoot "sparse_package_deployment.ps1")

$target = (Resolve-Path -LiteralPath $ExternalLocation).ProviderPath.TrimEnd('\')
Invoke-WithSparseDeploymentLock {
  $registered = Get-RegisteredSparsePackage
  if ($registered.Location -eq $target) {
    Remove-AppxPackage -Package $registered.Package.PackageFullName
  }
}
