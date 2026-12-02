function Get-RegisteredSparsePackage {
  Get-AppxPackage -Name "w0fv1.vertree" -Publisher "CN=w0fv1" | ForEach-Object {
    $location = Get-RegisteredExternalLocation $_
    if ($location) {
      [pscustomobject]@{ Package = $_; Location = $location }
    }
  } | Select-Object -First 1
}

function Get-RegisteredExternalLocation($Package) {
  if ($null -eq $Package) {
    return ""
  }

  if (-not ("Vertree.PackagePath" -as [type])) {
    Add-Type -TypeDefinition @"
using System.Runtime.InteropServices;
using System.Text;

namespace Vertree
{
    public static class PackagePath
    {
        [DllImport("KernelBase.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
        private static extern int GetPackagePathByFullName2(
            string packageFullName, int packagePathType, ref uint pathLength, StringBuilder path);

        public static string GetExternalLocation(string packageFullName)
        {
            const int effectiveExternal = 5;
            const int insufficientBuffer = 122;
            uint size = 0;
            if (GetPackagePathByFullName2(packageFullName, effectiveExternal, ref size, null) != insufficientBuffer)
                return "";

            var path = new StringBuilder((int)size);
            return GetPackagePathByFullName2(packageFullName, effectiveExternal, ref size, path) == 0
                ? path.ToString()
                : "";
        }
    }
}
"@
  }

  return [Vertree.PackagePath]::GetExternalLocation($Package.PackageFullName).TrimEnd('\')
}
