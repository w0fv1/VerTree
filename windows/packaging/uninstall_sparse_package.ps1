param(
  [Parameter(Mandatory = $true)]
  [string]$ExternalLocation
)

$ErrorActionPreference = "Stop"

. (Join-Path $PSScriptRoot "sparse_package_registration.ps1")

$registered = Get-RegisteredSparsePackage
$target = (Resolve-Path -LiteralPath $ExternalLocation).ProviderPath.TrimEnd('\')
if ($registered.Location -eq $target) {
  Remove-AppxPackage -Package $registered.Package.PackageFullName
}
