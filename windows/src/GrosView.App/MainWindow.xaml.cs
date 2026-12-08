using System.Collections.ObjectModel;
using GrosView.Core;
using Microsoft.UI.Input;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Windows.ApplicationModel.DataTransfer;
using Windows.Storage;
using Windows.System;
using Windows.UI.Core;

namespace GrosView.App;

public sealed partial class MainWindow : Window
{
    private readonly Browser _browser = new();
    private readonly ViewSettings _settings = new();
    private readonly Sidebar _sidebar;
    private readonly ObservableCollection<ItemViewModel> _cells = [];
    private readonly CellTemplateSelector _templates;
    private CellLayout? _layout;
    private ViewerWindow? _viewer;
    private string? _shownFolder;
    private bool _wasDeactivated;
    private bool _showingError;

    public MainWindow()
    {
        InitializeComponent();
        _templates = (CellTemplateSelector)Root.Resources["CellTemplates"];

        ExtendsContentIntoTitleBar = true;
        SetTitleBar(TitleDragArea);
        AppWindow.TitleBar.PreferredHeightOption = TitleBarHeightOption.Tall;
        // El 80 % de la pantalla, centrada (en píxeles físicos: vale con cualquier escalado).
        var work = DisplayArea.GetFromWindowId(AppWindow.Id, DisplayAreaFallback.Primary).WorkArea;
        var size = new Windows.Graphics.SizeInt32((int)(work.Width * 0.8), (int)(work.Height * 0.8));
        AppWindow.MoveAndResize(new Windows.Graphics.RectInt32(
            work.X + (work.Width - size.Width) / 2, work.Y + (work.Height - size.Height) / 2, size.Width, size.Height));
        // Icono de la ventana: barra de tareas y Alt+Tab.
        AppWindow.SetIcon(Path.Combine(AppContext.BaseDirectory, "Assets", "GrosView.ico"));

        _sidebar = new Sidebar(SidebarTree, _browser, SidebarDropArea, SidebarDropLine);
        Repeater.ItemsSource = _cells;
        ApplySettingsToBar();
        // Después de poner el valor guardado: el deslizador no debe cambiar el ajuste al crearse.
        SizeSlider.ValueChanged += SizeSlider_ValueChanged;

        _browser.PropertyChanged += (_, e) =>
        {
            // Arrastrar el marco de recorte solo mueve el marco: no hace falta repasar todo.
            if (e.PropertyName == nameof(Browser.CropRect)) _viewer?.UpdateCrop();
            else OnBrowserChanged();
        };
        _settings.PropertyChanged += (_, _) => { ApplySettingsToBar(); UpdateLayout(force: true); };
        Activated += OnActivated;
        // Sin la ventana principal, el visor no se queda abierto solo.
        Closed += (_, _) => _viewer?.Close();
        Root.Loaded += (_, _) =>
        {
            UpdateCaptionInset();
            FocusContent();
        };
        // Antes que los controles: el ScrollViewer y el árbol se quedarían las flechas.
        Root.PreviewKeyDown += Root_PreviewKeyDown;
        // También los que ya ha gestionado un control de dentro (p. ej. un clic sobre una celda).
        Scroller.AddHandler(UIElement.PointerPressedEvent, new PointerEventHandler(Scroller_PointerPressed), true);
        Scroller.AddHandler(UIElement.PointerMovedEvent, new PointerEventHandler(Scroller_PointerMoved), true);
        Scroller.AddHandler(UIElement.PointerReleasedEvent, new PointerEventHandler(Scroller_PointerReleased), true);
        Scroller.PointerCaptureLost += (_, _) => EndMarquee();

        // "GrosView.exe <carpeta>" abre esa carpeta; si no, la del usuario.
        var start = Environment.GetCommandLineArgs().Skip(1).FirstOrDefault(Directory.Exists);
        _browser.Open(start ?? AppPaths.Home);
    }

    // Modelo -> vista

