using System.Diagnostics;
using System.Runtime.InteropServices.WindowsRuntime;
using GrosView.Core;
using Windows.Graphics.Imaging;
using Windows.Storage.Streams;
using Xunit;

namespace GrosView.Tests;

/// <summary>
/// Cada test tiene su carpeta temporal: <c>sub\</c>, <c>a.jpg</c>, <c>b.jpg</c>, <c>c.jpg</c>, y sus propios
/// favoritos y carpeta de papelera. Los borrados van a la Papelera de reciclaje de verdad, así que cada
/// test los deshace antes de acabar. Mismos comportamientos que mac/Tests/GrosViewTests/BrowserTests.swift.
/// </summary>
public sealed class BrowserTests : IDisposable
{
    private readonly string _root;
    private readonly string _folder;
    private readonly string _favoritesStore;
    private readonly Trash _trash;
    private readonly Browser _browser;
    private readonly List<string> _openedExternally = [];

    public BrowserTests()
    {
        _root = Path.Combine(Path.GetTempPath(), "GrosViewTests-" + Guid.NewGuid().ToString("N"));
        _folder = Path.Combine(_root, "carpeta");
        _favoritesStore = Path.Combine(_root, "favoritos.json");
        _trash = new Trash(Path.Combine(_root, "Papelera"));
        Directory.CreateDirectory(Path.Combine(_folder, "sub"));
        foreach (var name in new[] { "a.jpg", "b.jpg", "c.jpg" }) File.WriteAllBytes(Path.Combine(_folder, name), []);
        _browser = new Browser(new Favorites(_favoritesStore), _trash) { OpenExternally = _openedExternally.Add };
        _browser.Open(_folder);
    }

    public void Dispose()
    {
        try
        {
            // Primero los enlaces y uniones, sin entrar en su destino.
            foreach (var link in new DirectoryInfo(_root).EnumerateDirectories("*", SearchOption.AllDirectories)
                         .Where(d => d.LinkTarget != null).ToList())
            {
                link.Delete();
            }
            Directory.Delete(_root, recursive: true);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
        }
    }

    private List<string> Names => _browser.Items.Select(i => i.Name).ToList();
    private string? SelectedName => _browser.SelectedItem?.Name;
    private HashSet<string> SelectedNames => _browser.Items.Where(_browser.IsSelected).Select(i => i.Name).ToHashSet();
    private List<string> FavoriteNames => _browser.Favorites.Paths.Select(p => Path.GetFileName(p)).ToList();
    private bool Exists(string name) => Path.Exists(Path.Combine(_folder, name));
    private static string FolderName(string? path) => Path.GetFileName(path ?? "");

    // 1
    [Fact]
    public void ListsFoldersFirstThenFilesByName()
    {
        Assert.Equal(["sub", "a.jpg", "b.jpg", "c.jpg"], Names);
        Assert.Equal(0, _browser.SelectedIndex);
    }

    // 2
    [Fact]
    public void GridArrowsMoveByItemAndByRow()
    {
        _browser.Columns = 3; // filas: [sub a b] [c]
        _browser.Select(1);
        _browser.Move(Direction.Down);
        Assert.Equal("c.jpg", SelectedName);
        _browser.Move(Direction.Up);
        Assert.Equal("sub", SelectedName);
        _browser.Move(Direction.Left);
        Assert.Equal("sub", SelectedName);
        _browser.Select(2);
        _browser.Move(Direction.Down); // no hay nada bajo b.jpg: cae en el último
        Assert.Equal("c.jpg", SelectedName);
        _browser.Move(Direction.Right);
        Assert.Equal("c.jpg", SelectedName);
    }

