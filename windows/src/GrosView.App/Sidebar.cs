using System.Collections.ObjectModel;
using System.ComponentModel;
using GrosView.Core;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;

namespace GrosView.App;

/// <summary>Una fila del sidebar: cabecera de sección o carpeta.</summary>
internal sealed class SidebarEntry : INotifyPropertyChanged
{
    public event PropertyChangedEventHandler? PropertyChanged;

    private bool _isExpanded;
    private bool _hasUnrealizedChildren;
    private bool _isHovered;
    private bool _isFavorite;

    private SidebarEntry(string title, string glyph, string path, SidebarSection section, string root, bool isHeader)
    {
        Title = title;
        Glyph = glyph;
        Path = path;
        Section = section;
        Root = root;
        IsHeader = isHeader;
        _hasUnrealizedChildren = !isHeader;
        _isExpanded = isHeader;
    }

    public static SidebarEntry Header(string title, SidebarSection section) => new(title, "", "", section, "", true);

    public static SidebarEntry Folder(string path, SidebarSection section, string root, string? title = null) =>
        new(title ?? Locations.Name(path), GlyphFor(Locations.Kind(path)), path, section, root, false);

    public string Title { get; }
    public string Glyph { get; }
    public string Path { get; }
    public SidebarSection Section { get; }
    /// <summary>Ruta de la fila de primer nivel de la que cuelga.</summary>
    public string Root { get; }
    public bool IsHeader { get; }
    public bool IsLoaded { get; set; }
    public ObservableCollection<SidebarEntry> Children { get; } = [];
    public SidebarRowId? RowId => IsHeader ? null : new SidebarRowId(Section, Root, Path);
    /// <summary>Los favoritos de primer nivel se reordenan arrastrándolos.</summary>
    public bool CanReorder => !IsHeader && Section == SidebarSection.Favorites && string.Equals(Path, Root, StringComparison.OrdinalIgnoreCase);

    public bool IsExpanded
    {
        get => _isExpanded;
        set { if (_isExpanded != value) { _isExpanded = value; Notify(nameof(IsExpanded)); } }
    }

    public bool HasUnrealizedChildren
    {
        get => _hasUnrealizedChildren;
        set { if (_hasUnrealizedChildren != value) { _hasUnrealizedChildren = value; Notify(nameof(HasUnrealizedChildren)); } }
    }

    public bool IsHovered
    {
        get => _isHovered;
        set { if (_isHovered != value) { _isHovered = value; Notify(nameof(StarVisibility)); } }
    }

    public bool IsFavorite
    {
        get => _isFavorite;
        set
        {
            if (_isFavorite == value) return;
            _isFavorite = value;
            Notify(nameof(StarGlyph));
            Notify(nameof(StarForeground));
            Notify(nameof(FavoriteTitle));
        }
    }

    /// <summary>La estrella aparece al pasar el ratón: vacía añade a Favoritos, rellena quita.</summary>
    public Visibility StarVisibility => _isHovered ? Visibility.Visible : Visibility.Collapsed;
    public string StarGlyph => _isFavorite ? "" : "";
    public Brush StarForeground => _isFavorite ? StarBrush : Palette.SecondaryText;
    public string FavoriteTitle => _isFavorite ? "Quitar de Favoritos" : "Añadir a Favoritos";

    private static readonly Brush StarBrush = new SolidColorBrush(Windows.UI.Color.FromArgb(255, 0xF2, 0xB7, 0x05));

    private static string GlyphFor(LocationKind kind) => kind switch
    {
        LocationKind.Home => "",
        LocationKind.Desktop => "",
        LocationKind.Documents => "",
        LocationKind.Downloads => "",
        LocationKind.Pictures => "",
        LocationKind.Videos => "",
        LocationKind.Cloud => "",
        LocationKind.InternalDrive => "",
        LocationKind.ExternalDrive => "",
        LocationKind.NetworkDrive => "",
        _ => "",
    };

    private void Notify(string name) => PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));
}

