using System.Runtime.InteropServices.WindowsRuntime;
using Windows.Foundation;
using Windows.Graphics.Imaging;
using Windows.Storage.Streams;

namespace GrosView.Core;

/// <summary>Rectángulo normalizado (0-1) sobre la imagen tal como se ve, con origen arriba a la izquierda.</summary>
public readonly record struct CropRect(double X, double Y, double Width, double Height)
{
    public double MaxX => X + Width;
    public double MaxY => Y + Height;
}

public enum CropHandle { TopLeft, Top, TopRight, Right, BottomRight, Bottom, BottomLeft, Left, Move }

/// <summary>Recorte libre: la geometría del marco y la reescritura del archivo.</summary>
public static class Crop
{
    public static readonly CropRect Full = new(0, 0, 1, 1);

    /// <summary>Recorte más pequeño, como fracción de cada lado.</summary>
    public const double MinimumSize = 0.02;

    /// <summary>
    /// <paramref name="rect"/> tras arrastrar <paramref name="handle"/> (dx, dy normalizados), dentro de
    /// la imagen y nunca por debajo de <see cref="MinimumSize"/>.
    /// </summary>
    public static CropRect Adjust(CropRect rect, CropHandle handle, double dx, double dy)
    {
        if (handle == CropHandle.Move)
        {
            var x = Math.Min(Math.Max(rect.X + dx, 0), 1 - rect.Width);
            var y = Math.Min(Math.Max(rect.Y + dy, 0), 1 - rect.Height);
            return rect with { X = x, Y = y };
        }
        double minX = rect.X, minY = rect.Y, maxX = rect.MaxX, maxY = rect.MaxY;
        if (handle is CropHandle.TopLeft or CropHandle.Left or CropHandle.BottomLeft) minX = Math.Min(Math.Max(minX + dx, 0), maxX - MinimumSize);
        if (handle is CropHandle.TopRight or CropHandle.Right or CropHandle.BottomRight) maxX = Math.Max(Math.Min(maxX + dx, 1), minX + MinimumSize);
        if (handle is CropHandle.TopLeft or CropHandle.Top or CropHandle.TopRight) minY = Math.Min(Math.Max(minY + dy, 0), maxY - MinimumSize);
        if (handle is CropHandle.BottomLeft or CropHandle.Bottom or CropHandle.BottomRight) maxY = Math.Max(Math.Min(maxY + dy, 1), minY + MinimumSize);
        return new CropRect(minX, minY, maxX - minX, maxY - minY);
    }

    /// <summary>Imágenes que Windows sabe volver a escribir en su formato (no RAW, por ejemplo).</summary>
    public static bool CanCrop(string path) =>
        FileTypes.IsImage(path) && WritableExtensions.Value.Contains(Path.GetExtension(path));

