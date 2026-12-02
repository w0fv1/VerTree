function Invoke-WithSparseDeploymentLock {
  param([scriptblock]$Action)

  $sid = [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value
  $mutex = [System.Threading.Mutex]::new($false, "Global\Vertree.SparseDeployment.$sid")
  $acquired = $false
  try {
    try {
      $acquired = $mutex.WaitOne([TimeSpan]::FromSeconds(30))
    } catch [System.Threading.AbandonedMutexException] {
      $acquired = $true
    }
    if (-not $acquired) {
      throw "Timed out waiting for another Vertree context menu registration."
    }
    & $Action
  } finally {
    if ($acquired) {
      $mutex.ReleaseMutex()
    }
    $mutex.Dispose()
  }
}

function Get-LooseSparseLayoutHash([string]$Directory) {
  $entries = Get-ChildItem -LiteralPath $Directory | Where-Object {
    $_.Name -ne "microsoft.system.package.metadata"
  }
  $files = foreach ($entry in $entries) {
    if ($entry.PSIsContainer) {
      Get-ChildItem -LiteralPath $entry.FullName -Recurse -File
    } else {
      $entry
    }
  }
  $fileIndex = foreach ($file in ($files | Sort-Object FullName)) {
    $relativePath = $file.FullName.Substring($Directory.Length + 1)
    "$relativePath $((Get-FileHash -LiteralPath $file.FullName).Hash)"
  }
  $sha256 = [System.Security.Cryptography.SHA256]::Create()
  try {
    $digest = $sha256.ComputeHash([System.Text.Encoding]::UTF8.GetBytes(($fileIndex -join "`n")))
    return [BitConverter]::ToString($digest).Replace("-", "").ToLowerInvariant()
  } finally {
    $sha256.Dispose()
  }
}

function Get-StagedLooseSparseManifest([string]$SourceDirectory, [string]$RegisteredDirectory) {
  $sourcePath = (Resolve-Path -LiteralPath $SourceDirectory).ProviderPath.TrimEnd('\')
  $layoutHash = Get-LooseSparseLayoutHash $sourcePath

  $cacheRoot = Join-Path ((Resolve-Path -LiteralPath $env:LOCALAPPDATA).ProviderPath) "Vertree\win11_packaging"
  if ($RegisteredDirectory -and (Test-Path -LiteralPath $RegisteredDirectory -PathType Container)) {
    $registeredPath = (Resolve-Path -LiteralPath $RegisteredDirectory).ProviderPath.TrimEnd('\')
    if ($registeredPath.StartsWith("$cacheRoot\", [StringComparison]::OrdinalIgnoreCase) -and
        (Get-LooseSparseLayoutHash $registeredPath) -eq $layoutHash) {
      return Join-Path $registeredPath "AppxManifest.xml"
    }
  }

  $layoutRoot = Join-Path $cacheRoot "loose\$layoutHash"
  $stagedDirectory = Join-Path $layoutRoot "sparse"
  $stagedManifest = Join-Path $stagedDirectory "AppxManifest.xml"
  if (Test-Path -LiteralPath $stagedManifest -PathType Leaf) {
    return $stagedManifest
  }

  $layoutRoot = (New-Item -ItemType Directory -Path $layoutRoot -Force).FullName
  $temporaryDirectory = Join-Path $layoutRoot ([guid]::NewGuid().ToString("N"))
  New-Item -ItemType Directory -Path $temporaryDirectory | Out-Null
  try {
    Get-ChildItem -LiteralPath $sourcePath | Where-Object {
      $_.Name -ne "microsoft.system.package.metadata"
    } | Copy-Item -Destination $temporaryDirectory -Recurse

    if ((Get-LooseSparseLayoutHash $temporaryDirectory) -ne $layoutHash) {
      throw "The Vertree context menu files changed during registration. Try again."
    }
    [IO.Directory]::Move($temporaryDirectory, $stagedDirectory)
  } finally {
    if (Test-Path -LiteralPath $temporaryDirectory) {
      $temporaryPath = (Resolve-Path -LiteralPath $temporaryDirectory).ProviderPath
      if ((Split-Path -Parent $temporaryPath) -eq $layoutRoot) {
        Remove-Item -LiteralPath $temporaryPath -Recurse -Force
      }
    }
  }
  return $stagedManifest
}
