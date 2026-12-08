param([int]$Wait = 15, [switch]$NoBuild, [string]$Folder)
# Compila la solución, arranca GrosView (en -Folder si se da) y muestra si sigue viva y el registro de errores.
$env:Path = [Environment]::GetEnvironmentVariable("Path","Machine") + ";" + [Environment]::GetEnvironmentVariable("Path","User")
$root = Split-Path -Parent $PSScriptRoot
Get-Process GrosView -ErrorAction SilentlyContinue | Stop-Process -Confirm:$false
if (-not $NoBuild) {
  $build = dotnet build "$root\GrosView.sln" -p:Platform=x64 2>&1
  $build | Select-String -Pattern " error |warning CS|Errores" | Select-Object -Unique
  if ($LASTEXITCODE -ne 0) { "BUILD FAILED"; exit 1 }
}
Remove-Item "$env:LOCALAPPDATA\GrosView\errores.log" -ErrorAction SilentlyContinue
$exe = "$root\src\GrosView.App\bin\x64\Debug\net8.0-windows10.0.19041.0\win-x64\GrosView.exe"
$p = if ($Folder) { Start-Process $exe -ArgumentList "`"$Folder`"" -PassThru } else { Start-Process $exe -PassThru }
foreach ($i in 1..$Wait) { Start-Sleep -Seconds 1; $p.Refresh(); if ($p.HasExited) { break } }
"Exited: $($p.HasExited)  Title: '$($p.MainWindowTitle)'"
Get-Content "$env:LOCALAPPDATA\GrosView\errores.log" -ErrorAction SilentlyContinue | Select-Object -First 80
