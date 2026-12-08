namespace GrosView.Core;

/// <summary>Dónde guarda la app sus datos: %LOCALAPPDATA%\GrosView.</summary>
public static class AppPaths
{
    public static string Data { get; } =
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "GrosView");

    public static string Home { get; } = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);

    public static bool SamePath(string? a, string? b) =>
        a != null && b != null && string.Equals(Normalize(a), Normalize(b), StringComparison.OrdinalIgnoreCase);

    /// <summary>Ruta completa sin separador final (salvo en la raíz de una unidad, "C:\").</summary>
    public static string Normalize(string path)
    {
        var full = Path.GetFullPath(path);
        return Path.GetPathRoot(full) == full ? full : Path.TrimEndingDirectorySeparator(full);
    }

    /// <summary>Carpeta que contiene <paramref name="path"/>, o null en la raíz.</summary>
    public static string? Parent(string path) => Path.GetDirectoryName(Path.TrimEndingDirectorySeparator(path));
}