    // 3
    [Fact]
    public async Task DeleteSelectsNextAndUndoRestoresFilePositionAndSelection()
    {
        _browser.Select(2);
        await _browser.DeleteSelectedAsync();
        Assert.Equal(["sub", "a.jpg", "c.jpg"], Names);
        Assert.Equal("c.jpg", SelectedName);
        Assert.False(Exists("b.jpg"));

        await _browser.UndoAsync();
        Assert.Equal(["sub", "a.jpg", "b.jpg", "c.jpg"], Names);
        Assert.Equal("b.jpg", SelectedName);
        Assert.True(Exists("b.jpg"));
        Assert.False(_browser.CanUndo);
    }

    [Fact]
    public async Task FilesOnTheirWayToTheTrashDoNotReappearOnRefresh()
    {
        _browser.Select(2);
        // Como la ventana al cerrarse el visor: relee en cuanto se le avisa del borrado.
        var refreshing = false;
        void RefreshOnNotify(object? sender, System.ComponentModel.PropertyChangedEventArgs e)
        {
            if (refreshing) return;
            refreshing = true;
            _browser.Refresh();
            refreshing = false;
        }
        _browser.PropertyChanged += RefreshOnNotify;
        var deleting = _browser.DeleteSelectedAsync();
        _browser.PropertyChanged -= RefreshOnNotify;
        Assert.Equal(["sub", "a.jpg", "c.jpg"], Names);
        // Releer mientras el envío sigue en marcha (p. ej. al volver a la ventana) no lo devuelve.
        _browser.Refresh();
        Assert.Equal(["sub", "a.jpg", "c.jpg"], Names);
        await deleting;
        _browser.Refresh();
        Assert.Equal(["sub", "a.jpg", "c.jpg"], Names);

        await _browser.UndoAsync();
        _browser.Refresh();
        Assert.Equal(["sub", "a.jpg", "b.jpg", "c.jpg"], Names);
    }

    // 4
    [Fact]
    public async Task ViewerStepsOverFilesOnlyAndClosesWhenNoneAreLeft()
    {
        _browser.Select(0);
        _browser.ToggleViewer();
        Assert.False(_browser.IsViewing); // las carpetas no se abren en el visor

        _browser.Select(1);
        _browser.ToggleViewer();
        Assert.True(_browser.IsViewing);
        _browser.Move(Direction.Left);
        Assert.Equal("a.jpg", SelectedName); // no hay archivo antes de a.jpg
        _browser.Move(Direction.Right);
        _browser.Move(Direction.Down);
        Assert.Equal("c.jpg", SelectedName);

        await _browser.DeleteSelectedAsync();
        Assert.Equal("b.jpg", SelectedName);
        await _browser.DeleteSelectedAsync();
        Assert.Equal("a.jpg", SelectedName);
        await _browser.DeleteSelectedAsync();
        Assert.False(_browser.IsViewing);
        Assert.Equal("sub", SelectedName);

        await _browser.UndoAsync();
        await _browser.UndoAsync();
        await _browser.UndoAsync();
        Assert.Equal(["sub", "a.jpg", "b.jpg", "c.jpg"], Names);
        Assert.Equal("c.jpg", SelectedName);
    }

    // 5
    [Fact]
    public async Task FoldersAreNeverDeleted()
    {
        _browser.Select(0);
        await _browser.DeleteSelectedAsync();
        Assert.True(Exists("sub"));
        Assert.False(_browser.CanUndo);
    }

    // 6
    [Fact]
    public async Task UndoFromAnotherFolderGoesBackToTheFilesFolder()
    {
        _browser.Select(1);
        await _browser.DeleteSelectedAsync();
        _browser.Open(Path.Combine(_folder, "sub"));
        await _browser.UndoAsync();
        Assert.True(AppPaths.SamePath(_folder, _browser.Folder));
        Assert.Equal("a.jpg", SelectedName);
    }

    // 7
    [Fact]
    public void EnteringAFolderExpandsItsParentInTheSidebarGoingUpReselectsIt()
    {
        _browser.OpenSelected(); // sub
        Assert.Equal("sub", FolderName(_browser.Folder));
        Assert.True(_browser.IsExpanded(_folder));
        Assert.Equal(["sub"], _browser.Subfolders[_folder].Select(p => Path.GetFileName(p)));

        _browser.GoUp();
        Assert.True(AppPaths.SamePath(_folder, _browser.Folder));
        Assert.Equal("sub", SelectedName);
    }