    private static readonly Lazy<HashSet<string>> WritableExtensions = new(() =>
    {
        var extensions = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var encoder in BitmapEncoder.GetEncoderInformationEnumerator())
        {
            foreach (var extension in encoder.FileExtensions) extensions.Add(extension);
        }
        return extensions;
    });

    /// <summary>
    /// Reescribe la imagen recortada a <paramref name="rect"/>, en su formato y con sus metadatos.
    /// La orientación EXIF se aplica a los píxeles, así que queda guardada derecha (orientación 1).
    /// </summary>
    public static async Task ApplyAsync(CropRect rect, string path)
    {
        var original = await File.ReadAllBytesAsync(path);
        using var input = new InMemoryRandomAccessStream();
        await input.WriteAsync(original.AsBuffer());
        input.Seek(0);

        BitmapDecoder decoder;
        try
        {
            decoder = await BitmapDecoder.CreateAsync(input);
        }
        catch (Exception)
        {
            throw new CropException(CropError.Unreadable);
        }
        if (decoder.FrameCount != 1) throw new CropException(CropError.Animated);

        var orientation = await OrientationAsync(decoder);
        var turned = orientation is >= 5 and <= 8;
        var width = turned ? decoder.PixelHeight : decoder.PixelWidth;
        var height = turned ? decoder.PixelWidth : decoder.PixelHeight;
        var bounds = PixelBounds(rect, width, height);

        using var output = new InMemoryRandomAccessStream();
        BitmapEncoder encoder;
        try
        {
            encoder = await BitmapEncoder.CreateForTranscodingAsync(output, decoder);
        }
        catch (Exception)
        {
            throw new CropException(CropError.Unsupported);
        }
        // Orden de Windows: volteo, giro y después recorte, así que los límites van sobre la imagen derecha.
        (encoder.BitmapTransform.Flip, encoder.BitmapTransform.Rotation) = Upright(orientation);
        encoder.BitmapTransform.Bounds = bounds;
        if (orientation != 1)
        {
            try
            {
                await encoder.BitmapProperties.SetPropertiesAsync(
                [
                    new KeyValuePair<string, BitmapTypedValue>("System.Photo.Orientation", new BitmapTypedValue((ushort)1, PropertyType.UInt16)),
                ]);
            }
            catch (Exception)
            {
                // El formato no guarda orientación: los píxeles ya están derechos.
            }
        }
        try
        {
            await encoder.FlushAsync();
        }
        catch (Exception)
        {
            throw new CropException(CropError.Unsupported);
        }

        var data = new byte[output.Size];
        output.Seek(0);
        await output.ReadAsync(data.AsBuffer(), (uint)data.Length, InputStreamOptions.None);
        WriteAtomically(path, data);
    }

    /// <summary>Píxeles del recorte, redondeados hacia fuera y dentro de la imagen.</summary>
    public static BitmapBounds PixelBounds(CropRect rect, uint width, uint height)
    {
        static double Snap(double value) => Math.Abs(value - Math.Round(value)) < 1e-6 ? Math.Round(value) : value;
        var x0 = (uint)Math.Clamp(Math.Floor(Snap(rect.X * width)), 0, width);
        var y0 = (uint)Math.Clamp(Math.Floor(Snap(rect.Y * height)), 0, height);
        var x1 = (uint)Math.Clamp(Math.Ceiling(Snap(rect.MaxX * width)), x0 + 1, width);
        var y1 = (uint)Math.Clamp(Math.Ceiling(Snap(rect.MaxY * height)), y0 + 1, height);
        return new BitmapBounds { X = x0, Y = y0, Width = Math.Max(x1 - x0, 1), Height = Math.Max(y1 - y0, 1) };
    }

    /// <summary>Orientación EXIF (1-8); 1 si el formato no la tiene.</summary>
    public static async Task<ushort> OrientationAsync(BitmapDecoder decoder)
    {
        try
        {
            var properties = await decoder.BitmapProperties.GetPropertiesAsync(["System.Photo.Orientation"]);
            if (properties.TryGetValue("System.Photo.Orientation", out var value) && value.Value is ushort orientation
                && orientation is >= 1 and <= 8)
            {
                return orientation;
            }
        }
        catch (Exception)
        {
            // Formato sin metadatos de orientación (PNG, BMP...).
        }
        return 1;
    }

    /// <summary>Volteo y giro que dejan derecha una imagen guardada con esa orientación EXIF.</summary>
    public static (BitmapFlip Flip, BitmapRotation Rotation) Upright(ushort orientation) => orientation switch
    {
        2 => (BitmapFlip.Horizontal, BitmapRotation.None),
        3 => (BitmapFlip.None, BitmapRotation.Clockwise180Degrees),
        4 => (BitmapFlip.Vertical, BitmapRotation.None),
        5 => (BitmapFlip.Horizontal, BitmapRotation.Clockwise270Degrees),
        6 => (BitmapFlip.None, BitmapRotation.Clockwise90Degrees),
        7 => (BitmapFlip.Horizontal, BitmapRotation.Clockwise90Degrees),
        8 => (BitmapFlip.None, BitmapRotation.Clockwise270Degrees),
        _ => (BitmapFlip.None, BitmapRotation.None),
    };

    /// <summary>Escribe al lado y sustituye de una vez: si algo falla a medias, el original sigue intacto.</summary>
    private static void WriteAtomically(string path, byte[] data)
    {
        var temporary = Path.Combine(Path.GetDirectoryName(path)!, $".{Path.GetFileName(path)}.{Guid.NewGuid():N}.tmp");
        try
        {
            File.WriteAllBytes(temporary, data);
            File.SetAttributes(temporary, File.GetAttributes(temporary) | FileAttributes.Hidden);
            File.Move(temporary, path, overwrite: true);
            File.SetAttributes(path, File.GetAttributes(path) & ~FileAttributes.Hidden);
        }
        finally
        {
            if (File.Exists(temporary)) File.Delete(temporary);
        }
    }
}

public enum CropError { Unreadable, Animated, Unsupported }

public sealed class CropException(CropError error) : Exception(error switch
{
    CropError.Unreadable => "No se pudo leer la imagen.",
    CropError.Animated => "Las imágenes animadas no se pueden recortar.",
    _ => "GrosView no puede guardar imágenes en este formato.",
})
{
    public CropError Error { get; } = error;
}
