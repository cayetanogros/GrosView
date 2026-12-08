using GrosView.Core;
using Microsoft.UI;
using Microsoft.UI.Input;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Microsoft.UI.Xaml.Shapes;
using Windows.Foundation;
using Windows.Graphics.Imaging;
using Windows.Media.Core;
using Windows.Media.Playback;
using Windows.Storage;
using Windows.Storage.Streams;

namespace GrosView.App;

/// <summary>
/// Visor a pantalla completa: ventana sin bordes, fondo negro, por encima de la barra de tareas, en la
/// pantalla de la ventana principal. Las teclas siguen yendo al <see cref="Browser"/> a través de
/// <see cref="KeyPressed"/>. Con <see cref="Browser.IsCropping"/> muestra el marco de recorte.
/// </summary>
internal sealed class ViewerWindow : Window
{
    private static readonly SolidColorBrush White = new(Colors.White);
    private static readonly SolidColorBrush Dim = new(Windows.UI.Color.FromArgb(140, 0, 0, 0));
    private static readonly SolidColorBrush Faint = new(Windows.UI.Color.FromArgb(180, 255, 255, 255));

    private readonly Browser _browser;
    private readonly CursorGrid _root = new() { Background = new SolidColorBrush(Colors.Black) };
    /// <summary>Del tamaño exacto de la imagen dibujada: el marco de recorte va encima, en sus coordenadas.</summary>
    private readonly Grid _stage = new() { HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
    private readonly Image _image = new() { Stretch = Stretch.Uniform };
    private readonly MediaPlayerElement _player = new()
    {
        AreTransportControlsEnabled = true,
        AutoPlay = true,
        Stretch = Stretch.Uniform,
        Visibility = Visibility.Collapsed,
    };
    private readonly StackPanel _captionBar = new()
    {
        Orientation = Orientation.Horizontal,
        Spacing = 12,
        HorizontalAlignment = HorizontalAlignment.Center,
        VerticalAlignment = VerticalAlignment.Bottom,
        Margin = new Thickness(16, 0, 16, 12),
    };
    private readonly TextBlock _caption = new()
    {
        Foreground = Faint,
        VerticalAlignment = VerticalAlignment.Center,
        TextTrimming = TextTrimming.CharacterEllipsis,
        IsHitTestVisible = false,
    };
    private readonly Button _cropButton;
    private readonly Border _cropBar;

    // Marco de recorte: oscurecido fuera (4 bandas), tercios, borde y 8 tiradores.
    private readonly Canvas _overlay = new() { IsHitTestVisible = false, Visibility = Visibility.Collapsed };
    private readonly Rectangle[] _dim = new Rectangle[4];
    private readonly Line[] _thirds = new Line[4];
    private readonly Rectangle _frame = new() { Stroke = White, StrokeThickness = 1.5 };
    private readonly Rectangle[] _handles = new Rectangle[8];

    private const double HandleSize = 12;
    /// <summary>Zona sensible de cada tirador, como en la versión de Mac.</summary>
    private const double HandleReach = 14;

    private FileItem? _item;
    /// <summary>Clave del archivo mostrado (ruta y versión): uno editado o recortado se vuelve a cargar.</summary>
    private string? _shownKey;
    /// <summary>Cada carga lleva su número; una que acaba tarde no pisa a la del archivo nuevo.</summary>
    private int _load;
    private CropHandle? _dragHandle;
    private Point _dragStart;
    private CropRect _dragStartRect;

    /// <summary>Tecla pulsada en el visor: (tecla, repetida). Devuelve si se ha usado.</summary>
    public Func<Windows.System.VirtualKey, bool, bool>? KeyPressed { get; set; }

    public ViewerWindow(Window owner, Browser browser)
    {
        _browser = browser;
        Title = "GrosView";
        _root.RequestedTheme = ElementTheme.Dark;

        for (var i = 0; i < _dim.Length; i++) _overlay.Children.Add(_dim[i] = new Rectangle { Fill = Dim });
        for (var i = 0; i < _thirds.Length; i++)
        {
            _overlay.Children.Add(_thirds[i] = new Line { Stroke = new SolidColorBrush(Windows.UI.Color.FromArgb(90, 255, 255, 255)), StrokeThickness = 0.5 });
        }
        _overlay.Children.Add(_frame);
        for (var i = 0; i < _handles.Length; i++)
        {
            _overlay.Children.Add(_handles[i] = new Rectangle
            {
                Width = HandleSize,
                Height = HandleSize,
                RadiusX = 2,
                RadiusY = 2,
                Fill = White,
                // Se ve también sobre zonas blancas de la foto.
                Stroke = new SolidColorBrush(Windows.UI.Color.FromArgb(90, 0, 0, 0)),
                StrokeThickness = 0.5,
            });
        }
        _stage.Children.Add(_image);
        _stage.Children.Add(_overlay);
        _stage.SizeChanged += (_, _) => LayoutOverlay();

        _cropButton = new Button
        {
            Content = new StackPanel
            {
                Orientation = Orientation.Horizontal,
                Spacing = 6,
                Children =
                {
                    new FontIcon { Glyph = "", FontSize = 14 },
                    new TextBlock { Text = "Recortar" },
                },
            },
            Foreground = Faint,
            Background = new SolidColorBrush(Colors.Transparent),
            BorderThickness = new Thickness(0),
            Padding = new Thickness(6, 2, 6, 2),
            AllowFocusOnInteraction = false,
        };
        ToolTipService.SetToolTip(_cropButton, "Recortar (C)");
        _cropButton.Click += (_, _) => _browser.StartCrop();
        _captionBar.Children.Add(_caption);
        _captionBar.Children.Add(_cropButton);

        var cancel = new Button { Content = "Cancelar", AllowFocusOnInteraction = false };
        ToolTipService.SetToolTip(cancel, "Esc");
        cancel.Click += (_, _) => _browser.CancelCrop();
        var apply = new Button
        {
            Content = "Recortar",
            AllowFocusOnInteraction = false,
            Style = (Style)Application.Current.Resources["AccentButtonStyle"],
        };
        ToolTipService.SetToolTip(apply, "Intro");
        apply.Click += (_, _) => App.Run(_browser.ApplyCropAsync());
        _cropBar = new Border
        {
            Background = new SolidColorBrush(Windows.UI.Color.FromArgb(180, 0, 0, 0)),
            CornerRadius = new CornerRadius(24),
            Padding = new Thickness(16, 10, 16, 10),
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Bottom,
            Margin = new Thickness(0, 0, 0, 20),
            Visibility = Visibility.Collapsed,
            Child = new StackPanel
            {
                Orientation = Orientation.Horizontal,
                Spacing = 12,
                Children =
                {
                    new TextBlock
                    {
                        Text = "Arrastra el marco para recortar",
                        Foreground = new SolidColorBrush(Windows.UI.Color.FromArgb(204, 255, 255, 255)),
                        VerticalAlignment = VerticalAlignment.Center,
                    },
                    cancel,
                    apply,
                },
            },
        };

        _root.Children.Add(_stage);
        _root.Children.Add(_player);
        _root.Children.Add(_captionBar);
        _root.Children.Add(_cropBar);
        // Antes que los controles del reproductor: Espacio y las flechas son del visor.
        _root.PreviewKeyDown += (_, e) =>
        {
            if (KeyPressed?.Invoke(e.Key, e.KeyStatus.WasKeyDown) == true) e.Handled = true;
        };
        _root.PointerPressed += Root_PointerPressed;
        _root.PointerMoved += Root_PointerMoved;
        _root.PointerReleased += Root_PointerReleased;
        _root.PointerCaptureLost += (_, _) => _dragHandle = null;
        Content = _root;

        AppWindow.SetIcon(System.IO.Path.Combine(AppContext.BaseDirectory, "Assets", "GrosView.ico"));
        // La pantalla donde está la ventana principal.
        var display = DisplayArea.GetFromWindowId(owner.AppWindow.Id, DisplayAreaFallback.Nearest);
        AppWindow.MoveAndResize(display.OuterBounds);
        AppWindow.SetPresenter(AppWindowPresenterKind.FullScreen);
        Closed += (_, _) => StopPlayer();
    }

    /// <summary>Muestra el archivo (lo recarga solo si ha cambiado) y el marco de recorte si toca.</summary>
    public void Show(FileItem item)
    {
        _item = item;
        ShowItem(item);
        UpdateCrop();
    }

    private void ShowItem(FileItem item)
    {
        var key = Thumbnails.Key(item, 0);
        if (key == _shownKey) return;
        _shownKey = key;
        var load = ++_load;
        _caption.Text = item.Name;
        // Encima de los controles del reproductor, que ocupan la parte de abajo.
        _captionBar.Margin = new Thickness(16, 0, 16, item.IsPlayable ? 110 : 12);
        StopPlayer();

        if (item.IsPlayable)
        {
            // Vídeo y audio empiezan solos, con controles.
            _image.Source = null;
            _stage.Visibility = Visibility.Collapsed;
            _player.Visibility = Visibility.Visible;
            _player.Source = MediaSource.CreateFromUri(new Uri(item.Path));
            return;
        }

        _player.Visibility = Visibility.Collapsed;
        _stage.Visibility = Visibility.Visible;
        // Al instante, la miniatura que ya hay; luego la imagen entera.
        _image.Source = Thumbnails.LargestCached(item);
        if (item.IsImage)
        {
            _image.MaxWidth = double.PositiveInfinity;
            _image.MaxHeight = double.PositiveInfinity;
            _ = LoadImageAsync(item, load);
        }
        else
        {
            // Otros archivos: la vista previa del sistema (o el icono grande), sin ampliarla mucho.
            _image.MaxWidth = 256;
            _image.MaxHeight = 256;
            _ = LoadPreviewAsync(item, load);
        }
    }

    /// <summary>Marco y barra de recorte según el modelo. También mientras se arrastra el marco.</summary>
    public void UpdateCrop()
    {
        var cropping = _browser.IsCropping && _item is { IsImage: true };
        _cropBar.Visibility = cropping ? Visibility.Visible : Visibility.Collapsed;
        _captionBar.Visibility = cropping ? Visibility.Collapsed : Visibility.Visible;
        _cropButton.Visibility = _item != null && Crop.CanCrop(_item.Path) ? Visibility.Visible : Visibility.Collapsed;
        _overlay.Visibility = cropping ? Visibility.Visible : Visibility.Collapsed;
        // Un poco de aire para que los tiradores no queden cortados por el borde de la pantalla, y abajo
        // sitio para la barra, que así no tapa el tirador de abajo.
        _stage.Margin = cropping ? new Thickness(24, 24, 24, 96) : new Thickness(0);
        if (!cropping)
        {
            _dragHandle = null;
            _root.Cursor = InputSystemCursorShape.Arrow;
        }
        LayoutOverlay();
    }

    /// <summary>El marco en píxeles de pantalla (DIP) dentro de la imagen.</summary>
    private Rect FrameRect()
    {
        double w = _stage.ActualWidth, h = _stage.ActualHeight;
        var crop = _browser.CropRect;
        return new Rect(crop.X * w, crop.Y * h, crop.Width * w, crop.Height * h);
    }

    private void LayoutOverlay()
    {
        if (_overlay.Visibility != Visibility.Visible) return;
        double w = _stage.ActualWidth, h = _stage.ActualHeight;
        var r = FrameRect();
        // Bandas oscuras: arriba, abajo, izquierda y derecha del marco.
        Place(_dim[0], 0, 0, w, r.Top);
        Place(_dim[1], 0, r.Bottom, w, h - r.Bottom);
        Place(_dim[2], 0, r.Top, r.Left, r.Height);
        Place(_dim[3], r.Right, r.Top, w - r.Right, r.Height);
        Place(_frame, r.Left, r.Top, r.Width, r.Height);
        for (var i = 0; i < 2; i++)
        {
            var fraction = (i + 1) / 3.0;
            var x = r.Left + r.Width * fraction;
            var y = r.Top + r.Height * fraction;
            (_thirds[i].X1, _thirds[i].Y1, _thirds[i].X2, _thirds[i].Y2) = (x, r.Top, x, r.Bottom);
            (_thirds[i + 2].X1, _thirds[i + 2].Y1, _thirds[i + 2].X2, _thirds[i + 2].Y2) = (r.Left, y, r.Right, y);
        }
        for (var i = 0; i < _handles.Length; i++)
        {
            var at = HandlePosition((CropHandle)i, r);
            Canvas.SetLeft(_handles[i], at.X - HandleSize / 2);
            Canvas.SetTop(_handles[i], at.Y - HandleSize / 2);
        }
    }

    private static void Place(FrameworkElement element, double x, double y, double width, double height)
    {
        Canvas.SetLeft(element, x);
        Canvas.SetTop(element, y);
        element.Width = Math.Max(0, width);
        element.Height = Math.Max(0, height);
    }

    /// <summary>Centro de cada tirador; los 8 primeros valores de <see cref="CropHandle"/>.</summary>
    private static Point HandlePosition(CropHandle handle, Rect r)
    {
        var x = handle switch
        {
            CropHandle.TopLeft or CropHandle.Left or CropHandle.BottomLeft => r.Left,
            CropHandle.TopRight or CropHandle.Right or CropHandle.BottomRight => r.Right,
            _ => r.Left + r.Width / 2,
        };
        var y = handle switch
        {
            CropHandle.TopLeft or CropHandle.Top or CropHandle.TopRight => r.Top,
            CropHandle.BottomLeft or CropHandle.Bottom or CropHandle.BottomRight => r.Bottom,
            _ => r.Top + r.Height / 2,
        };
        return new Point(x, y);
    }

    /// <summary>Qué se arrastra desde ese punto: un tirador, el marco entero o nada.</summary>
    private CropHandle? HandleAt(Point point)
    {
        var r = FrameRect();
        for (var i = 0; i < _handles.Length; i++)
        {
            var at = HandlePosition((CropHandle)i, r);
            if (Math.Abs(point.X - at.X) <= HandleReach && Math.Abs(point.Y - at.Y) <= HandleReach) return (CropHandle)i;
        }
        return r.Contains(point) ? CropHandle.Move : null;
    }

    private static InputSystemCursorShape CursorFor(CropHandle? handle) => handle switch
    {
        CropHandle.TopLeft or CropHandle.BottomRight => InputSystemCursorShape.SizeNorthwestSoutheast,
        CropHandle.TopRight or CropHandle.BottomLeft => InputSystemCursorShape.SizeNortheastSouthwest,
        CropHandle.Top or CropHandle.Bottom => InputSystemCursorShape.SizeNorthSouth,
        CropHandle.Left or CropHandle.Right => InputSystemCursorShape.SizeWestEast,
        CropHandle.Move => InputSystemCursorShape.SizeAll,
        _ => InputSystemCursorShape.Arrow,
    };

    private void Root_PointerPressed(object sender, PointerRoutedEventArgs e)
    {
        if (_overlay.Visibility != Visibility.Visible) return;
        var point = e.GetCurrentPoint(_stage);
        if (!point.Properties.IsLeftButtonPressed || HandleAt(point.Position) is not CropHandle handle) return;
        _dragHandle = handle;
        _dragStart = point.Position;
        _dragStartRect = _browser.CropRect;
        _root.CapturePointer(e.Pointer);
        e.Handled = true;
    }

    private void Root_PointerMoved(object sender, PointerRoutedEventArgs e)
    {
        if (_overlay.Visibility != Visibility.Visible) return;
        var point = e.GetCurrentPoint(_stage).Position;
        if (_dragHandle is not CropHandle handle)
        {
            _root.Cursor = CursorFor(HandleAt(point));
            return;
        }
        var dx = (point.X - _dragStart.X) / Math.Max(_stage.ActualWidth, 1);
        var dy = (point.Y - _dragStart.Y) / Math.Max(_stage.ActualHeight, 1);
        _browser.CropRect = Crop.Adjust(_dragStartRect, handle, dx, dy);
        e.Handled = true;
    }

    private void Root_PointerReleased(object sender, PointerRoutedEventArgs e)
    {
        if (_dragHandle == null) return;
        _dragHandle = null;
        _root.ReleasePointerCapture(e.Pointer);
        e.Handled = true;
    }

    private async Task LoadImageAsync(FileItem item, int load)
    {
        ImageSource? source = null;
        try
        {
            source = await DecodeAsync(item.Path);
        }
        catch (Exception)
        {
            // Formato que Windows no sabe abrir: la vista previa del sistema.
        }
        if (load != _load) return;
        if (source != null) _image.Source = source;
        else await LoadPreviewAsync(item, load);
    }

    private async Task LoadPreviewAsync(FileItem item, int load)
    {
        var preview = await Thumbnails.LoadAsync(item, 512);
        if (load == _load && preview != null) _image.Source = preview;
    }

    /// <summary>La imagen reducida al tamaño de la pantalla (nunca ampliada) y con la orientación EXIF aplicada.</summary>
    private async Task<ImageSource> DecodeAsync(string path)
    {
        var bounds = AppWindow.Size;
        var maxWidth = Math.Max(bounds.Width, 640);
        var maxHeight = Math.Max(bounds.Height, 480);

        var file = await StorageFile.GetFileFromPathAsync(path);
        using IRandomAccessStream stream = await file.OpenReadAsync();
        var decoder = await BitmapDecoder.CreateAsync(stream);
        var scale = Math.Min(1, Math.Min((double)maxWidth / decoder.OrientedPixelWidth, (double)maxHeight / decoder.OrientedPixelHeight));
        var transform = new BitmapTransform
        {
            // La escala es la misma en los dos ejes: da igual que vaya antes o después de girar.
            ScaledWidth = (uint)Math.Max(1, Math.Round(decoder.PixelWidth * scale)),
            ScaledHeight = (uint)Math.Max(1, Math.Round(decoder.PixelHeight * scale)),
            InterpolationMode = BitmapInterpolationMode.Fant,
        };
        using var bitmap = await decoder.GetSoftwareBitmapAsync(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Premultiplied,
            transform, ExifOrientationMode.RespectExifOrientation, ColorManagementMode.ColorManageToSRgb);
        var source = new SoftwareBitmapSource();
        await source.SetBitmapAsync(bitmap);
        return source;
    }

    /// <summary>El vídeo o el audio se paran al cambiar de archivo o cerrar el visor.</summary>
    private void StopPlayer()
    {
        if (_player.Source == null) return;
        _player.MediaPlayer?.Pause();
        (_player.Source as IDisposable)?.Dispose();
        _player.Source = null;
    }

    /// <summary>Grid que deja cambiar el puntero (en WinUI solo se puede desde una subclase).</summary>
    private sealed class CursorGrid : Grid
    {
        private InputSystemCursorShape _shape = InputSystemCursorShape.Arrow;

        public InputSystemCursorShape Cursor
        {
            set
            {
                if (value == _shape) return;
                _shape = value;
                ProtectedCursor = InputSystemCursor.Create(value);
            }
        }
    }
}