    // 8
    [Fact]
    public void FavoritesStartWithTheStandardFolders()
    {
        Assert.Equal(Favorites.DefaultFolders, _browser.Favorites.Paths);
        Assert.Equal(6, Favorites.DefaultFolders.Count);
    }

    // 9
    [Fact]
    public void FavoritesAcceptFoldersOnlyOnceEachAndPersist()
    {
        var sub = Path.Combine(_folder, "sub");
        _browser.Favorites.Add(sub, 0);
        _browser.Favorites.Add(sub);
        _browser.Favorites.Add(Path.Combine(_folder, "a.jpg"));
        Assert.Equal("sub", FavoriteNames[0]);
        Assert.Single(FavoriteNames, n => n == "sub");
        Assert.DoesNotContain("a.jpg", FavoriteNames);

        var reloaded = new Favorites(_favoritesStore);
        Assert.Equal(_browser.Favorites.Paths, reloaded.Paths);
    }

    // 10
    [Fact]
    public void FavoritesReorderAndPersist()
    {
        var before = _browser.Favorites.Paths.ToList();
        _browser.Favorites.Move([0], before.Count);
        Assert.Equal(before.Skip(1).Append(before[0]), _browser.Favorites.Paths);
        Assert.Equal(_browser.Favorites.Paths, new Favorites(_favoritesStore).Paths);
    }

    // 11
    [Fact]
    public async Task RemovingAFavoriteKeepsTheFolderOnDiskAndUndoPutsItBackInPlace()
    {
        var sub = Path.Combine(_folder, "sub");
        _browser.Favorites.Add(sub, 1);
        var before = _browser.Favorites.Paths.ToList();

        _browser.RemoveFavorite(sub);
        Assert.False(_browser.Favorites.Contains(sub));
        Assert.True(Exists("sub"));

        await _browser.UndoAsync();
        Assert.Equal(before, _browser.Favorites.Paths);
    }

    // 12
    [Fact]
    public async Task UndoRevertsFileDeletionsAndFavoriteRemovalsInReverseOrder()
    {
        var sub = Path.Combine(_folder, "sub");
        _browser.Favorites.Add(sub);
        _browser.Select(1);
        await _browser.DeleteSelectedAsync(); // a.jpg
        _browser.RemoveFavorite(sub);

        await _browser.UndoAsync();
        Assert.True(_browser.Favorites.Contains(sub));
        Assert.False(Exists("a.jpg"));
        await _browser.UndoAsync();
        Assert.True(Exists("a.jpg"));
        Assert.False(_browser.CanUndo);
    }

    // 13
    [Fact]
    public void AddToFavoritesTakesTheSelectedGridFolderElseTheCurrentFolder()
    {
        _browser.Select(0); // sub
        _browser.AddSelectionToFavorites(sidebarFocused: false);
        Assert.Equal("sub", FavoriteNames[^1]);

        _browser.Select(1); // a.jpg: se usa la carpeta que se está viendo
        _browser.AddSelectionToFavorites(sidebarFocused: false);
        Assert.Equal("carpeta", FavoriteNames[^1]);
    }

