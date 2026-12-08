# Publica GrosView autocontenido (no hace falta instalar .NET) y compila el instalador con Inno Setup.
#   .\build.ps1   ->  dist\GrosView-Setup.exe
$ErrorActionPreference = "Stop"
$root = $PSScriptRoot
$publish = Join-Path $root "dist\publish"

$iscc = @("$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe", "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe", "$env:ProgramFiles\Inno Setup 6\ISCC.exe") |
  Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $iscc) { throw "Inno Setup 6 not found (https://jrsoftware.org/isdl.php)" }

# Carpeta de publicación limpia: es una copia generada, no contiene nada del usuario.
if (Test-Path $publish) { Remove-Item $publish -Recurse -Force }

dotnet publish (Join-Path $root "src\GrosView.App\GrosView.App.csproj") -c Release -r win-x64 --self-contained true `
  -p:Platform=x64 -p:WindowsPackageType=None -p:WindowsAppSDKSelfContained=true -o $publish
if ($LASTEXITCODE -ne 0) { throw "dotnet publish failed" }

& $iscc /Q (Join-Path $root "installer\GrosView.iss")
if ($LASTEXITCODE -ne 0) { throw "Inno Setup failed" }

$setup = Get-Item (Join-Path $root "dist\GrosView-Setup.exe")
"OK: $($setup.FullName) ({0:N0} MB)" -f ($setup.Length / 1MB)
