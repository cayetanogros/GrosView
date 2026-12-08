using System.Text.Json;
using CommunityToolkit.Mvvm.ComponentModel;

namespace GrosView.Core;

/// <summary>Opciones de la barra inferior. Se guardan entre sesiones en ajustes.json.</summary>
public sealed class ViewSettings : ObservableObject
{
    private sealed record Stored(ViewMode Mode, double ThumbnailSize, bool LockGrid, bool Tiles, bool ThumbnailOnly);

    private readonly string _storePath;
    private ViewMode _mode = ViewMode.Thumbnails;
    private double _thumbnailSize = GridGeometry.DefaultSize;
    private bool _lockGrid;
    private bool _tiles;
    private bool _thumbnailOnly;

    public ViewSettings(string? storePath = null)
    {
        _storePath = storePath ?? Path.Combine(AppPaths.Data, "ajustes.json");
        try
        {
            if (File.Exists(_storePath) && JsonSerializer.Deserialize<Stored>(File.ReadAllText(_storePath)) is { } stored)
            {
                _mode = Enum.IsDefined(stored.Mode) ? stored.Mode : ViewMode.Thumbnails;
                _thumbnailSize = Clamp(stored.ThumbnailSize);
                _lockGrid = stored.LockGrid;
                _tiles = stored.Tiles;
                _thumbnailOnly = stored.ThumbnailOnly;
            }
        }
        catch (Exception)
        {
            // Ajustes ilegibles: se empieza con los de serie.
        }
    }

    public ViewMode Mode { get => _mode; set { if (SetProperty(ref _mode, value)) Save(); } }
    public double ThumbnailSize { get => _thumbnailSize; set { if (SetProperty(ref _thumbnailSize, Clamp(value))) Save(); } }
    public bool LockGrid { get => _lockGrid; set { if (SetProperty(ref _lockGrid, value)) Save(); } }
    public bool Tiles { get => _tiles; set { if (SetProperty(ref _tiles, value)) Save(); } }
    public bool ThumbnailOnly { get => _thumbnailOnly; set { if (SetProperty(ref _thumbnailOnly, value)) Save(); } }

    private static double Clamp(double size) =>
        double.IsFinite(size) ? Math.Clamp(size, GridGeometry.MinimumSize, GridGeometry.MaximumSize) : GridGeometry.DefaultSize;

    private void Save()
    {
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(_storePath)!);
            File.WriteAllText(_storePath, JsonSerializer.Serialize(new Stored(Mode, ThumbnailSize, LockGrid, Tiles, ThumbnailOnly)));
        }
        catch (Exception)
        {
            // No poder guardar las opciones de vista no impide usar la app.
        }
    }
}
