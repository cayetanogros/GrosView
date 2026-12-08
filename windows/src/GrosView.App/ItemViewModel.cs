using System.ComponentModel;
using GrosView.Core;
using Microsoft.UI;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Media;

namespace GrosView.App;

/// <summary>Cómo se dibujan ahora las celdas: lo comparten todas.</summary>
internal sealed record CellLayout(ViewMode Mode, GridGeometry Geometry, bool Tiles, bool ShowName, bool Compact, double Scale);

/// <summary>Una celda del contenido. Avisa con PropertyChanged("") y x:Bind redibuja lo que haga falta.</summary>
internal sealed class ItemViewModel(FileItem item) : INotifyPropertyChanged
{
    public event PropertyChangedEventHandler? PropertyChanged;

    private CellLayout? _layout;
    private bool _isSelected;
    private bool _isOdd;
    private int _requestedBucket;
    private bool _detailsLoaded;

    public FileItem Item { get; private set; } = item;
    public string Name => Item.Name;
    public ImageSource? Thumbnail { get; private set; }
    public bool IsSelected => _isSelected;

    public double CellWidth => _layout?.Geometry.CellWidth ?? 0;
    public double RowHeight => _layout?.Geometry.RowHeight ?? 0;
    public double Side => _layout?.Geometry.Side ?? 0;

    // Detalles y Lista
    public string Kind { get; private set; } = "";
    public string Modified { get; private set; } = "";
    public string Size { get; private set; } = "";
    public string Dimensions { get; private set; } = "";
    public Visibility SizeVisibility => Item.IsFolder ? Visibility.Collapsed : Visibility.Visible;
    public Visibility DimensionsVisibility => Item.IsImage ? Visibility.Visible : Visibility.Collapsed;
    public Visibility WideColumnsVisibility => _layout?.Compact == true ? Visibility.Collapsed : Visibility.Visible;

    // Miniaturas
    public Visibility NameVisibility => _layout?.ShowName == false ? Visibility.Collapsed : Visibility.Visible;
    private bool Tiles => _layout?.Tiles == true;
    public Thickness TilePadding => Tiles ? new Thickness(0, 6, 0, 6) : new Thickness(0);
    public Brush TileBackground => Tiles ? (_isSelected ? Palette.TileSelected : Palette.Tile) : Palette.Transparent;
    public Brush TileBorder => Tiles ? (_isSelected ? Palette.Accent : Palette.TileBorder) : Palette.Transparent;
    public Thickness TileBorderThickness => Tiles ? new Thickness(_isSelected ? 2 : 1) : new Thickness(0);
    public Brush ImageBackground => !Tiles && _isSelected ? Palette.ImageSelected : Palette.Transparent;
    public Brush NameBackground => !Tiles && _isSelected ? Palette.Accent : Palette.Transparent;
    public Brush NameForeground => !Tiles && _isSelected ? Palette.OnAccent : Palette.Text;

    /// <summary>Detalles: tarjeta si hay azulejos; si no, fondo suave al seleccionar.</summary>
    public Brush DetailsBackground => Tiles ? TileBackground : _isSelected ? Palette.DetailsSelected : Palette.Transparent;

    // Lista
    public Brush RowBackground => _isSelected ? Palette.Accent : _isOdd ? Palette.OddRow : Palette.Transparent;
    public Brush RowForeground => _isSelected ? Palette.OnAccent : Palette.Text;
    public Brush RowSecondaryForeground => _isSelected ? Palette.OnAccent : Palette.SecondaryText;

    /// <summary>El elemento cambió en el disco (misma ruta, otra fecha): miniatura y detalles nuevos.</summary>
    public void Update(FileItem fresh)
    {
        if (fresh == Item) return;
        var wasRealized = _requestedBucket != 0;
        Item = fresh;
        _requestedBucket = 0;
        _detailsLoaded = false;
        Notify();
        // Si ya estaba en pantalla, nadie más la pide: se pide aquí. Hasta que llega, se ve la de antes.
        if (wasRealized) Realize();
    }

    public void SetState(bool isSelected, bool isOdd)
    {
        if (isSelected == _isSelected && isOdd == _isOdd) return;
        _isSelected = isSelected;
        _isOdd = isOdd;
        Notify();
    }

    public void SetLayout(CellLayout layout)
    {
        if (layout == _layout) return;
        _layout = layout;
        Notify();
    }

    /// <summary>La celda está en pantalla: pide su miniatura al tamaño actual y, si hace falta, sus detalles.</summary>
    public async void Realize()
    {
        if (_layout is not { } layout) return;
        if (layout.Mode != ViewMode.Thumbnails && !_detailsLoaded) LoadDetails();

        var bucket = Thumbnails.Bucket(layout.Geometry.Side * layout.Scale);
        if (bucket == _requestedBucket) return;
        _requestedBucket = bucket;
        var item = Item;
        var image = Thumbnails.Cached(item, bucket);
        if (image == null)
        {
            Thumbnail ??= Thumbnails.LargestCached(item);
            Notify();
            image = await Thumbnails.LoadAsync(item, bucket);
        }
        if (image != null && item == Item && bucket == _requestedBucket)
        {
            Thumbnail = image;
            Notify();
        }
    }

    private async void LoadDetails()
    {
        _detailsLoaded = true;
        var item = Item;
        Kind = FileDetails.Kind(item);
        Modified = FileDetails.Modified(item);
        Size = FileDetails.Size(item);
        Dimensions = "";
        Notify();
        if (item.IsImage && await FileDetails.DimensionsAsync(item.Path) is string dimensions && item == Item)
        {
            Dimensions = dimensions;
            Notify();
        }
    }

    private void Notify() => PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(string.Empty));
}

/// <summary>Colores del sistema (siguen el tema claro u oscuro y el color de énfasis).</summary>
internal static class Palette
{
    private static Brush Resource(string key) => (Brush)Application.Current.Resources[key];

    private static SolidColorBrush WithOpacity(string colorKey, double opacity) =>
        new((Windows.UI.Color)Application.Current.Resources[colorKey]) { Opacity = opacity };

    public static readonly Brush Transparent = new SolidColorBrush(Colors.Transparent);
    public static Brush Accent { get; } = Resource("AccentFillColorDefaultBrush");
    public static Brush OnAccent { get; } = Resource("TextOnAccentFillColorPrimaryBrush");
    public static Brush Text { get; } = Resource("TextFillColorPrimaryBrush");
    public static Brush SecondaryText { get; } = Resource("TextFillColorSecondaryBrush");
    public static Brush ImageSelected { get; } = Resource("ControlFillColorSecondaryBrush");
    public static Brush DetailsSelected { get; } = WithOpacity("SystemAccentColor", 0.2);
    public static Brush Tile { get; } = Resource("CardBackgroundFillColorDefaultBrush");
    public static Brush TileSelected { get; } = WithOpacity("SystemAccentColor", 0.18);
    public static Brush TileBorder { get; } = Resource("CardStrokeColorDefaultBrush");
    public static Brush OddRow { get; } = Resource("SubtleFillColorSecondaryBrush");
}
