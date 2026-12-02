function Resolve-MsixSignTool([string]$preferred) {
    if (-not [string]::IsNullOrWhiteSpace($preferred)) {
        return (Get-Item -LiteralPath $preferred -ErrorAction Stop).FullName
    }

    $command = Get-Command signtool.exe -ErrorAction SilentlyContinue
    if ($command) {
        return $command.Source
    }

    $kitsRoot = "C:\Program Files (x86)\Windows Kits\10\bin"
    if (Test-Path -LiteralPath $kitsRoot) {
        $candidate = Get-ChildItem -LiteralPath $kitsRoot -Filter signtool.exe -Recurse |
            Where-Object { $_.FullName -match '\\x64\\signtool\.exe$' } |
            Sort-Object FullName -Descending | Select-Object -First 1
        if ($candidate) {
            return $candidate.FullName
        }
    }

    throw "SignTool.exe not found. Install the Windows SDK or provide -SignTool."
}

function Protect-MsixPackage(
    [string]$PackagePath,
    [string]$SignTool,
    [string]$CertificatePath,
    [string]$CertificatePassword,
    [switch]$VerifyTrust
) {
    $signArguments = @("sign", "/fd", "SHA256", "/f", $CertificatePath)
    if (-not [string]::IsNullOrEmpty($CertificatePassword)) {
        $signArguments += @("/p", $CertificatePassword)
    }
    $signArguments += $PackagePath
    try {
        & $SignTool @signArguments | Out-Host
        if ($LASTEXITCODE -ne 0) {
            throw "MSIX signing failed: $PackagePath. The certificate subject must match the manifest Publisher."
        }
        if ($VerifyTrust) {
            & $SignTool verify /pa $PackagePath | Out-Host
            if ($LASTEXITCODE -ne 0) {
                throw "MSIX signature verification failed: $PackagePath"
            }
        }
    } catch {
        Remove-Item -LiteralPath $PackagePath -ErrorAction SilentlyContinue
        throw
    }
}
