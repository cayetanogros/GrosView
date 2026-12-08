using System.Text.Json;

namespace GrosView.Core;

/// <summary>Qué icono lleva una ubicación en el sidebar.</summary>
public enum LocationKind
{
    Folder, Home, Desktop, Documents, Downloads, Pictures, Videos, Cloud, InternalDrive, ExternalDrive, NetworkDrive,
}

/// <summary>Ubicaciones conocidas: nubes y unidades, y cómo se nombran y dibujan.</summary>
public static class Locations
{
    /// <summary>Carpetas de OneDrive, Dropbox, Google Drive e iCloud Drive que existan en este PC.</summary>
    public static IReadOnlyList<string> Cloud()
    {
        var candidates = new List<string?>
        {
            Environment.GetEnvironmentVariable("OneDriveConsumer"),
            Environment.GetEnvironmentVariable("OneDriveCommercial"),
            Environment.GetEnvironmentVariable("OneDrive"),
        };
        candidates.AddRange(DropboxFolders());
        candidates.Add(Path.Combine(AppPaths.Home, "Dropbox"));
        candidates.Add(Path.Combine(AppPaths.Home, "Google Drive"));
        candidates.Add(Path.Combine(AppPaths.Home, "My Drive"));
        candidates.AddRange(DriveInfo.GetDrives().Where(IsGoogleDrive).Select(d => d.RootDirectory.FullName));
        candidates.Add(Path.Combine(AppPaths.Home, "iCloudDrive"));

        var found = new List<string>();
        foreach (var candidate in candidates)
        {
            if (string.IsNullOrEmpty(candidate) || !Directory.Exists(candidate)) continue;
            var path = AppPaths.Normalize(candidate);
            if (!found.Any(f => AppPaths.SamePath(f, path))) found.Add(path);
        }
        return found;
    }

    /// <summary>Unidades listas: fijas, extraíbles y de red. Las de Google Drive van con las nubes.</summary>
    public static IReadOnlyList<string> Volumes() =>
        DriveInfo.GetDrives()
            .Where(d => SafeIsReady(d) && !IsGoogleDrive(d))
            .Select(d => d.RootDirectory.FullName)
            .ToList();

    /// <summary>Nubes primero y después las unidades, como en el Explorador.</summary>
    public static IReadOnlyList<string> Places() => Cloud().Concat(Volumes()).ToList();

    /// <summary>
    /// Nombre como en el Explorador. Las carpetas de nube muestran solo el proveedor:
    /// "OneDrive - Contoso" se ve como "OneDrive".
    /// </summary>
    public static string Name(string path)
    {
        if (CloudProvider(path) is string provider) return provider;
        return Native.DisplayName(path) ?? (Path.GetFileName(Path.TrimEndingDirectorySeparator(path)) is { Length: > 0 } name ? name : path);
    }

    public static LocationKind Kind(string path)
    {
        if (CloudProvider(path) != null) return LocationKind.Cloud;
        var root = Path.GetPathRoot(path);
        if (root != null && AppPaths.SamePath(root, path))
        {
            try
            {
                return new DriveInfo(root).DriveType switch
                {
                    DriveType.Network => LocationKind.NetworkDrive,
                    DriveType.Removable or DriveType.CDRom => LocationKind.ExternalDrive,
                    _ => LocationKind.InternalDrive,
                };
            }
            catch (ArgumentException)
            {
                return LocationKind.NetworkDrive; // \\servidor\carpeta
            }
        }
        foreach (var (folder, kind) in KnownFolders)
        {
            if (AppPaths.SamePath(folder, path)) return kind;
        }
        return LocationKind.Folder;
    }

    private static string? CloudProvider(string path)
    {
        var trimmed = Path.TrimEndingDirectorySeparator(path);
        var name = Path.GetFileName(trimmed);
        var parent = AppPaths.Parent(trimmed);
        var underHome = parent != null && AppPaths.SamePath(parent, AppPaths.Home);
        if (string.IsNullOrEmpty(name))
        {
            // Raíz de una unidad: Google Drive monta la suya ("G:\").
            try { return IsGoogleDrive(new DriveInfo(trimmed)) ? "Google Drive" : null; }
            catch (ArgumentException) { return null; }
        }
        foreach (var variable in new[] { "OneDrive", "OneDriveConsumer", "OneDriveCommercial" })
        {
            if (AppPaths.SamePath(Environment.GetEnvironmentVariable(variable), trimmed)) return "OneDrive";
        }
        if (DropboxFolders().Any(f => AppPaths.SamePath(f, trimmed))) return "Dropbox";
        if (!underHome) return null;
        if (name.StartsWith("OneDrive", StringComparison.OrdinalIgnoreCase)) return "OneDrive";
        if (name.StartsWith("Dropbox", StringComparison.OrdinalIgnoreCase)) return "Dropbox";
        if (name.Equals("Google Drive", StringComparison.OrdinalIgnoreCase) || name.Equals("My Drive", StringComparison.OrdinalIgnoreCase)) return "Google Drive";
        if (name.Equals("iCloudDrive", StringComparison.OrdinalIgnoreCase) || name.Equals("iCloud Drive", StringComparison.OrdinalIgnoreCase)) return "iCloud Drive";
        if (name.Equals("Box", StringComparison.OrdinalIgnoreCase)) return "Box";
        return null;
    }

    /// <summary>Carpetas de Dropbox según su propio info.json (personal y empresa).</summary>
    private static IEnumerable<string> DropboxFolders()
    {
        foreach (var root in new[] { Environment.SpecialFolder.ApplicationData, Environment.SpecialFolder.LocalApplicationData })
        {
            var info = Path.Combine(Environment.GetFolderPath(root), "Dropbox", "info.json");
            List<string> paths = [];
            try
            {
                if (!File.Exists(info)) continue;
                using var document = JsonDocument.Parse(File.ReadAllText(info));
                foreach (var account in document.RootElement.EnumerateObject())
                {
                    if (account.Value.ValueKind == JsonValueKind.Object
                        && account.Value.TryGetProperty("path", out var path) && path.GetString() is string value)
                    {
                        paths.Add(value);
                    }
                }
            }
            catch (Exception)
            {
                // info.json ilegible: se busca la carpeta por su nombre.
            }
            foreach (var path in paths) yield return path;
        }
    }

    private static bool IsGoogleDrive(DriveInfo drive)
    {
        try { return drive.IsReady && drive.VolumeLabel.Equals("Google Drive", StringComparison.OrdinalIgnoreCase); }
        catch (Exception) { return false; }
    }

    private static bool SafeIsReady(DriveInfo drive)
    {
        try { return drive.IsReady; }
        catch (Exception) { return false; }
    }

    private static readonly (string Folder, LocationKind Kind)[] KnownFolders =
    [
        (AppPaths.Home, LocationKind.Home),
        (Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory), LocationKind.Desktop),
        (Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments), LocationKind.Documents),
        (Native.KnownFolderPath(Native.DownloadsFolder) ?? "", LocationKind.Downloads),
        (Environment.GetFolderPath(Environment.SpecialFolder.MyPictures), LocationKind.Pictures),
        (Environment.GetFolderPath(Environment.SpecialFolder.MyVideos), LocationKind.Videos),
    ];
}