    // 14
    [Fact]
    public void ALinkToAFolderListsAsAFolderAndOpensItsTarget()
    {
        // Una unión (como un enlace simbólico, sin pedir permisos) y un acceso directo .lnk.
        Run("cmd.exe", $"/c mklink /J \"{Path.Combine(_folder, "link")}\" \"{Path.Combine(_folder, "sub")}\"");
        Native.CreateShortcut(Path.Combine(_folder, "acceso.lnk"), Path.Combine(_folder, "sub"));
        _browser.Open(_folder);
        Assert.Equal(["acceso.lnk", "link", "sub", "a.jpg", "b.jpg", "c.jpg"], Names);
        Assert.True(_browser.Items[0].IsFolder && _browser.Items[0].IsLink);
        Assert.True(_browser.Items[1].IsFolder && _browser.Items[1].IsLink);

        _browser.Select(1);
        _browser.OpenSelected();
        Assert.Equal("sub", FolderName(_browser.Folder));

        _browser.Open(_folder);
        _browser.Select(0);
        _browser.OpenSelected();
        Assert.Equal("sub", FolderName(_browser.Folder));
    }

    // 15
    [Fact]
    public void CloudStorageFoldersShowTheProviderName()
    {
        var home = AppPaths.Home;
        Assert.Equal("OneDrive", Locations.Name(Path.Combine(home, "OneDrive - Contoso")));
        Assert.Equal("Dropbox", Locations.Name(Path.Combine(home, "Dropbox")));
        Assert.Equal("Google Drive", Locations.Name(Path.Combine(home, "Google Drive")));
        Assert.Equal("iCloud Drive", Locations.Name(Path.Combine(home, "iCloudDrive")));
        Assert.Equal(LocationKind.Cloud, Locations.Kind(Path.Combine(home, "Dropbox")));
        Assert.Equal(LocationKind.Folder, Locations.Kind(Path.Combine(_folder, "Dropbox")));
    }

    // 16
    [Fact]
    public void ControlClickAddsAndRemovesPlainClickSelectsOne()
    {
        _browser.Click(1);
        _browser.Click(3, control: true);
        Assert.Equal(["a.jpg", "c.jpg"], SelectedNames);
        _browser.Click(3, control: true); // clic en uno seleccionado lo quita
        Assert.Equal(["a.jpg"], SelectedNames);
        _browser.Click(2);
        Assert.Equal(["b.jpg"], SelectedNames);
    }

    // 17
    [Fact]
    public void MultiSelectModeTogglesWithoutControl()
    {
        _browser.MultiSelectMode = true;
        _browser.Click(1);
        _browser.Click(2);
        Assert.Equal(["sub", "a.jpg", "b.jpg"], SelectedNames);
        _browser.Click(1);
        Assert.Equal(["sub", "b.jpg"], SelectedNames);
        Assert.True(_browser.SelectedItem is null || _browser.IsSelected(_browser.SelectedItem)); // el foco siempre está seleccionado
    }

    // 18
    [Fact]
    public void ShiftSelectsARangeFromTheAnchor()
    {
        _browser.Click(1);
        _browser.Click(3, shift: true);
        Assert.Equal(["a.jpg", "b.jpg", "c.jpg"], SelectedNames);
        _browser.Click(0, shift: true); // rango desde la misma ancla, hacia el otro lado
        Assert.Equal(["sub", "a.jpg"], SelectedNames);
    }

    // 19
    [Fact]
    public void ShiftArrowsExtendPlainArrowsCollapse()
    {
        _browser.Columns = 4;
        _browser.Select(1);
        _browser.Move(Direction.Right, extending: true);
        _browser.Move(Direction.Right, extending: true);
        Assert.Equal(["a.jpg", "b.jpg", "c.jpg"], SelectedNames);
        _browser.Move(Direction.Left);
        Assert.Equal(["b.jpg"], SelectedNames);
    }

    // 20
    [Fact]
    public void SelectAllClearAndRubberBandSelection()
    {
        _browser.SelectAll();
        Assert.Equal(4, _browser.Selection.Count);
        _browser.ClearSelection();
        Assert.True(_browser.Selection.Count == 0 && _browser.SelectedItem == null);
        _browser.SetSelection([_browser.Items[2].Id, @"C:\no\esta\aqui"]); // b.jpg y un id de otra carpeta
        Assert.Equal(["b.jpg"], SelectedNames);
        Assert.Single(_browser.Selection);
        Assert.Equal("b.jpg", _browser.SelectedItem?.Name);
    }

