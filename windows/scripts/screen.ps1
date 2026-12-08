param([string]$Out)
# Captura toda la pantalla principal sin tocar ventanas (sirve con el visor abierto o mientras se arrastra).
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type 'using System.Runtime.InteropServices; public static class S { [DllImport("user32.dll")] public static extern bool SetProcessDPIAware(); }'
[S]::SetProcessDPIAware() | Out-Null
$b = [Windows.Forms.Screen]::PrimaryScreen.Bounds
$bmp = New-Object Drawing.Bitmap $b.Width, $b.Height
[Drawing.Graphics]::FromImage($bmp).CopyFromScreen($b.X, $b.Y, 0, 0, $bmp.Size)
$bmp.Save($Out, [Drawing.Imaging.ImageFormat]::Png)
"$($b.Width) x $($b.Height) -> $Out"
