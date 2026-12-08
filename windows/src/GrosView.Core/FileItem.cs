using Microsoft.Win32;

namespace GrosView.Core;

/// <summary>
/// Un elemento de una carpeta. Es un valor: si otro programa edita el archivo cambia
/// <see cref="Modified"/>, el elemento deja de ser igual y su miniatura se regenera.
/// </summary>
public sealed record FileItem(string Path, bool IsFolder, bool IsLink = false, DateTime? Modified = null, string? LinkTarget = null)
{
    public string Id => Path;
    public string Name => System.IO.Path.GetFileName(Path);

    /// <summary>Dónde vive de verdad: el destino si es un enlace o acceso directo; si no, él mismo.</summary>
    public string Target => IsLink && LinkTarget != null ? LinkTarget : Path;

    public bool IsImage => FileTypes.IsImage(Path);

    /// <summary>Vídeo o audio, que se reproduce en el visor.</summary>
    public bool IsPlayable => FileTypes.IsPlayable(Path);
}

/// <summary>Tipo de archivo según su extensión, como lo clasifica Windows (PerceivedType).</summary>
public static class FileTypes
{
    private static readonly Dictionary<string, string?> Cache = new(StringComparer.OrdinalIgnoreCase);

    private static readonly HashSet<string> Images = new(StringComparer.OrdinalIgnoreCase)
    {
        ".jpg", ".jpeg", ".jpe", ".jfif", ".png", ".gif", ".bmp", ".tif", ".tiff", ".heic", ".heif",
        ".webp", ".avif", ".ico", ".jxr", ".wdp", ".dng", ".cr2", ".cr3", ".nef", ".arw", ".orf", ".raf", ".rw2",
    };

    private static readonly HashSet<string> Videos = new(StringComparer.OrdinalIgnoreCase)
    {
        ".mp4", ".m4v", ".mov", ".avi", ".wmv", ".mkv", ".webm", ".mpg", ".mpeg", ".3gp", ".mts", ".m2ts",
    };

    private static readonly HashSet<string> Audio = new(StringComparer.OrdinalIgnoreCase)
    {
        ".mp3", ".m4a", ".aac", ".wav", ".wma", ".flac", ".ogg", ".opus", ".aiff", ".aif",
    };

    public static bool IsImage(string path)
    {
        var extension = System.IO.Path.GetExtension(path);
        return Images.Contains(extension) || Perceived(extension) == "image";
    }

    public static bool IsPlayable(string path)
    {
        var extension = System.IO.Path.GetExtension(path);
        if (Videos.Contains(extension) || Audio.Contains(extension)) return true;
        var perceived = Perceived(extension);
        return perceived is "video" or "audio";
    }

    private static string? Perceived(string extension)
    {
        if (string.IsNullOrEmpty(extension)) return null;
        lock (Cache)
        {
            if (Cache.TryGetValue(extension, out var known)) return known;
            string? value = null;
            try
            {
                using var key = Registry.ClassesRoot.OpenSubKey(extension);
                value = (key?.GetValue("PerceivedType") as string)?.ToLowerInvariant();
            }
            catch (Exception)
            {
                // Sin acceso al registro: solo cuentan las listas de arriba.
            }
            Cache[extension] = value;
            return value;
        }
    }
}