    // 21
    [Fact]
    public async Task DeletingASelectionTrashesItsFilesOnlyOneUndoRestoresThemAll()
    {
        _browser.SelectAll(); // incluye la carpeta "sub", que nunca se borra
        await _browser.DeleteSelectedAsync();
        Assert.Equal(["sub"], Names);
        Assert.True(Exists("sub") && !Exists("a.jpg") && !Exists("c.jpg"));

        await _browser.UndoAsync();
        Assert.Equal(["sub", "a.jpg", "b.jpg", "c.jpg"], Names);
        Assert.Equal(["a.jpg", "b.jpg", "c.jpg"], SelectedNames);
        Assert.True(Exists("a.jpg") && Exists("b.jpg") && Exists("c.jpg"));
        Assert.False(_browser.CanUndo);
    }

    // 22
    [Fact]
    public void OpeningTheViewerNarrowsTheSelectionToTheFocusedFile()
    {
        _browser.Click(1);
        _browser.Click(2, control: true);
        _browser.ToggleViewer();
        Assert.True(_browser.IsViewing);
        Assert.Equal(["b.jpg"], SelectedNames);
    }

    // 23
    [Fact]
    public void RefreshPicksUpEditsAndRemovalsMadeElsewhereKeepingTheSelection()
    {
        _browser.Click(2); // b.jpg
        _browser.Click(3, control: true); // c.jpg
        var before = _browser.Items.First(i => i.Name == "b.jpg").Modified!.Value;

        // Otra app edita b.jpg y borra c.jpg.
        var b = Path.Combine(_folder, "b.jpg");
        File.WriteAllText(b, "editada");
        File.SetLastWriteTimeUtc(b, before.AddSeconds(60));
        File.Delete(Path.Combine(_folder, "c.jpg"));

        _browser.Refresh();
        Assert.Equal(["sub", "a.jpg", "b.jpg"], Names);
        Assert.Equal(["b.jpg"], SelectedNames);
        Assert.True(_browser.Items.First(i => i.Name == "b.jpg").Modified > before);
    }

    // 24
    [Fact]
    public void CropFrameStaysInsideTheImageAndAboveTheMinimumSize()
    {
        static void Close(CropRect expected, CropRect actual)
        {
            Assert.True(Math.Abs(expected.X - actual.X) < 1e-9 && Math.Abs(expected.Y - actual.Y) < 1e-9
                && Math.Abs(expected.Width - actual.Width) < 1e-9 && Math.Abs(expected.Height - actual.Height) < 1e-9,
                $"esperado {expected}, obtenido {actual}");
        }
        var rect = new CropRect(0.2, 0.2, 0.5, 0.5);
        Close(new CropRect(0, 0, 0.7, 0.7), Crop.Adjust(rect, CropHandle.TopLeft, -1, -1));
        Assert.True(Math.Abs(Crop.Adjust(rect, CropHandle.Right, -1, 0).Width - Crop.MinimumSize) < 1e-9);
        Close(new CropRect(0.5, 0.5, 0.5, 0.5), Crop.Adjust(rect, CropHandle.Move, 1, 1));
        // Un tirador de lado mueve solo ese borde.
        Close(new CropRect(0.2, 0.2, 0.5, 0.6), Crop.Adjust(rect, CropHandle.Bottom, 0.3, 0.1));
    }