    private void OnBrowserChanged()
    {
        if (!DispatcherQueue.HasThreadAccess)
        {
            DispatcherQueue.TryEnqueue(OnBrowserChanged);
            return;
        }
        UpdateViewer();

        var folderChanged = !string.Equals(_shownFolder, _browser.Folder, StringComparison.OrdinalIgnoreCase);
        _shownFolder = _browser.Folder;
        SyncCells();
        UpdateHeader();
        _sidebar.Reveal();
        if (folderChanged)
        {
            // Carpeta nueva: se empieza arriba.
            Scroller.ChangeView(null, 0, null, disableAnimation: true);
        }
        else if (!_marqueeShown)
        {
            // Con el marco, la vista no salta a lo que va tocando.
            ScrollToSelection();
        }
        if (_browser.ErrorMessage != null) ShowError(_browser.ErrorMessage);
    }

    /// <summary>Abre, actualiza o cierra la ventana del visor según el modelo.</summary>
    private void UpdateViewer()
    {
        if (_browser.IsViewing && _browser.SelectedItem is { } item)
        {
            if (_viewer != null)
            {
                _viewer.Show(item);
                return;
            }
            var viewer = new ViewerWindow(this, _browser)
            {
                KeyPressed = (key, repeat) => HandleKey(key, IsDown(VirtualKey.Control), IsDown(VirtualKey.Shift),
                    IsDown(VirtualKey.Menu), repeat, sidebar: false),
            };
            // Cerrado desde fuera (Alt+F4): el modelo también sale del visor.
            viewer.Closed += (_, _) =>
            {
                if (!ReferenceEquals(_viewer, viewer)) return;
                _viewer = null;
                _browser.CloseViewer();
            };
            _viewer = viewer;
            viewer.Show(item);
            viewer.Activate();
            // Después de lo que haya abierto el visor (un doble clic aún tiene el botón pulsado).
            DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, () =>
            {
                if (ReferenceEquals(_viewer, viewer)) viewer.Activate();
            });
        }
        else if (_viewer is { } viewer)
        {
            _viewer = null;
            viewer.Close();
            Activate();
            FocusContent();
        }
    }

    /// <summary>Lleva la lista de celdas a los elementos del modelo, conservando las que siguen.</summary>
    private void SyncCells()
    {
        var items = _browser.Items;
        var reusable = _cells.ToDictionary(c => c.Item.Id, StringComparer.OrdinalIgnoreCase);
        var wanted = new HashSet<string>(items.Select(i => i.Id), StringComparer.OrdinalIgnoreCase);
        for (var i = _cells.Count - 1; i >= 0; i--)
        {
            if (!wanted.Contains(_cells[i].Item.Id)) _cells.RemoveAt(i);
        }
        for (var i = 0; i < items.Count; i++)
        {
            var item = items[i];
            if (i < _cells.Count && string.Equals(_cells[i].Item.Id, item.Id, StringComparison.OrdinalIgnoreCase))
            {
                _cells[i].Update(item);
                continue;
            }
            if (reusable.TryGetValue(item.Id, out var cell))
            {
                var at = _cells.IndexOf(cell);
                if (at >= 0) _cells.RemoveAt(at);
                cell.Update(item);
            }
            else
            {
                cell = new ItemViewModel(item);
                if (_layout != null) cell.SetLayout(_layout);
            }
            _cells.Insert(i, cell);
        }
        for (var i = 0; i < _cells.Count; i++)
        {
            _cells[i].SetState(_browser.IsSelected(_cells[i].Item), i % 2 == 1);
        }
        EmptyText.Visibility = items.Count == 0 && _browser.Folder != null ? Visibility.Visible : Visibility.Collapsed;
    }

    private void UpdateHeader()
    {
        var folder = _browser.Folder;
        var name = folder == null ? "GrosView" : Locations.Name(folder);
        TitleText.Text = name;
        PathText.Text = folder ?? "";
        Title = name;
        MultiSelectButton.IsChecked = _browser.MultiSelectMode;
        MultiSelectIcon.Glyph = _browser.MultiSelectMode ? "" : "";

        var total = _browser.Items.Count;
        var selected = _browser.Selection.Count;
        CountText.Text = selected > 1 ? $"{selected} de {total} seleccionados"
            : total == 1 ? "1 elemento" : $"{total} elementos";
    }

    // Disposición del contenido

    private void Scroller_SizeChanged(object sender, SizeChangedEventArgs e) => UpdateLayout();

    /// <summary>Columnas y tamaños según el ancho y las opciones; los comparte el modelo (flechas) y las celdas.</summary>
    private void UpdateLayout(bool force = false)
    {
        var width = Scroller.ViewportWidth > 0 ? Scroller.ViewportWidth : Scroller.ActualWidth;
        if (width <= 0) return;
        var mode = _settings.Mode;
        var geometry = GridGeometry.Compute(mode, width, _settings.ThumbnailSize, _settings.LockGrid, _settings.Tiles,
            showName: !_settings.ThumbnailOnly);
        var layout = new CellLayout(mode, geometry, _settings.Tiles && mode != ViewMode.List,
            !_settings.ThumbnailOnly || mode != ViewMode.Thumbnails, width < GridGeometry.CompactListWidth,
            Root.XamlRoot?.RasterizationScale ?? 1);
        if (!force && layout == _layout) return;

        var modeChanged = _layout?.Mode != mode;
        _layout = layout;
        _browser.Columns = geometry.Columns;
        foreach (var cell in _cells) cell.SetLayout(layout);

        // Restar una centésima evita que el redondeo deje fuera la última columna.
        GridLayout.MinItemWidth = Math.Max(geometry.CellWidth - 0.01, 1);
        GridLayout.MinItemHeight = geometry.RowHeight;
        GridLayout.MinColumnSpacing = geometry.Spacing;
        GridLayout.MinRowSpacing = geometry.Spacing;
        GridLayout.MaximumRowsOrColumns = geometry.Columns;
        Repeater.Margin = new Thickness(geometry.OriginX, geometry.OriginY, geometry.OriginX, geometry.OriginY);

        ListHeader.Visibility = mode == ViewMode.List ? Visibility.Visible : Visibility.Collapsed;
        var wide = layout.Compact ? Visibility.Collapsed : Visibility.Visible;
        ListHeaderDimensions.Visibility = wide;
        ListHeaderKind.Visibility = wide;

        if (modeChanged)
        {
            // Otra vista, otras celdas: se vuelven a crear con la plantilla nueva.
            _templates.Mode = mode;
            Repeater.ItemsSource = null;
            Repeater.ItemsSource = _cells;
        }
        ScrollToSelection();
    }

    private void Repeater_ElementPrepared(ItemsRepeater sender, ItemsRepeaterElementPreparedEventArgs args)
    {
        if (args.Index >= 0 && args.Index < _cells.Count) _cells[args.Index].Realize();
    }

    /// <summary>Mantiene a la vista el elemento enfocado.</summary>
    private void ScrollToSelection()
    {
        if (_layout is not { } layout || _browser.SelectedIndex is not int index) return;
        // El margen del repetidor es el origen de la geometría: los marcos ya están en coordenadas del contenido.
        var frame = layout.Geometry.Frame(index);
        var margin = layout.Geometry.OriginY;
        if (frame.Y < Scroller.VerticalOffset)
        {
            Scroller.ChangeView(null, Math.Max(frame.Y - margin, 0), null, disableAnimation: true);
        }
        else if (frame.Bottom > Scroller.VerticalOffset + Scroller.ViewportHeight)
        {
            Scroller.ChangeView(null, frame.Bottom + margin - Scroller.ViewportHeight, null, disableAnimation: true);
        }
    }

    // Ratón en el contenido

    private int? IndexOf(object source)
    {
        for (var element = source as DependencyObject; element != null; element = VisualTreeHelper.GetParent(element))
        {
            if (element is UIElement ui && VisualTreeHelper.GetParent(element) == Repeater)
            {
                var index = Repeater.GetElementIndex(ui);
                return index >= 0 ? index : null;
            }
        }
        return null;
    }

    private static bool IsDown(VirtualKey key) =>
        InputKeyboardSource.GetKeyStateForCurrentThread(key).HasFlag(CoreVirtualKeyStates.Down);

    private void Repeater_Tapped(object sender, TappedRoutedEventArgs e)
    {
        if (IndexOf(e.OriginalSource) is int index)
        {
            _browser.Click(index, control: IsDown(VirtualKey.Control), shift: IsDown(VirtualKey.Shift));
        }
    }

    private void Repeater_DoubleTapped(object sender, DoubleTappedRoutedEventArgs e)
    {
        if (IndexOf(e.OriginalSource) is int index) _browser.OpenItem(index);
    }

    // Menú contextual (WINDOWS.md 3.6). Actúa sobre el elemento del clic, sin cambiar la selección.

    private void Repeater_ContextRequested(UIElement sender, ContextRequestedEventArgs args)
    {
        if (IndexOf(args.OriginalSource) is not int index || index >= _browser.Items.Count) return;
        var item = _browser.Items[index];
        var menu = new MenuFlyout();
        if (item.IsFolder)
        {
            var add = new MenuFlyoutItem { Text = "Añadir a Favoritos", Icon = new FontIcon { Glyph = "" }, IsEnabled = !_browser.Favorites.Contains(item.Target) };
            add.Click += (_, _) => _browser.Favorites.Add(item.Target);
            menu.Items.Add(add);
        }
        else
        {
            if (Crop.CanCrop(item.Path))
            {
                var crop = new MenuFlyoutItem { Text = "Recortar", Icon = new FontIcon { Glyph = "" } };
                crop.Click += (_, _) =>
                {
                    var at = _browser.Items.ToList().FindIndex(i => AppPaths.SamePath(i.Path, item.Path));
                    if (at < 0) return;
                    _browser.Select(at);
                    _browser.StartCrop();
                };
                menu.Items.Add(crop);
            }
            AddOpenWith(menu, item);
        }
        menu.Items.Add(new MenuFlyoutSeparator());
        // Con un icono fijo, el menú siempre deja hueco para los de las apps, que llegan después.
        var show = new MenuFlyoutItem { Text = "Mostrar en el Explorador", Icon = new FontIcon { Glyph = "" } };
        show.Click += (_, _) => ShowInExplorer(item.Path);
        menu.Items.Add(show);

        if (args.TryGetPosition(sender, out var point)) menu.ShowAt(sender, point);
        else menu.ShowAt((FrameworkElement)sender);
        args.Handled = true;
    }

    /// <summary>"Abrir con Fotos" y el submenú "Abrir con": la predeterminada primero y luego las demás, con icono.</summary>
    private void AddOpenWith(MenuFlyout menu, FileItem item)
    {
        var apps = OpenWith.Handlers(item.Path);
        MenuFlyoutItem Entry(AppHandler app, string text)
        {
            var entry = new MenuFlyoutItem { Text = text };
            entry.Click += (_, _) =>
            {
                try { OpenWith.Open(app, item.Path); }
                catch (Exception e) { _browser.ErrorMessage = e.Message; }
            };
            _ = SetIconAsync(entry, app);
            return entry;
        }
        if (apps.Count > 0 && apps[0].IsDefault) menu.Items.Add(Entry(apps[0], $"Abrir con {apps[0].Name}"));
        var submenu = new MenuFlyoutSubItem { Text = "Abrir con" };
        foreach (var app in apps)
        {
            submenu.Items.Add(Entry(app, app.IsDefault ? $"{app.Name} (predeterminada)" : app.Name));
            if (app.IsDefault && apps.Count > 1) submenu.Items.Add(new MenuFlyoutSeparator());
        }
        if (apps.Count > 0) submenu.Items.Add(new MenuFlyoutSeparator());
        var other = new MenuFlyoutItem { Text = "Elegir otra aplicación…" };
        other.Click += (_, _) =>
        {
            try { OpenWith.ChooseOther(item.Path, WinRT.Interop.WindowNative.GetWindowHandle(this)); }
            catch (Exception e) { _browser.ErrorMessage = e.Message; }
        };
        submenu.Items.Add(other);
        menu.Items.Add(submenu);
    }

    private static async Task SetIconAsync(MenuFlyoutItem entry, AppHandler app)
    {
        try
        {
            if (await Thumbnails.AppIconAsync(app) is { } image) entry.Icon = new ImageIcon { Source = image };
        }
        catch (Exception)
        {
            // Sin icono, la entrada sigue sirviendo.
        }
    }

    private void ShowInExplorer(string path)
    {
        try
        {
            System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo("explorer.exe", $"/select,\"{path}\"") { UseShellExecute = true });
        }
        catch (Exception e)
        {
            _browser.ErrorMessage = e.Message;
        }
    }

    // Arrastrar fuera: los elementos van como archivos a otras apps (lo seleccionado, si se arrastra
    // un elemento seleccionado). Las carpetas, además, en un formato propio para soltarlas en Favoritos.

    private async void Cell_DragStarting(UIElement sender, DragStartingEventArgs args)
    {
        // Las celdas del ItemsRepeater no tienen DataContext (x:Bind): el elemento sale de su índice.
        if (IndexOf(sender) is not int index || index >= _browser.Items.Count)
        {
            args.Cancel = true;
            return;
        }
        var dragged = _browser.Items[index];
        var items = _browser.IsSelected(dragged) ? _browser.Items.Where(_browser.IsSelected).ToList() : [dragged];
        var deferral = args.GetDeferral();
        try
        {
            var storage = new List<IStorageItem>();
            foreach (var item in items)
            {
                try
                {
                    storage.Add(Directory.Exists(item.Path)
                        ? await StorageFolder.GetFolderFromPathAsync(item.Path)
                        : await StorageFile.GetFileFromPathAsync(item.Path));
                }
                catch (Exception)
                {
                    // Un archivo que ya no está no se arrastra.
                }
            }
            if (storage.Count == 0)
            {
                args.Cancel = true;
                return;
            }
            args.Data.SetStorageItems(storage);
            args.Data.RequestedOperation = DataPackageOperation.Copy | DataPackageOperation.Move | DataPackageOperation.Link;
            var folders = items.Where(i => i.IsFolder).Select(i => i.Target).ToList();
            if (folders.Count > 0) args.Data.SetData(Sidebar.FoldersFormat, string.Join("\n", folders));
        }
        finally
        {
            deferral.Complete();
        }
    }

    /// <summary>
    /// Si la otra app los ha movido, ya no están aquí. Se vuelve a leer la carpeta siempre y unas veces
    /// más: el Explorador mueve después de dar el arrastre por terminado y no lo cuenta como "mover".
    /// </summary>
    private void Cell_DropCompleted(UIElement sender, DropCompletedEventArgs args) => App.Run(RefreshAfterDropAsync());

    private async Task RefreshAfterDropAsync()
    {
        var folder = _browser.Folder;
        foreach (var wait in new[] { 0, 500, 1500, 3000 })
        {
            await Task.Delay(wait);
            if (!AppPaths.SamePath(_browser.Folder, folder)) return;
            _browser.Refresh();
        }
    }

    // Marco de selección: arrastrar en zona vacía selecciona lo que toca. Con Ctrl o en Multiselección
    // se suma a lo que había. Un clic en zona vacía quita la selección (salvo con Ctrl).

    private Windows.Foundation.Point? _dragStart;
    private bool _dragOnItem;
    private bool _marqueeShown;
    private HashSet<string> _marqueeBase = [];

    /// <summary>Punto en coordenadas del contenido (las de <see cref="GridGeometry"/>).</summary>
    private Windows.Foundation.Point ContentPoint(PointerRoutedEventArgs e) => e.GetCurrentPoint(ContentArea).Position;

    private static bool IsInScrollBar(object source)
    {
        for (var element = source as DependencyObject; element != null; element = VisualTreeHelper.GetParent(element))
        {
            if (element is Microsoft.UI.Xaml.Controls.Primitives.ScrollBar) return true;
        }
        return false;
    }

    private void Scroller_PointerPressed(object sender, PointerRoutedEventArgs e)
    {
        if (!e.GetCurrentPoint(Scroller).Properties.IsLeftButtonPressed || IsInScrollBar(e.OriginalSource)) return;
        FocusContent();
        if (_layout is not { } layout) return;
        var point = ContentPoint(e);
        _dragStart = point;
        // Lo que empieza sobre un elemento es un clic o arrastrar el archivo, no un marco.
        _dragOnItem = layout.Geometry.IndexAt(point.X, point.Y, _browser.Items.Count) != null;
        _marqueeBase = IsDown(VirtualKey.Control) || _browser.MultiSelectMode
            ? new HashSet<string>(_browser.Selection, StringComparer.OrdinalIgnoreCase) : [];
        _marqueeShown = false;
        if (!_dragOnItem) Scroller.CapturePointer(e.Pointer);
    }

    private void Scroller_PointerMoved(object sender, PointerRoutedEventArgs e)
    {
        if (_dragStart is not { } start || _dragOnItem || _layout is not { } layout) return;
        var point = ContentPoint(e);
        if (!_marqueeShown && Math.Abs(point.X - start.X) <= 3 && Math.Abs(point.Y - start.Y) <= 3) return;
        _marqueeShown = true;
        var rect = new Box(Math.Min(start.X, point.X), Math.Min(start.Y, point.Y),
            Math.Abs(point.X - start.X), Math.Abs(point.Y - start.Y));
        foreach (var shape in new[] { Marquee, MarqueeBorder })
        {
            Canvas.SetLeft(shape, rect.X);
            Canvas.SetTop(shape, rect.Y);
            shape.Width = rect.Width;
            shape.Height = rect.Height;
            shape.Visibility = Visibility.Visible;
        }
        var items = _browser.Items;
        var touched = layout.Geometry.Indices(rect, items.Count).Select(i => items[i].Id);
        _browser.SetSelection(_marqueeBase.Concat(touched));
    }

    private void Scroller_PointerReleased(object sender, PointerRoutedEventArgs e)
    {
        if (_dragStart != null && !_dragOnItem && !_marqueeShown && !IsDown(VirtualKey.Control))
        {
            _browser.ClearSelection();
        }
        Scroller.ReleasePointerCapture(e.Pointer);
        EndMarquee();
    }

    private void EndMarquee()
    {
        _dragStart = null;
        _dragOnItem = false;
        _marqueeShown = false;
        Marquee.Visibility = Visibility.Collapsed;
        MarqueeBorder.Visibility = Visibility.Collapsed;
    }

    // Teclado (tabla de WINDOWS.md 3.5)

    private void FocusContent() => Scroller.Focus(FocusState.Programmatic);

    private void Root_PreviewKeyDown(object sender, KeyRoutedEventArgs e)
    {
        e.Handled = HandleKey(e.Key, IsDown(VirtualKey.Control), IsDown(VirtualKey.Shift), IsDown(VirtualKey.Menu),
            repeat: e.KeyStatus.WasKeyDown, sidebar: _sidebar.HasFocus);
    }

    private static Direction? DirectionOf(VirtualKey key) => key switch
    {
        VirtualKey.Left => Direction.Left,
        VirtualKey.Right => Direction.Right,
        VirtualKey.Up => Direction.Up,
        VirtualKey.Down => Direction.Down,
        _ => null,
    };

    /// <summary>Devuelve si la tecla se ha usado. Mantener pulsada una tecla que borra o abre no la repite.</summary>
    private bool HandleKey(VirtualKey key, bool control, bool shift, bool alt, bool repeat, bool sidebar)
    {
        var plain = !control && !shift && !alt;

        // En cualquier panel.
        if (key == VirtualKey.Tab && !control && !alt)
        {
            if (_browser.IsViewing) return true;
            if (sidebar) FocusContent();
            else _sidebar.Focus();
            return true;
        }
        if (alt && !control && !shift && key == VirtualKey.Up)
        {
            if (!_browser.IsViewing) _browser.GoUp();
            return true;
        }
        if (control && shift && !alt && key == VirtualKey.T)
        {
            if (!repeat) _browser.AddSelectionToFavorites(sidebar);
            return true;
        }
        if (control && !shift && !alt && key == VirtualKey.Z)
        {
            if (!repeat) App.Run(_browser.UndoAsync());
            return true;
        }

        if (_browser.IsCropping)
        {
            // Solo Intro y Esc hacen algo; las demás teclas sin modificadores no navegan ni borran.
            switch (key)
            {
                case VirtualKey.Enter: if (!repeat) App.Run(_browser.ApplyCropAsync()); break;
                case VirtualKey.Escape: _browser.CancelCrop(); break;
                default: if (!plain) return false; break;
            }
            return true;
        }

        if (sidebar)
        {
            // Las flechas son del árbol. Supr quita el favorito, nunca borra la carpeta.
            if (plain && key is VirtualKey.Delete or VirtualKey.Back)
            {
                if (!repeat && _sidebar.SelectedFavorite is string favorite) _browser.RemoveFavorite(favorite);
                return true;
            }
            return false;
        }

        if (!_browser.IsViewing)
        {
            if (control && !shift && !alt && key == VirtualKey.A)
            {
                _browser.SelectAll();
                return true;
            }
            if (shift && !control && !alt && DirectionOf(key) is Direction extend)
            {
                _browser.Move(extend, extending: true);
                return true;
            }
        }
        if (!plain) return false;

        if (DirectionOf(key) is Direction direction)
        {
            _browser.Move(direction);
            return true;
        }
        switch (key)
        {
            case VirtualKey.Enter:
                if (_browser.IsViewing) return false;
                if (!repeat) _browser.OpenSelected();
                return true;
            case VirtualKey.Space:
                if (!repeat) _browser.ToggleViewer();
                return true;
            case VirtualKey.Escape:
                if (!_browser.IsViewing) return false;
                _browser.CloseViewer();
                return true;
            case VirtualKey.Delete:
            case VirtualKey.Back:
                // Mantenerla pulsada no sigue borrando: cada archivo pide su pulsación.
                if (!repeat) App.Run(_browser.DeleteSelectedAsync());
                return true;
            case VirtualKey.C:
                // En el mosaico o en el visor; solo imágenes que se pueden volver a guardar.
                if (!repeat) _browser.StartCrop();
                return true;
            default:
                return false;
        }
    }

    // Barra de título

    private void MultiSelectButton_Click(object sender, RoutedEventArgs e)
    {
        _browser.MultiSelectMode = MultiSelectButton.IsChecked == true;
        UpdateHeader();
    }

    private void UpdateCaptionInset()
    {
        var scale = Root.XamlRoot?.RasterizationScale ?? 1;
        CaptionColumn.Width = new GridLength(AppWindow.TitleBar.RightInset / scale);
    }

    /// <summary>Al volver de otra app (p. ej. tras editar una foto), relee la carpeta.</summary>
    private void OnActivated(object sender, Microsoft.UI.Xaml.WindowActivatedEventArgs args)
    {
        if (args.WindowActivationState == WindowActivationState.Deactivated)
        {
            _wasDeactivated = true;
            return;
        }
        if (_viewer is { } viewer)
        {
            // Con el visor abierto la ventana principal no se pone delante (p. ej. el segundo clic de un
            // doble clic la vuelve a activar): el visor recupera el frente en cuanto acaba ese evento.
            DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, () =>
            {
                if (ReferenceEquals(_viewer, viewer)) viewer.Activate();
            });
            return;
        }
        UpdateCaptionInset();
        if (_wasDeactivated)
        {
            _wasDeactivated = false;
            _browser.Refresh();
        }
    }

    // Barra inferior

    private void ApplySettingsToBar()
    {
        var mode = _settings.Mode;
        SizeSlider.Value = _settings.ThumbnailSize;
        LockGridButton.IsChecked = _settings.LockGrid;
        ThumbnailsModeButton.IsChecked = mode == ViewMode.Thumbnails;
        DetailsModeButton.IsChecked = mode == ViewMode.Details;
        ListModeButton.IsChecked = mode == ViewMode.List;
        TilesCheck.IsChecked = _settings.Tiles;
        ThumbnailOnlyCheck.IsChecked = _settings.ThumbnailOnly;

        var notList = mode != ViewMode.List;
        SmallerButton.IsEnabled = notList;
        SizeSlider.IsEnabled = notList;
        LargerButton.IsEnabled = notList;
        LockGridButton.IsEnabled = notList;
        TilesCheck.IsEnabled = notList;
        ThumbnailOnlyCheck.IsEnabled = mode == ViewMode.Thumbnails;
    }

    private void SizeSlider_ValueChanged(object sender, Microsoft.UI.Xaml.Controls.Primitives.RangeBaseValueChangedEventArgs e)
    {
        if (Math.Abs(_settings.ThumbnailSize - e.NewValue) > 0.5) _settings.ThumbnailSize = e.NewValue;
    }

    private void SmallerButton_Click(object sender, RoutedEventArgs e) => _settings.ThumbnailSize -= 24;
    private void LargerButton_Click(object sender, RoutedEventArgs e) => _settings.ThumbnailSize += 24;
    private void LockGridButton_Click(object sender, RoutedEventArgs e) => _settings.LockGrid = LockGridButton.IsChecked == true;
    private void TilesCheck_Click(object sender, RoutedEventArgs e) => _settings.Tiles = TilesCheck.IsChecked == true;
    private void ThumbnailOnlyCheck_Click(object sender, RoutedEventArgs e) => _settings.ThumbnailOnly = ThumbnailOnlyCheck.IsChecked == true;

    private void ModeButton_Click(object sender, RoutedEventArgs e)
    {
        _settings.Mode = ReferenceEquals(sender, DetailsModeButton) ? ViewMode.Details
            : ReferenceEquals(sender, ListModeButton) ? ViewMode.List
            : ViewMode.Thumbnails;
        ApplySettingsToBar(); // un botón ya pulsado no se queda sin marcar
    }

    // Sidebar

    private static SidebarEntry? EntryOf(object sender) => (sender as FrameworkElement)?.DataContext as SidebarEntry;

    private void SidebarRow_PointerEntered(object sender, PointerRoutedEventArgs e)
    {
        if (EntryOf(sender) is { } entry) entry.IsHovered = true;
    }

    private void SidebarRow_PointerExited(object sender, PointerRoutedEventArgs e)
    {
        if (EntryOf(sender) is { } entry) entry.IsHovered = false;
    }

    private void SidebarStar_Click(object sender, RoutedEventArgs e)
    {
        if (EntryOf(sender) is { } entry) _sidebar.ToggleFavorite(entry);
    }

    /// <summary>
    /// Arrastrar un favorito lo reordena. Solo lleva su ruta en un formato propio: soltarlo en el
    /// Explorador no puede mover la carpeta.
    /// </summary>
    private void SidebarRow_DragStarting(UIElement sender, DragStartingEventArgs args)
    {
        if (EntryOf(sender) is not { CanReorder: true } entry)
        {
            args.Cancel = true;
            return;
        }
        _sidebar.CancelClick();
        args.Data.SetData(Sidebar.FavoriteFormat, entry.Path);
        args.Data.RequestedOperation = DataPackageOperation.Move;
    }

    private void SidebarRow_ContextRequested(UIElement sender, ContextRequestedEventArgs args)
    {
        if (EntryOf(sender) is not { } entry) return;
        var toggle = new MenuFlyoutItem { Text = entry.FavoriteTitle };
        toggle.Click += (_, _) => _sidebar.ToggleFavorite(entry);
        var menu = new MenuFlyout();
        menu.Items.Add(toggle);
        if (args.TryGetPosition(sender, out var point)) menu.ShowAt(sender, point);
        else menu.ShowAt((FrameworkElement)sender);
        args.Handled = true;
    }

    // Errores

    private async void ShowError(string message)
    {
        if (_showingError || Root.XamlRoot == null) return;
        _showingError = true;
        try
        {
            var dialog = new ContentDialog
            {
                XamlRoot = Root.XamlRoot,
                Title = "No se pudo completar la acción",
                Content = message,
                CloseButtonText = "Aceptar",
                DefaultButton = ContentDialogButton.Close,
            };
            await dialog.ShowAsync();
        }
        finally
        {
            _showingError = false;
            _browser.ErrorMessage = null;
        }
    }
}
