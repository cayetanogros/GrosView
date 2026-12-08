using System.Text.Json;
using CommunityToolkit.Mvvm.ComponentModel;

namespace GrosView.Core;

/// <summary>
/// Favoritos del sidebar: lista ordenada de accesos a carpetas, guardada en JSON.
/// Editarla nunca toca las carpetas del disco.
/// </summary>
public sealed class Favorites : ObservableObject
{
    private readonly string _storePath;
    private readonly List<string> _paths;

    public Favorites(string? storePath = null)
    {
        _storePath = storePath ?? Path.Combine(AppPaths.Data, "favoritos.json");
        _paths = Load(_storePath) ?? DefaultFolders.ToList();
    }

    public IReadOnlyList<string> Paths => _paths;

    /// <summary>Carpeta personal, Escritorio, Documentos, Descargas, Imágenes y Vídeos.</summary>
    public static IReadOnlyList<string> DefaultFolders
    {
        get
        {
            var folders = new[]
            {
                AppPaths.Home,
                Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory),
                Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments),
                Native.KnownFolderPath(Native.DownloadsFolder) ?? Path.Combine(AppPaths.Home, "Downloads"),
                Environment.GetFolderPath(Environment.SpecialFolder.MyPictures),
                Environment.GetFolderPath(Environment.SpecialFolder.MyVideos),
            };
            return folders.Where(f => !string.IsNullOrEmpty(f)).ToList();
        }
    }

    public bool Contains(string path) => IndexOf(path) != null;

    /// <summary>Añade una carpeta en <paramref name="index"/> (al final si es null). Archivos y repetidos se ignoran.</summary>
    public void Add(string path, int? index = null)
    {
        if (!Directory.Exists(path) || Contains(path)) return;
        _paths.Insert(Math.Min(index ?? _paths.Count, _paths.Count), AppPaths.Normalize(path));
        Save();
    }

    /// <summary>Quita el acceso y devuelve dónde estaba, para poder deshacerlo.</summary>
    public int? Remove(string path)
    {
        if (IndexOf(path) is not int index) return null;
        _paths.RemoveAt(index);
        Save();
        return index;
    }

    /// <summary>
    /// Mueve los elementos de <paramref name="sources"/> a <paramref name="destination"/>, que es una
    /// posición de la lista antes de moverlos (como al arrastrar una fila entre otras dos).
    /// </summary>
    public void Move(IEnumerable<int> sources, int destination)
    {
        var indices = sources.Where(i => i >= 0 && i < _paths.Count).Distinct().OrderBy(i => i).ToList();
        if (indices.Count == 0) return;
        var moving = indices.Select(i => _paths[i]).ToList();
        var insertAt = destination - indices.Count(i => i < destination);
        for (var k = indices.Count - 1; k >= 0; k--) _paths.RemoveAt(indices[k]);
        _paths.InsertRange(Math.Clamp(insertAt, 0, _paths.Count), moving);
        Save();
    }

    private int? IndexOf(string path)
    {
        var index = _paths.FindIndex(p => AppPaths.SamePath(p, path));
        return index >= 0 ? index : null;
    }

    private static List<string>? Load(string storePath)
    {
        try
        {
            return File.Exists(storePath) ? JsonSerializer.Deserialize<List<string>>(File.ReadAllText(storePath)) : null;
        }
        catch (Exception)
        {
            return null;
        }
    }

    private void Save()
    {
        Directory.CreateDirectory(Path.GetDirectoryName(_storePath)!);
        File.WriteAllText(_storePath, JsonSerializer.Serialize(_paths));
        OnPropertyChanged(nameof(Paths));
    }
}