    // 25
    [Fact]
    public async Task CroppingOverwritesTheImageAndUndoRestoresTheOriginal()
    {
        var path = await WriteImageAsync("photo.png", 40, 20, BitmapEncoder.PngEncoderId);
        _browser.Open(_folder);
        _browser.Select(_browser.Items.ToList().FindIndex(i => i.Name == "photo.png"));
        Assert.True(_browser.StartCrop());
        Assert.True(_browser.IsViewing && _browser.IsCropping);

        _browser.CropRect = new CropRect(0.5, 0, 0.5, 1); // la mitad azul
        await _browser.ApplyCropAsync();
        Assert.False(_browser.IsCropping);
        Assert.Null(_browser.ErrorMessage);
        var cropped = await InspectAsync(path);
        Assert.True(cropped.Width == 20 && cropped.Height == 20 && cropped.SampleIsBlue, cropped.ToString());

        await _browser.UndoAsync();
        var restored = await InspectAsync(path, sampleX: 0.25); // cuarto rojo, fuera del recorte
        Assert.True(restored.Width == 40 && restored.Height == 20 && !restored.SampleIsBlue, restored.ToString());
    }

    // 26
    [Fact]
    public async Task CroppingARotatedPhotoWorksOnWhatIsShownAndStoresItUpright()
    {
        // Guardada 40x20 con orientación EXIF 6: se ve girada un cuarto, 20 de ancho por 40 de alto.
        var path = await WriteImageAsync("turned.jpg", 40, 20, BitmapEncoder.JpegEncoderId, orientation: 6);
        Assert.Equal(6, (await InspectAsync(path)).Orientation);
        _browser.Open(_folder);
        _browser.Select(_browser.Items.ToList().FindIndex(i => i.Name == "turned.jpg"));
        Assert.True(_browser.StartCrop());
        _browser.CropRect = new CropRect(0, 0, 1, 0.5); // mitad de arriba de lo que se ve
        await _browser.ApplyCropAsync();
        Assert.Null(_browser.ErrorMessage);

        var cropped = await InspectAsync(path);
        Assert.True(cropped.Width == 20 && cropped.Height == 20, cropped.ToString());
        Assert.Equal(1, cropped.Orientation);
        await _browser.UndoAsync();
        Assert.Equal(6, (await InspectAsync(path)).Orientation);
    }

    // 27
    [Fact]
    public void OnlyImagesThatCanBeWrittenBackCanBeCropped()
    {
        Assert.True(Crop.CanCrop(@"C:\x\photo.jpg"));
        Assert.True(Crop.CanCrop(@"C:\x\photo.png"));
        Assert.False(Crop.CanCrop(@"C:\x\clip.mp4"));
        Assert.False(Crop.CanCrop(@"C:\x\notes.txt"));
        Assert.False(Crop.CanCrop(@"C:\x\raw.cr2"));
        _browser.Select(0); // la carpeta "sub"
        Assert.False(_browser.StartCrop());
    }

    // 28
    [Fact]
    public async Task OpeningAnImageStartsTheCropToolInsteadOfAnotherApp()
    {
        await WriteImageAsync("photo.png", 40, 20, BitmapEncoder.PngEncoderId);
        File.WriteAllText(Path.Combine(_folder, "notas.txt"), "hola");
        _browser.Open(_folder);
        _browser.OpenItem(_browser.Items.ToList().FindIndex(i => i.Name == "photo.png"));
        Assert.True(_browser.IsViewing && _browser.IsCropping);
        Assert.Equal("photo.png", _browser.SelectedItem?.Name);
        Assert.Empty(_openedExternally);
        _browser.CancelCrop();

        _browser.OpenItem(_browser.Items.ToList().FindIndex(i => i.Name == "notas.txt"));
        Assert.Equal("notas.txt", Path.GetFileName(Assert.Single(_openedExternally)));
    }

    // 29
    [Fact]
    public async Task RapidDeletesAreAllTrashedInOrderNoneDropped()
    {
        _browser.Select(1); // a.jpg
        // Tres pulsaciones seguidas, sin esperar a que termine el envío anterior.
        var presses = Enumerable.Range(0, 3).Select(_ => _browser.DeleteSelectedAsync()).ToList();
        await Task.WhenAll(presses);
        Assert.Equal(["sub"], Names);
        Assert.True(!Exists("a.jpg") && !Exists("b.jpg") && !Exists("c.jpg"));

        await _browser.UndoAsync();
        Assert.Equal(["sub", "c.jpg"], Names); // deshacer devuelve el último borrado
        await _browser.UndoAsync();
        await _browser.UndoAsync();
        Assert.Equal(["sub", "a.jpg", "b.jpg", "c.jpg"], Names);
    }