/// <summary>
/// Árbol de carpetas. Aquí se añaden, quitan y reordenan favoritos; eso edita solo la lista de accesos.
/// Los cambios en archivos y carpetas del disco se hacen en el contenido.
/// </summary>
internal sealed class Sidebar
{
    private readonly TreeView _tree;
    private readonly Browser _browser;
    private readonly SidebarEntry _favorites = SidebarEntry.Header("Favoritos", SidebarSection.Favorites);
    private readonly SidebarEntry _places = SidebarEntry.Header("Ubicaciones", SidebarSection.Places);
    private readonly DispatcherTimer _placesTimer = new() { Interval = TimeSpan.FromSeconds(3) };
    private IReadOnlyList<string> _placePaths = [];
    /// <summary>La única fila resaltada; la misma carpeta puede estar en varias filas.</summary>
    private SidebarRowId? _selectedRow;
    private string? _revealedFolder;
    private bool _selecting;

    /// <summary>Formato propio al arrastrar un favorito para reordenarlo: su ruta.</summary>
    public const string FavoriteFormat = "GrosView.Favorite";
    /// <summary>Formato propio al arrastrar desde el contenido: las carpetas (ya resueltos los accesos directos).</summary>
    public const string FoldersFormat = "GrosView.Folders";

    private readonly Microsoft.UI.Xaml.Shapes.Rectangle _dropLine;
    /// <summary>Lo que trae el arrastre en curso, leído al entrar: un favorito a mover o carpetas a añadir.</summary>
    private (string? Favorite, IReadOnlyList<string> Folders)? _drag;
    private readonly UIElement _dropArea;
    /// <summary>
    /// Los datos del arrastre ya leídos. DragEnter llega también al pasar de fila en fila, y DragLeave igual
    /// al cancelar que al cambiar de fila: por eso cada arrastre se reconoce por sus datos.
    /// </summary>
    private Windows.ApplicationModel.DataTransfer.DataPackageView? _dragView;
    /// <summary>Favorito pulsado con el botón izquierdo, pendiente de soltar (ver <see cref="OnPointerReleased"/>).</summary>
    private SidebarEntry? _pressed;

    public Sidebar(TreeView tree, Browser browser, UIElement dropArea, Microsoft.UI.Xaml.Shapes.Rectangle dropLine)
    {
        _tree = tree;
        _browser = browser;
        _dropLine = dropLine;
        // En la rejilla que envuelve al árbol: la lista interna del árbol no deja pasar los DragOver.
        dropArea.AddHandler(UIElement.DragEnterEvent, new DragEventHandler(OnDragEnter), true);
        dropArea.AddHandler(UIElement.DragOverEvent, new DragEventHandler(OnDragOver), true);
        dropArea.AddHandler(UIElement.DropEvent, new DragEventHandler(OnDrop), true);
        dropArea.AddHandler(UIElement.DragLeaveEvent, new DragEventHandler(OnDragLeave), true);
        _dropArea = dropArea;
        dropArea.AddHandler(UIElement.PointerPressedEvent, new Microsoft.UI.Xaml.Input.PointerEventHandler(OnPointerPressed), true);
        dropArea.AddHandler(UIElement.PointerReleasedEvent, new Microsoft.UI.Xaml.Input.PointerEventHandler(OnPointerReleased), true);
        _tree.ItemsSource = new ObservableCollection<SidebarEntry> { _favorites, _places };
        _tree.Expanding += (_, args) => { if (args.Item is SidebarEntry entry) Load(entry); };
        _tree.Collapsed += (_, args) =>
        {
            if (args.Item is SidebarEntry { IsHeader: false } entry) _browser.SetExpanded(entry.Path, false);
        };
        _tree.SelectionChanged += OnSelectionChanged;

        RebuildFavorites();
        _browser.Favorites.PropertyChanged += (_, _) =>
        {
            RebuildFavorites();
            Reveal(force: true);
        };
        SetPlaces(Locations.Places());
        // Se actualiza al conectar o quitar unidades.
        _placesTimer.Tick += async (_, _) =>
        {
            var places = await Task.Run(Locations.Places);
            if (!places.SequenceEqual(_placePaths, StringComparer.OrdinalIgnoreCase))
            {
                SetPlaces(places);
                Reveal(force: true);
            }
        };
        _placesTimer.Start();
    }

