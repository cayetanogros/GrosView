# Genera el icono de la app (Assets\GrosView.ico) a partir de logo.jpeg, con las esquinas redondeadas.
# Lleva varios tamaños para que se vea nítido en la barra de tareas, Alt+Tab y el Explorador a cualquier escala.
#   scripts\icono.ps1
Add-Type -AssemblyName System.Drawing
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$logo = Join-Path $root "logo.jpeg"
$out = Join-Path $PSScriptRoot "..\src\GrosView.App\Assets\GrosView.ico"
$sizes = 16, 20, 24, 32, 40, 48, 64, 96, 128, 256

$source = [Drawing.Image]::FromFile($logo)
$pngs = foreach ($size in $sizes) {
  $bitmap = New-Object Drawing.Bitmap $size, $size, ([Drawing.Imaging.PixelFormat]::Format32bppArgb)
  $g = [Drawing.Graphics]::FromImage($bitmap)
  $g.SmoothingMode = [Drawing.Drawing2D.SmoothingMode]::AntiAlias
  $g.InterpolationMode = [Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
  $g.PixelOffsetMode = [Drawing.Drawing2D.PixelOffsetMode]::HighQuality
  $g.Clear([Drawing.Color]::Transparent)
  # Cuadrado redondeado (radio de un 22 %), como el icono de la barra de título.
  $r = [Math]::Max(2, $size * 0.22); $d = 2 * $r
  $path = New-Object Drawing.Drawing2D.GraphicsPath
  $path.AddArc(0, 0, $d, $d, 180, 90); $path.AddArc($size - $d, 0, $d, $d, 270, 90)
  $path.AddArc($size - $d, $size - $d, $d, $d, 0, 90); $path.AddArc(0, $size - $d, $d, $d, 90, 90)
  $path.CloseFigure()
  $brush = New-Object Drawing.TextureBrush $source
  $brush.ScaleTransform($size / $source.Width, $size / $source.Height)
  $g.FillPath($brush, $path)
  $g.Dispose(); $brush.Dispose(); $path.Dispose()
  $stream = New-Object IO.MemoryStream
  $bitmap.Save($stream, [Drawing.Imaging.ImageFormat]::Png)
  $bitmap.Dispose()
  , $stream.ToArray()
}
$source.Dispose()

# Formato ICO: cabecera, una entrada por tamaño y después los PNG.
$file = New-Object IO.MemoryStream
$w = New-Object IO.BinaryWriter $file
$w.Write([uint16]0); $w.Write([uint16]1); $w.Write([uint16]$sizes.Count)
$offset = 6 + 16 * $sizes.Count
for ($i = 0; $i -lt $sizes.Count; $i++) {
  $s = if ($sizes[$i] -ge 256) { 0 } else { $sizes[$i] }
  $w.Write([byte]$s); $w.Write([byte]$s); $w.Write([byte]0); $w.Write([byte]0)
  $w.Write([uint16]1); $w.Write([uint16]32)
  $w.Write([uint32]$pngs[$i].Length); $w.Write([uint32]$offset)
  $offset += $pngs[$i].Length
}
foreach ($png in $pngs) { $w.Write($png) }
$w.Flush()
[IO.File]::WriteAllBytes((Resolve-Path (Split-Path $out)).Path + "\GrosView.ico", $file.ToArray())
"Icono: $out ($($sizes -join ', ') px)"
