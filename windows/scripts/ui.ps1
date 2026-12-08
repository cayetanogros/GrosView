param([string]$Action, [string]$Name, [switch]$Screen)
# Pulsa controles de GrosView por su nombre de accesibilidad (UI Automation), para probar sin ratón.
#   ui.ps1 toggle "Detalles"     pulsa un botón o casilla
#   ui.ps1 select "Imágenes"     selecciona una fila del sidebar
#   ui.ps1 names                 lista los nombres visibles
#   ui.ps1 click "x,y"           también dblclick, rclick, ctrlclick, shiftclick y move (solo mover);
#                                x,y en píxeles físicos desde la esquina de la ventana
#   ui.ps1 drag "x1,y1,x2,y2"    arrastra con el botón izquierdo (marco de selección)
#   ui.ps1 key "Ctrl+A"          pulsa una tecla con modificadores (Ctrl, Shift, Alt); varias separadas por espacios
#   -Screen                      x,y desde la esquina de la pantalla, sin traer delante la ventana (visor)
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
$ae = [System.Windows.Automation.AutomationElement]
$p = Get-Process GrosView -ErrorAction Stop | Where-Object { $_.MainWindowHandle -ne 0 } | Select-Object -First 1
$window = $ae::FromHandle($p.MainWindowHandle)
$all = [System.Windows.Automation.TreeScope]::Descendants
if ($Action -eq "names") {
  $window.FindAll($all, [System.Windows.Automation.Condition]::TrueCondition) |
    Where-Object { $_.Current.Name } | ForEach-Object { "$($_.Current.ControlType.ProgrammaticName) | $($_.Current.Name)" } | Select-Object -First 80
  return
}
if ($Action -in "dblclick", "click", "rclick", "move", "ctrlclick", "shiftclick", "drag", "key") {
  Add-Type @"
using System; using System.Runtime.InteropServices;
public static class M {
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern void mouse_event(uint f, int x, int y, uint d, IntPtr e);
  [DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, IntPtr extra);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
}
"@
  [M]::SetProcessDPIAware() | Out-Null
  # Con -Screen, x,y son de la pantalla y no se trae la ventana principal delante (p. ej. con el visor abierto).
  if (-not $Screen) { [M]::SetForegroundWindow($p.MainWindowHandle) | Out-Null }
  Start-Sleep -Milliseconds 300
  $r = New-Object M+RECT; if (-not $Screen) { [M]::GetWindowRect($p.MainWindowHandle, [ref]$r) | Out-Null }
  $vk = @{ Ctrl = 0x11; Shift = 0x10; Alt = 0x12; Enter = 0x0D; Esc = 0x1B; Space = 0x20; Tab = 0x09; Back = 0x08; Delete = 0x2E
           Left = 0x25; Up = 0x26; Right = 0x27; Down = 0x28 }
  # Las flechas y Supr son teclas extendidas: sin la marca, con Shift llegan como teclado numérico.
  $extended = 0x25, 0x26, 0x27, 0x28, 0x2E
  function Press([int]$code, [bool]$down) {
    $flags = ($(if ($down) { 0 } else { 2 })) -bor ($(if ($extended -contains $code) { 1 } else { 0 }))
    [M]::keybd_event([byte]$code, 0, [uint32]$flags, [IntPtr]::Zero)
  }
  function MoveTo([int]$x, [int]$y) {
    [M]::SetCursorPos($r.L + $x, $r.T + $y) | Out-Null
    # Un movimiento de verdad: SetCursorPos solo no siempre llega como evento de puntero.
    [M]::mouse_event(1, 1, 0, 0, [IntPtr]::Zero); [M]::mouse_event(1, -1, 0, 0, [IntPtr]::Zero); Start-Sleep -Milliseconds 60
  }
  if ($Action -eq "key") {
    foreach ($combo in $Name.Split(" ")) {
      $codes = foreach ($part in $combo.Split("+")) { if ($vk.ContainsKey($part)) { $vk[$part] } else { [int][char]$part.ToUpper() } }
      foreach ($c in $codes) { Press $c $true; Start-Sleep -Milliseconds 20 }
      [array]::Reverse($codes); foreach ($c in $codes) { Press $c $false; Start-Sleep -Milliseconds 20 }
      Start-Sleep -Milliseconds 150
    }
    "ok key $Name"
    return
  }
  $xy = $Name.Split(",") | ForEach-Object { [int]$_ }
  MoveTo $xy[0] $xy[1]
  if ($Action -eq "drag") {
    [M]::mouse_event(2, 0, 0, 0, [IntPtr]::Zero); Start-Sleep -Milliseconds 60
    for ($i = 1; $i -le 10; $i++) { MoveTo ($xy[0] + ($xy[2] - $xy[0]) * $i / 10) ($xy[1] + ($xy[3] - $xy[1]) * $i / 10) }
    [M]::mouse_event(4, 0, 0, 0, [IntPtr]::Zero)
    "ok drag $Name"
    return
  }
  $modifier = switch ($Action) { "ctrlclick" { 0x11 } "shiftclick" { 0x10 } default { 0 } }
  if ($modifier) { Press $modifier $true; Start-Sleep -Milliseconds 30 }
  $times = switch ($Action) { "dblclick" { 2 } "move" { 0 } default { 1 } }
  # Botón izquierdo: 2/4; derecho: 8/16.
  $down, $up = if ($Action -eq "rclick") { 8, 16 } else { 2, 4 }
  for ($i = 0; $i -lt $times; $i++) { [M]::mouse_event($down, 0, 0, 0, [IntPtr]::Zero); [M]::mouse_event($up, 0, 0, 0, [IntPtr]::Zero); Start-Sleep -Milliseconds 60 }
  if ($modifier) { Press $modifier $false }
  "ok $Action $Name"
  return
}
$cond = New-Object System.Windows.Automation.PropertyCondition($ae::NameProperty, $Name)
$el = $window.FindFirst($all, $cond)
if (-not $el) { "No encontrado: $Name"; exit 1 }
switch ($Action) {
  "toggle" {
    $pat = $null
    if ($el.TryGetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern, [ref]$pat)) { $pat.Toggle() }
    elseif ($el.TryGetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern, [ref]$pat)) { $pat.Invoke() }
    else { "Sin patrón para $Name"; exit 1 }
  }
  "select" {
    $item = $el
    while ($item -and $item.Current.ControlType -ne [System.Windows.Automation.ControlType]::TreeItem) {
      $item = [System.Windows.Automation.TreeWalker]::ControlViewWalker.GetParent($item)
    }
    $pat = $item.GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern)
    $pat.Select()
  }
}
"ok $Action $Name"