    /// <summary>Si el foco del teclado está en el sidebar (Ctrl+Shift+T añade entonces la carpeta actual).</summary>
    public bool HasFocus
    {
        get
        {
            var focused = Microsoft.UI.Xaml.Input.FocusManager.GetFocusedElement(_tree.XamlRoot) as DependencyObject;
            for (var element = focused; element != null; element = VisualTreeHelper.GetParent(element))
            {
                if (element == _tree) return true;
            }
            return false;
        }
    }

    /// <summary>La carpeta cambió desde el mosaico, Alt+Arriba o deshacer: resalta una fila que encaje.</summary>
    public void Reveal(bool force = false)
    {
        var folder = _browser.Folder;
        if (!force && string.Equals(folder, _revealedFolder, StringComparison.OrdinalIgnoreCase)) return;
        _revealedFolder = folder;
        var row = folder == null ? null
            : SidebarRowId.Row(folder, _selectedRow, _browser.Favorites.Paths, _placePaths);
        _selectedRow = row;
        var entry = row == null ? null : Find(row);
        // Los contenedores de las filas recién desplegadas se crean después: se selecciona a continuación.
        _tree.DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, () => Select(entry));
    }

    /// <summary>El favorito de la fila resaltada, si es una fila de primer nivel de Favoritos (Supr lo quita).</summary>
    public string? SelectedFavorite =>
        _selectedRow is { Section: SidebarSection.Favorites } row && AppPaths.SamePath(row.Path, row.Root) ? row.Root : null;

    /// <summary>Tab: el foco pasa a la fila resaltada (o al árbol si no hay ninguna).</summary>
    public void Focus()
    {
        if (_tree.SelectedItem is { } item && _tree.ContainerFromItem(item) is Control row) row.Focus(FocusState.Keyboard);
        else _tree.Focus(FocusState.Keyboard);
    }

    // Las filas que se pueden arrastrar (favoritos de primer nivel, para reordenar) se quedan con el clic:
    // el árbol no las selecciona, y el Tapped de WinUI se pierde si el ratón se mueve unos píxeles.
    // Se abren al soltar el botón sobre la misma fila en que se pulsó, si no empezó un arrastre.

    private void OnPointerPressed(object sender, Microsoft.UI.Xaml.Input.PointerRoutedEventArgs e)
    {
        _pressed = e.GetCurrentPoint(_dropArea).Properties.IsLeftButtonPressed ? DraggableRowAt(e.OriginalSource) : null;
    }

    private void OnPointerReleased(object sender, Microsoft.UI.Xaml.Input.PointerRoutedEventArgs e)
    {
        var pressed = _pressed;
        _pressed = null;
        if (pressed != null && ReferenceEquals(DraggableRowAt(e.OriginalSource), pressed)) Activate(pressed);
    }

    /// <summary>Empezó a arrastrarse un favorito: ya no es un clic.</summary>
    public void CancelClick() => _pressed = null;

    /// <summary>
    /// El favorito arrastrable bajo el puntero: el contenido de su fila (la rejilla con CanDrag), sin contar
    /// la estrella ni la flecha de desplegar.
    /// </summary>
    private static SidebarEntry? DraggableRowAt(object source)
    {
        for (var element = source as DependencyObject; element != null; element = VisualTreeHelper.GetParent(element))
        {
            if (element is Microsoft.UI.Xaml.Controls.Primitives.ButtonBase || element is TreeViewItem) return null;
            if (element is Grid { CanDrag: true, DataContext: SidebarEntry { CanReorder: true } entry }) return entry;
        }
        return null;
    }

    /// <summary>Pulsar una fila: la resalta y abre su carpeta (como al seleccionarla en el árbol).</summary>
    private void Activate(SidebarEntry entry)
    {
        if (entry.IsHeader) return;
        Select(entry);
        _selectedRow = entry.RowId;
        _revealedFolder = AppPaths.Normalize(entry.Path);
        if (!AppPaths.SamePath(entry.Path, _browser.Folder)) _browser.Open(entry.Path);
    }

    public void ToggleFavorite(SidebarEntry entry)
    {
        if (entry.IsHeader) return;
        if (_browser.Favorites.Contains(entry.Path)) _browser.RemoveFavorite(entry.Path);
        else _browser.Favorites.Add(entry.Path);
    }

    /// <summary>Despliega una fila: lee sus subcarpetas (cada vez, para recoger las nuevas).</summary>
    private void Load(SidebarEntry entry)
    {
        if (entry.IsHeader) return;
        _browser.SetExpanded(entry.Path, true);
        var children = _browser.Subfolders.TryGetValue(AppPaths.Normalize(entry.Path), out var found) ? found : [];
        entry.IsLoaded = true;
        entry.HasUnrealizedChildren = false;
        // Sin cambios no se toca la lista: rehacerla en una fila desplegada vuelve a lanzar Expanding.
        if (entry.Children.Select(c => c.Path).SequenceEqual(children, StringComparer.OrdinalIgnoreCase)) return;
        var existing = entry.Children.ToDictionary(c => c.Path, StringComparer.OrdinalIgnoreCase);
        entry.Children.Clear();
        foreach (var path in children)
        {
            var child = existing.TryGetValue(path, out var old) ? old
                : SidebarEntry.Folder(path, entry.Section, entry.Root, System.IO.Path.GetFileName(path));
            child.IsFavorite = _browser.Favorites.Contains(path);
            entry.Children.Add(child);
        }
    }

    /// <summary>La fila de <paramref name="row"/>, desplegando las de encima. Null si no existe (carpeta oculta).</summary>
    private SidebarEntry? Find(SidebarRowId row)
    {
        var section = row.Section == SidebarSection.Favorites ? _favorites : _places;
        var entry = section.Children.FirstOrDefault(e => AppPaths.SamePath(e.Path, row.Root));
        if (entry == null) return null;
        var current = AppPaths.Normalize(row.Root);
        var target = AppPaths.Normalize(row.Path);
        while (!AppPaths.SamePath(current, target))
        {
            var rest = target[current.Length..].TrimStart('\\');
            var next = System.IO.Path.Combine(current, rest.Split('\\')[0]);
            if (!entry.IsLoaded) Load(entry);
            entry.IsExpanded = true;
            var child = entry.Children.FirstOrDefault(c => AppPaths.SamePath(c.Path, next));
            if (child == null) return null;
            entry = child;
            current = AppPaths.Normalize(next);
        }
        return entry;
    }

    private void Select(SidebarEntry? entry)
    {
        _selecting = true;
        try { _tree.SelectedItem = entry; }
        finally { _selecting = false; }
    }

    private void OnSelectionChanged(TreeView sender, TreeViewSelectionChangedEventArgs args)
    {
        if (_selecting) return;
        // SelectedItem todavía no está al día durante el evento: vale lo que trae el evento.
        if (args.AddedItems.FirstOrDefault() is not SidebarEntry entry) return;
        if (entry.IsHeader)
        {
            // Las cabeceras no se seleccionan: vuelve la fila de antes.
            Select(_selectedRow == null ? null : Find(_selectedRow));
            return;
        }
        _selectedRow = entry.RowId;
        _revealedFolder = AppPaths.Normalize(entry.Path);
        if (!AppPaths.SamePath(entry.Path, _browser.Folder)) _browser.Open(entry.Path);
    }

    private void RebuildFavorites()
    {
        var existing = _favorites.Children.ToDictionary(c => c.Path, StringComparer.OrdinalIgnoreCase);
        _favorites.Children.Clear();
        foreach (var path in _browser.Favorites.Paths)
        {
            _favorites.Children.Add(existing.TryGetValue(path, out var old) ? old
                : SidebarEntry.Folder(path, SidebarSection.Favorites, path));
        }
        UpdateStars(_favorites);
        UpdateStars(_places);
    }

    private void SetPlaces(IReadOnlyList<string> places)
    {
        _placePaths = places;
        var existing = _places.Children.ToDictionary(c => c.Path, StringComparer.OrdinalIgnoreCase);
        _places.Children.Clear();
        foreach (var path in places)
        {
            _places.Children.Add(existing.TryGetValue(path, out var old) ? old
                : SidebarEntry.Folder(path, SidebarSection.Places, path));
        }
        UpdateStars(_places);
    }

    private void UpdateStars(SidebarEntry entry)
    {
        foreach (var child in entry.Children)
        {
            child.IsFavorite = _browser.Favorites.Contains(child.Path);
            UpdateStars(child);
        }
    }

    // Arrastrar a Favoritos: carpetas del contenido o del Explorador se añaden donde se sueltan; un
    // favorito arrastrado se mueve. Solo carpetas y sin repetidos.

    private async void OnDragEnter(object sender, DragEventArgs e)
    {
        if (ReferenceEquals(e.DataView, _dragView))
        {
            // Solo ha pasado a otra fila: lo arrastrado ya está leído.
            Accept(e);
            return;
        }
        _dragView = e.DataView;
        _drag = null;
        var deferral = e.GetDeferral();
        try
        {
            var data = e.DataView;
            if (data.Contains(FavoriteFormat))
            {
                _drag = (await data.GetDataAsync(FavoriteFormat) as string, []);
            }
            else if (data.Contains(FoldersFormat))
            {
                var text = await data.GetDataAsync(FoldersFormat) as string ?? "";
                _drag = (null, Addable(text.Split('\n')));
            }
            else if (data.Contains(Windows.ApplicationModel.DataTransfer.StandardDataFormats.StorageItems))
            {
                var items = await data.GetStorageItemsAsync();
                _drag = (null, Addable(items.OfType<Windows.Storage.StorageFolder>().Select(f => f.Path)));
            }
        }
        catch (Exception)
        {
            // Lo que no se puede leer no se puede soltar aquí.
            _drag = null;
        }
        finally
        {
            // Hay que aceptar ya al entrar: si DragEnter no acepta nada, WinUI no manda DragOver.
            Accept(e);
            deferral.Complete();
        }
    }

    private IReadOnlyList<string> Addable(IEnumerable<string> paths) =>
        paths.Where(p => !string.IsNullOrEmpty(p) && Directory.Exists(p) && !_browser.Favorites.Contains(p))
            .Distinct(StringComparer.OrdinalIgnoreCase).ToList();

    private void OnDragOver(object sender, DragEventArgs e) => Accept(e);

    private void OnDragLeave(object sender, DragEventArgs e)
    {
        // Pasar de una fila a otra también llega aquí: solo cuenta si el puntero sale de la barra.
        var at = e.GetPosition(_dropArea);
        var size = _dropArea.ActualSize;
        if (at.X >= 0 && at.Y >= 0 && at.X < size.X && at.Y < size.Y) return;
        _dropLine.Visibility = Visibility.Collapsed;
    }

    /// <summary>Acepta (y marca con la línea) si lo arrastrado puede caer en ese punto de Favoritos.</summary>
    private void Accept(DragEventArgs e)
    {
        var at = _drag is { } drag && (drag.Favorite != null || drag.Folders.Count > 0) ? DropIndex(e) : null;
        if (at is not (int index, double lineY))
        {
            e.AcceptedOperation = Windows.ApplicationModel.DataTransfer.DataPackageOperation.None;
            _dropLine.Visibility = Visibility.Collapsed;
            return;
        }
        var moving = _drag!.Value.Favorite != null;
        e.AcceptedOperation = moving
            ? Windows.ApplicationModel.DataTransfer.DataPackageOperation.Move
            : Windows.ApplicationModel.DataTransfer.DataPackageOperation.Link;
        // Corto: Windows recorta el texto largo ("Añadir a…").
        e.DragUIOverride.Caption = moving ? "Mover" : "A Favoritos";
        e.DragUIOverride.IsGlyphVisible = false;
        _dropLine.Width = Math.Max(0, _tree.ActualWidth - 16);
        Canvas.SetLeft(_dropLine, 8);
        Canvas.SetTop(_dropLine, lineY - 1);
        _dropLine.Visibility = Visibility.Visible;
        e.Handled = true;
    }

    private void OnDrop(object sender, DragEventArgs e)
    {
        var dropped = _drag;
        _dropLine.Visibility = Visibility.Collapsed;
        _drag = null;
        _dragView = null;
        if (dropped is not { } drag || DropIndex(e) is not (int index, _)) return;
        if (drag.Favorite != null)
        {
            var from = _browser.Favorites.Paths.ToList().FindIndex(p => AppPaths.SamePath(p, drag.Favorite));
            if (from >= 0) _browser.Favorites.Move([from], index);
        }
        else
        {
            // Al revés, para que varias carpetas queden en su orden en el punto de caída.
            foreach (var folder in drag.Folders.Reverse()) _browser.Favorites.Add(folder, index);
        }
        e.Handled = true;
    }

    /// <summary>
    /// Posición en Favoritos bajo el puntero (antes del favorito cuya mitad queda por debajo) y la altura
    /// de la línea que la marca. Null fuera de la sección Favoritos.
    /// </summary>
    private (int Index, double LineY)? DropIndex(DragEventArgs e)
    {
        var y = e.GetPosition(_tree).Y;
        var top = Bounds(_favorites)?.Top ?? 0;
        var bottom = Bounds(_places)?.Top ?? double.PositiveInfinity;
        if (y < top || y > bottom) return null;
        var rows = _favorites.Children.Select(Bounds).ToList();
        for (var i = 0; i < rows.Count; i++)
        {
            if (rows[i] is { } row && y < row.Top + row.Height / 2) return (i, row.Top);
        }
        var last = rows.LastOrDefault(r => r != null);
        return (rows.Count, double.IsPositiveInfinity(bottom) ? last?.Bottom ?? top : bottom);
    }

    /// <summary>El rectángulo de la fila de esa entrada, en coordenadas del árbol (null si no está creada).</summary>
    private Windows.Foundation.Rect? Bounds(SidebarEntry entry)
    {
        if (_tree.ContainerFromItem(entry) is not FrameworkElement row || row.ActualHeight <= 0) return null;
        return row.TransformToVisual(_tree).TransformBounds(new Windows.Foundation.Rect(0, 0, row.ActualWidth, row.ActualHeight));
    }
}

/// <summary>Plantilla de cabecera o de carpeta.</summary>
internal sealed partial class SidebarTemplateSelector : DataTemplateSelector
{
    public DataTemplate? HeaderTemplate { get; set; }
    public DataTemplate? FolderTemplate { get; set; }

    protected override DataTemplate? SelectTemplateCore(object item) =>
        item is SidebarEntry { IsHeader: true } ? HeaderTemplate : FolderTemplate;
}

/// <summary>Plantilla de celda según la vista actual.</summary>
internal sealed partial class CellTemplateSelector : DataTemplateSelector
{
    public ViewMode Mode { get; set; }
    public DataTemplate? ThumbnailTemplate { get; set; }
    public DataTemplate? DetailsTemplate { get; set; }
    public DataTemplate? ListTemplate { get; set; }

    protected override DataTemplate? SelectTemplateCore(object item) => Mode switch
    {
        ViewMode.Details => DetailsTemplate,
        ViewMode.List => ListTemplate,
        _ => ThumbnailTemplate,
    };

    protected override DataTemplate? SelectTemplateCore(object item, DependencyObject container) => SelectTemplateCore(item);
}
