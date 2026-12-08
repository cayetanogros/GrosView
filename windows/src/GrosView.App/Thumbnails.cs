using System.Runtime.InteropServices;
using System.Runtime.InteropServices.WindowsRuntime;
using GrosView.Core;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;

namespace GrosView.App;

/// <summary>
/// Miniaturas del sistema (o el icono del tipo si no hay), en caché por versión del archivo y tamaño.
/// Se hacen en unos pocos tamaños fijos, así que cambiar el tamaño del mosaico las reutiliza.
/// </summary>
internal static class Thumbnails
{
    private static readonly int[] Buckets = [64, 128, 256, 512];
    private const int CacheLimit = 1500;
    private static readonly Dictionary<string, LinkedListNode<(string Key, ImageSource Image)>> Cache = [];
    private static readonly LinkedList<(string Key, ImageSource Image)> Recent = new();
    private static readonly SemaphoreSlim Workers = new(4);
    /// <summary>
    /// Los iconos van de uno en uno: pedidos a la vez desde varios hilos, Windows a veces devuelve
    /// el icono pequeño en medio de un lienzo grande (pasa con algunos accesos directos a programas).
    /// </summary>
    private static readonly SemaphoreSlim IconWorker = new(1);

    public static int Bucket(double pixels) => Buckets.FirstOrDefault(b => pixels <= b, 512);

    /// <summary>Ruta, fecha de modificación y tamaño: un archivo editado nunca recupera su miniatura vieja.</summary>
    public static string Key(FileItem item, int bucket) => $"{item.Path}#{item.Modified?.Ticks ?? 0}#{bucket}";

    public static ImageSource? Cached(FileItem item, int bucket)
    {
        if (!Cache.TryGetValue(Key(item, bucket), out var node)) return null;
        Recent.Remove(node);
        Recent.AddFirst(node);
        return node.Value.Image;
    }

    /// <summary>La mayor ya hecha, p. ej. para el visor mientras decodifica la imagen entera.</summary>
    public static ImageSource? LargestCached(FileItem item) =>
        Buckets.Reverse().Select(b => Cached(item, b)).FirstOrDefault(i => i != null);

    /// <summary>Se llama desde el hilo de la interfaz; el trabajo pesado va en segundo plano.</summary>
    public static async Task<ImageSource?> LoadAsync(FileItem item, int bucket)
    {
        if (Cached(item, bucket) is { } cached) return cached;
        Pixels? pixels;
        var workers = item.IsImage || item.IsPlayable ? Workers : IconWorker;
        await workers.WaitAsync();
        try
        {
            pixels = await Task.Run(() => Extract(item.Target, bucket, iconOnly: item.IsFolder));
        }
        finally
        {
            workers.Release();
        }
        if (pixels is not { } p) return null;
        var bitmap = new WriteableBitmap(p.Width, p.Height);
        using (var stream = bitmap.PixelBuffer.AsStream()) stream.Write(p.Bgra, 0, p.Bgra.Length);
        bitmap.Invalidate();
        Store(Key(item, bucket), bitmap);
        return bitmap;
    }

    /// <summary>Icono pequeño de una app de "Abrir con": la imagen de las apps de la Store o el del .exe.</summary>
    public static async Task<ImageSource?> AppIconAsync(AppHandler app)
    {
        var key = $"app#{app.IconLocation}#{app.IconIndex}";
        if (Cache.TryGetValue(key, out var node)) return node.Value.Image;
        var file = await Task.Run(() => app.IconFile);
        if (file == null || !File.Exists(file)) return null;
        ImageSource? image;
        if (FileTypes.IsImage(file))
        {
            image = new BitmapImage(new Uri(file)) { DecodePixelWidth = 32 };
        }
        else
        {
            await IconWorker.WaitAsync();
            Pixels? pixels;
            try { pixels = await Task.Run(() => Extract(file, 32, iconOnly: true)); }
            finally { IconWorker.Release(); }
            if (pixels is not { } p) return null;
            var bitmap = new WriteableBitmap(p.Width, p.Height);
            using (var stream = bitmap.PixelBuffer.AsStream()) stream.Write(p.Bgra, 0, p.Bgra.Length);
            bitmap.Invalidate();
            image = bitmap;
        }
        Store(key, image);
        return image;
    }

    private static void Store(string key, ImageSource image)
    {
        if (Cache.TryGetValue(key, out var existing)) Recent.Remove(existing);
        var node = Recent.AddFirst((key, image));
        Cache[key] = node;
        while (Cache.Count > CacheLimit && Recent.Last is { } last)
        {
            Cache.Remove(last.Value.Key);
            Recent.RemoveLast();
        }
    }