    // 30
    [Fact]
    public async Task UndoRightAfterADeleteWaitsForTheMoveAndRevertsIt()
    {
        _browser.Select(2); // b.jpg
        var delete = _browser.DeleteSelectedAsync();
        var undo = _browser.UndoAsync();
        await delete;
        await undo;
        Assert.True(Exists("b.jpg"));
        Assert.Equal(["sub", "a.jpg", "b.jpg", "c.jpg"], Names);
    }

    // 31
    [Fact]
    public void MovingIntoTheTrashFolderDirectlyPicksAFreeName()
    {
        var file = Path.Combine(_folder, "a.jpg");
        var first = _trash.MoveIntoTrashFolder(file);
        File.WriteAllBytes(file, []); // otro archivo con el mismo nombre
        var second = _trash.MoveIntoTrashFolder(file);
        Assert.Equal("a.jpg", Path.GetFileName(first));
        Assert.Equal("a 2.jpg", Path.GetFileName(second));
        Assert.False(Exists("a.jpg"));
        Assert.True(File.Exists(first) && File.Exists(second));
    }

    // 32
    [Fact]
    public void TheSidebarHighlightsOneRowForAFolderShownTwice()
    {
        string[] favorites = [@"D:\Compartido\Fotos", @"D:\Compartido\Fotos\Viaje"];
        string[] places = [@"C:\", @"D:\", @"C:\Users\yo\Dropbox"];
        var fotosTree = new SidebarRowId(SidebarSection.Favorites, @"D:\Compartido\Fotos", @"D:\Compartido\Fotos");

        // Abierta desde fuera: gana su propio favorito frente a su fila dentro de "Fotos".
        Assert.Equal(new SidebarRowId(SidebarSection.Favorites, @"D:\Compartido\Fotos\Viaje", @"D:\Compartido\Fotos\Viaje"),
            SidebarRowId.Row(@"D:\Compartido\Fotos\Viaje", fotosTree, favorites, places));
        // La fila en la que se hizo clic sigue resaltada.
        var clicked = new SidebarRowId(SidebarSection.Favorites, @"D:\Compartido\Fotos", @"D:\Compartido\Fotos\Viaje");
        Assert.Equal(clicked, SidebarRowId.Row(@"D:\Compartido\Fotos\Viaje", clicked, favorites, places));
        // Entrar en una subcarpeta se queda en el árbol actual.
        Assert.Equal(new SidebarRowId(SidebarSection.Favorites, @"D:\Compartido\Fotos", @"D:\Compartido\Fotos\Otra"),
            SidebarRowId.Row(@"D:\Compartido\Fotos\Otra", fotosTree, favorites, places));
        // Fuera de todos los favoritos: la ubicación más específica.
        Assert.Equal(@"C:\Users\yo\Dropbox", SidebarRowId.Row(@"C:\Users\yo\Dropbox\Fotos", null, favorites, places)?.Root);
        Assert.Equal(SidebarSection.Places, SidebarRowId.Row(@"D:\Otra", null, favorites, places)?.Section);
    }

    // 33
    [Fact]
    public void CopyIntoTheTrashKeepsTheContentAndRemovesTheOriginal()
    {
        var file = Path.Combine(_folder, "b.jpg");
        File.WriteAllText(file, "photo");
        var trashed = _trash.CopyIntoTrashFolder(file);
        Assert.False(Exists("b.jpg"));
        Assert.Equal("photo", File.ReadAllText(trashed));
    }

    // Extra de Windows: en un disco fijo se usa la Papelera de reciclaje, y deshacer la deja limpia.
    [Fact]
    public void OnAFixedDriveFilesGoToTheRecycleBinAndComeBack()
    {
        var file = Path.Combine(_folder, "c.jpg");
        File.WriteAllText(file, "photo");
        var trashed = _trash.MoveToTrash(file);
        Assert.Contains(@"\$Recycle.Bin\", trashed, StringComparison.OrdinalIgnoreCase);
        Assert.False(Exists("c.jpg"));
        var info = Path.Combine(Path.GetDirectoryName(trashed)!, "$I" + Path.GetFileName(trashed)[2..]);
        Assert.True(File.Exists(info));

        Trash.PutBack(trashed, file);
        Assert.Equal("photo", File.ReadAllText(file));
        Assert.False(File.Exists(trashed) || File.Exists(info));
    }

    // Ayudas

    private static void Run(string file, string arguments)
    {
        using var process = Process.Start(new ProcessStartInfo(file, arguments) { CreateNoWindow = true, UseShellExecute = false })!;
        process.WaitForExit();
        Assert.Equal(0, process.ExitCode);
    }

    /// <summary>Mitad izquierda roja y derecha azul, guardada con la orientación EXIF indicada.</summary>
    private async Task<string> WriteImageAsync(string name, int width, int height, Guid encoderId, ushort orientation = 1)
    {
        var pixels = new byte[width * height * 4]; // BGRA
        for (var y = 0; y < height; y++)
        {
            for (var x = 0; x < width; x++)
            {
                var offset = (y * width + x) * 4;
                var blue = x >= width / 2;
                pixels[offset] = blue ? (byte)255 : (byte)0;
                pixels[offset + 2] = blue ? (byte)0 : (byte)255;
                pixels[offset + 3] = 255;
            }
        }
        using var stream = new InMemoryRandomAccessStream();
        var encoder = await BitmapEncoder.CreateAsync(encoderId, stream);
        encoder.SetPixelData(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Ignore, (uint)width, (uint)height, 96, 96, pixels);
        if (orientation != 1)
        {
            await encoder.BitmapProperties.SetPropertiesAsync(
            [
                new KeyValuePair<string, BitmapTypedValue>("System.Photo.Orientation", new BitmapTypedValue(orientation, Windows.Foundation.PropertyType.UInt16)),
            ]);
        }
        await encoder.FlushAsync();
        var data = new byte[stream.Size];
        stream.Seek(0);
        await stream.ReadAsync(data.AsBuffer(), (uint)data.Length, InputStreamOptions.None);
        var path = Path.Combine(_folder, name);
        await File.WriteAllBytesAsync(path, data);
        return path;
    }

    private sealed record Inspection(uint Width, uint Height, ushort Orientation, bool SampleIsBlue);

    /// <summary>Tamaño guardado, orientación EXIF y si el píxel en <paramref name="sampleX"/> (fila central) es azul.</summary>
    private static async Task<Inspection> InspectAsync(string path, double sampleX = 0.5)
    {
        var bytes = await File.ReadAllBytesAsync(path);
        using var stream = new InMemoryRandomAccessStream();
        await stream.WriteAsync(bytes.AsBuffer());
        stream.Seek(0);
        var decoder = await BitmapDecoder.CreateAsync(stream);
        var orientation = await Crop.OrientationAsync(decoder);
        var data = await decoder.GetPixelDataAsync(
            BitmapPixelFormat.Bgra8, BitmapAlphaMode.Ignore, new BitmapTransform(),
            ExifOrientationMode.IgnoreExifOrientation, ColorManagementMode.DoNotColorManage);
        var pixels = data.DetachPixelData();
        var x = Math.Min((int)(decoder.PixelWidth * sampleX), (int)decoder.PixelWidth - 1);
        var y = (int)decoder.PixelHeight / 2;
        var offset = (y * (int)decoder.PixelWidth + x) * 4;
        var isBlue = pixels[offset] > 200 && pixels[offset + 2] < 50;
        return new Inspection(decoder.PixelWidth, decoder.PixelHeight, orientation, isBlue);
    }
}
