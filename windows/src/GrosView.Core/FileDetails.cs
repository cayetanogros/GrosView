using System.Globalization;
using Windows.Graphics.Imaging;

namespace GrosView.Core;

/// <summary>Fecha, tamaño, tipo y dimensiones de un elemento, para las vistas Detalles y Lista.</summary>
public static class FileDetails
{
    private static readonly CultureInfo Spanish = new("es-ES");

    public static string Modified(FileItem item) =>
        item.Modified is DateTime utc ? utc.ToLocalTime().ToString("d MMM yyyy, H:mm", Spanish) : "--";

    public static string Size(FileItem item)
    {
        if (item.IsFolder) return "--";
        try { return Native.FormatBytes(new FileInfo(item.Path).Length); }
        catch (Exception) { return "--"; }
    }

    /// <summary>Tipo como lo describe el Explorador: "Imagen JPEG", "Carpeta de archivos"...</summary>
    public static string Kind(FileItem item) => Native.TypeName(item.Path, item.IsFolder) ?? "";

    /// <summary>"ancho × alto" leído de la cabecera, con la orientación EXIF aplicada; null si no es una imagen legible.</summary>
    public static async Task<string?> DimensionsAsync(string path)
    {
        try
        {
            using var file = File.OpenRead(path);
            using var stream = file.AsRandomAccessStream();
            var decoder = await BitmapDecoder.CreateAsync(stream);
            return $"{decoder.OrientedPixelWidth} × {decoder.OrientedPixelHeight}";
        }
        catch (Exception)
        {
            return null;
        }
    }
}