    private readonly record struct Pixels(int Width, int Height, byte[] Bgra);

    /// <summary>
    /// Miniatura del archivo. Las carpetas llevan su icono del sistema: sin "solo icono", Windows devuelve
    /// las carpetas vacías con un icono pequeño en medio de un lienzo grande.
    /// </summary>
    private static Pixels? Extract(string path, int size, bool iconOnly)
    {
        IShellItemImageFactory? factory = null;
        var bitmap = IntPtr.Zero;
        try
        {
            var id = typeof(IShellItemImageFactory).GUID;
            if (SHCreateItemFromParsingName(path, IntPtr.Zero, in id, out factory) != 0 || factory == null) return null;
            var flags = iconOnly ? SIIGBF_ICONONLY : SIIGBF_RESIZETOFIT;
            if (factory.GetImage(new SIZE { cx = size, cy = size }, flags, out bitmap) != 0) return null;
            return Read(bitmap);
        }
        catch (Exception)
        {
            return null;
        }
        finally
        {
            if (bitmap != IntPtr.Zero) DeleteObject(bitmap);
            if (factory != null) Marshal.ReleaseComObject(factory);
        }
    }

    /// <summary>Copia el HBITMAP a BGRA premultiplicado, de arriba abajo.</summary>
    private static Pixels? Read(IntPtr bitmap)
    {
        if (GetObject(bitmap, Marshal.SizeOf<BITMAP>(), out var info) == 0 || info.bmWidth <= 0 || info.bmHeight == 0) return null;
        var width = info.bmWidth;
        var height = Math.Abs(info.bmHeight);
        var header = new BITMAPINFOHEADER
        {
            biSize = Marshal.SizeOf<BITMAPINFOHEADER>(),
            biWidth = width,
            biHeight = -height,
            biPlanes = 1,
            biBitCount = 32,
        };
        var bytes = new byte[width * height * 4];
        var dc = GetDC(IntPtr.Zero);
        try
        {
            if (GetDIBits(dc, bitmap, 0, (uint)height, bytes, ref header, 0) == 0) return null;
        }
        finally
        {
            ReleaseDC(IntPtr.Zero, dc);
        }
        // Muchas miniaturas (fotos) llegan sin canal alfa: todo a 0. Entonces son opacas.
        var hasAlpha = false;
        for (var i = 3; i < bytes.Length; i += 4)
        {
            if (bytes[i] != 0) { hasAlpha = true; break; }
        }
        if (!hasAlpha)
        {
            for (var i = 3; i < bytes.Length; i += 4) bytes[i] = 255;
        }
        return new Pixels(width, height, bytes);
    }

    private const int SIIGBF_RESIZETOFIT = 0x0;
    private const int SIIGBF_ICONONLY = 0x4;

    [StructLayout(LayoutKind.Sequential)]
    private struct SIZE { public int cx; public int cy; }

    [StructLayout(LayoutKind.Sequential)]
    private struct BITMAP
    {
        public int bmType, bmWidth, bmHeight, bmWidthBytes;
        public ushort bmPlanes, bmBitsPixel;
        public IntPtr bmBits;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct BITMAPINFOHEADER
    {
        public int biSize, biWidth, biHeight;
        public ushort biPlanes, biBitCount;
        public uint biCompression, biSizeImage;
        public int biXPelsPerMeter, biYPelsPerMeter;
        public uint biClrUsed, biClrImportant;
    }

    [ComImport, InterfaceType(ComInterfaceType.InterfaceIsIUnknown), Guid("bcc18b79-ba16-442f-80c4-8a59c30c463b")]
    private interface IShellItemImageFactory
    {
        [PreserveSig] int GetImage(SIZE size, int flags, out IntPtr phbm);
    }

    [DllImport("shell32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern int SHCreateItemFromParsingName(string pszPath, IntPtr pbc, in Guid riid, out IShellItemImageFactory ppv);

    [DllImport("gdi32.dll")] private static extern bool DeleteObject(IntPtr hObject);
    [DllImport("gdi32.dll")] private static extern int GetObject(IntPtr h, int c, out BITMAP pv);
    [DllImport("gdi32.dll")] private static extern int GetDIBits(IntPtr hdc, IntPtr hbm, uint start, uint cLines, [Out] byte[] lpvBits, ref BITMAPINFOHEADER lpbmi, uint usage);
    [DllImport("user32.dll")] private static extern IntPtr GetDC(IntPtr hWnd);
    [DllImport("user32.dll")] private static extern int ReleaseDC(IntPtr hWnd, IntPtr hDC);
}
