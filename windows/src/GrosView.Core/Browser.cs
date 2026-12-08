using System.Diagnostics;
using CommunityToolkit.Mvvm.ComponentModel;

namespace GrosView.Core;

public enum Direction { Left, Right, Up, Down }

/// <summary>
/// Estado de la ventana: carpeta actual, sus elementos, selección, visor, favoritos e historial de
/// deshacer. No conoce la interfaz. Cualquier cambio avisa con PropertyChanged (nombre vacío = todo).
/// </summary>
public sealed class Browser : ObservableObject
{
    private sealed record TrashedFile(string Original, string Trashed, int Index);

    /// <summary>Cambios que se pueden deshacer, el más reciente al final. Ctrl+Z los revierte en orden inverso.</summary>
    private abstract record Change;

    /// <summary>Una pulsación de Supr: un deshacer devuelve todos sus archivos.</summary>
    private sealed record TrashedChange(IReadOnlyList<TrashedFile> Files) : Change;

    private sealed record UnfavoritedChange(string Path, int Index) : Change;

    /// <summary>La imagen se sobrescribió con un recorte; <c>Backup</c> guarda el original.</summary>
    private sealed record CroppedChange(string Path, string Backup) : Change;

    private static readonly StringComparer PathComparer = StringComparer.OrdinalIgnoreCase;

    private readonly Trash _trash;
    private List<FileItem> _items = [];
    private HashSet<string> _selection = new(PathComparer);
    private int? _anchorIndex;
    private readonly HashSet<string> _expanded = new(PathComparer);
    private readonly Dictionary<string, IReadOnlyList<string>> _subfolders = new(PathComparer);
    private readonly List<Change> _history = [];
    /// <summary>Los envíos a la papelera van uno tras otro en segundo plano; cada uno espera a este.</summary>
    private Task? _trashQueue;
    private int _pendingTrashes;
    /// <summary>Archivos que van camino de la papelera: no deben reaparecer si se relee la carpeta.</summary>
    private readonly HashSet<string> _sending = new(PathComparer);
    private bool _multiSelectMode;
    private int _columns = 1;
    private CropRect _cropRect = Crop.Full;
    private string? _errorMessage;

    public Browser(Favorites? favorites = null, Trash? trash = null)
    {
        Favorites = favorites ?? new Favorites();
        _trash = trash ?? new Trash();
    }

    public Favorites Favorites { get; }

    /// <summary>Abre un archivo con su app predeterminada. Sustituible en los tests.</summary>
    public Action<string> OpenExternally { get; set; } =
        path => Process.Start(new ProcessStartInfo(path) { UseShellExecute = true });

    public string? Folder { get; private set; }
    public IReadOnlyList<FileItem> Items => _items;

    /// <summary>Elementos seleccionados, por id (ruta).</summary>
    public IReadOnlySet<string> Selection => _selection;

    /// <summary>
    /// Elemento enfocado: de él parten las flechas, lo muestra el visor y lo abre Intro.
    /// Siempre es uno de los seleccionados, o null si no hay selección.
    /// </summary>
    public int? SelectedIndex { get; private set; }

    public FileItem? SelectedItem =>
        SelectedIndex is int i && i >= 0 && i < _items.Count ? _items[i] : null;

    /// <summary>Botón "Multiselección": cada clic añade o quita, como con Ctrl.</summary>
    public bool MultiSelectMode
    {
        get => _multiSelectMode;
        set => SetProperty(ref _multiSelectMode, value);
    }

    public bool IsViewing { get; private set; }

    /// <summary>Modo recorte en el visor, editando <see cref="CropRect"/>.</summary>
    public bool IsCropping { get; private set; }

    public CropRect CropRect
    {
        get => _cropRect;
        set => SetProperty(ref _cropRect, value);
    }

    /// <summary>Columnas que muestra ahora el mosaico; arriba y abajo saltan esta cantidad.</summary>
    public int Columns
    {
        get => _columns;
        set => _columns = Math.Max(1, value);
    }

    public string? ErrorMessage
    {
        get => _errorMessage;
        set => SetProperty(ref _errorMessage, value);
    }

    public IReadOnlyDictionary<string, IReadOnlyList<string>> Subfolders => _subfolders;

    public bool CanUndo
    {
        get
        {
            lock (_history) return _history.Count > 0 || Volatile.Read(ref _pendingTrashes) > 0;
        }
    }

    // Navegación

    public void Open(string folder)
    {
        try
        {
            _items = WithoutSending(Contents(folder));
        }
        catch (Exception e)
        {
            Fail(e);
            return;
        }
        Folder = AppPaths.Normalize(folder);
        IsViewing = false;
        IsCropping = false;
        if (_items.Count == 0) ClearSelectionCore(); else SelectCore(0);
        Notify();
    }

    /// <summary>
    /// Relee la carpeta para recoger cambios hechos en otras apps (una imagen editada, archivos
    /// añadidos o quitados), conservando la selección en los elementos que siguen ahí.
    /// </summary>
    public void Refresh()
    {
        if (Folder == null) return;
        List<FileItem> fresh;
        try { fresh = WithoutSending(Contents(Folder)); }
        catch (Exception) { return; }
        if (fresh.SequenceEqual(_items)) return;

        var focusedId = SelectedItem?.Id;
        _items = fresh;
        _selection.IntersectWith(fresh.Select(i => i.Id));
        var focused = fresh.FindIndex(i => PathComparer.Equals(i.Id, focusedId));
        SelectedIndex = focused >= 0 ? focused : FirstSelectedIndex();
        _anchorIndex = SelectedIndex;
        if (SelectedItem == null) IsViewing = false;
        Notify();
    }

    /// <summary>Abre una subcarpeta de la actual y la deja a la vista en el sidebar.</summary>
    public void Enter(string child)
    {
        if (Folder != null) SetExpanded(Folder, true);
        Open(child);
    }

    public void GoUp()
    {
        if (Folder == null || AppPaths.Parent(Folder) is not string parent) return;
        var previous = Folder;
        Open(parent);
        var index = _items.FindIndex(i => AppPaths.SamePath(i.Id, previous));
        if (index >= 0) Select(index);
    }

    public void OpenSelected()
    {
        if (SelectedIndex is int index) OpenItem(index);
    }

    /// <summary>
    /// Doble clic o Intro: las carpetas se abren en el mosaico, las imágenes que se pueden recortar
    /// en la herramienta de recorte y el resto de archivos en su app predeterminada.
    /// </summary>
    public void OpenItem(int index)
    {
        if (index < 0 || index >= _items.Count) return;
        var item = _items[index];
        if (item.IsFolder)
        {
            Enter(item.Target);
        }
        else if (Crop.CanCrop(item.Path))
        {
            Select(index);
            StartCrop();
        }
        else
        {
            try { OpenExternally(item.Path); }
            catch (Exception e) { Fail(e); }
        }
    }

    /// <summary>
    /// En el mosaico recorre todos los elementos; con Shift amplía la selección.
    /// En el visor pasa de un archivo a otro, saltando carpetas.
    /// </summary>
    public void Move(Direction direction, bool extending = false)
    {
        if (_items.Count == 0) return;
        if (SelectedIndex is not int i)
        {
            Select(0);
            return;
        }
        if (IsViewing)
        {
            var forward = direction is Direction.Right or Direction.Down;
            if (FileIndex(forward ? i + 1 : i - 1, forward) is int next) Select(next);
            return;
        }
        int? target = direction switch
        {
            Direction.Left => Math.Max(i - 1, 0),
            Direction.Right => Math.Min(i + 1, _items.Count - 1),
            Direction.Up => i - Columns >= 0 ? i - Columns : null,
            _ => i + Columns < _items.Count ? i + Columns
                // La última fila es más corta que esta columna: cae en el último, como el Explorador.
                : i / Columns < (_items.Count - 1) / Columns ? _items.Count - 1
                : null,
        };
        if (target is not int t) return;
        if (extending) ExtendSelection(t); else SelectCore(t);
        Notify();
    }

    // Selección

    public bool IsSelected(FileItem item) => _selection.Contains(item.Id);

    /// <summary>Selecciona solo este elemento.</summary>
    public void Select(int index)
    {
        if (SelectCore(index)) Notify();
    }

    /// <summary>Clic: Shift selecciona un rango; Ctrl (o el modo multiselección) añade o quita uno.</summary>
    public void Click(int index, bool control = false, bool shift = false)
    {
        if (index < 0 || index >= _items.Count) return;
        if (shift) ExtendSelection(index);
        else if (control || MultiSelectMode) Toggle(index);
        else SelectCore(index);
        Notify();
    }

    public void SelectAll()
    {
        _selection = new HashSet<string>(_items.Select(i => i.Id), PathComparer);
        if (SelectedIndex == null && _items.Count > 0)
        {
            SelectedIndex = 0;
            _anchorIndex = 0;
        }
        Notify();
    }

    public void ClearSelection()
    {
        ClearSelectionCore();
        Notify();
    }

    /// <summary>
    /// Sustituye la selección (marco de selección, deshacer). El foco se queda si sigue seleccionado;
    /// si no, pasa al primero.
    /// </summary>
    public void SetSelection(IEnumerable<string> ids)
    {
        var wanted = new HashSet<string>(ids, PathComparer);
        _selection = new HashSet<string>(_items.Select(i => i.Id).Where(wanted.Contains), PathComparer);
        if (SelectedItem is not { } focused || !wanted.Contains(focused.Id))
        {
            SelectedIndex = FirstSelectedIndex();
            _anchorIndex = SelectedIndex;
        }
        Notify();
    }

    private bool SelectCore(int index)
    {
        if (index < 0 || index >= _items.Count) return false;
        _selection = new HashSet<string>(PathComparer) { _items[index].Id };
        SelectedIndex = index;
        _anchorIndex = index;
        return true;
    }

    private void ClearSelectionCore()
    {
        _selection = new HashSet<string>(PathComparer);
        SelectedIndex = null;
        _anchorIndex = null;
    }

    private void Toggle(int index)
    {
        var id = _items[index].Id;
        _anchorIndex = index;
        if (_selection.Add(id))
        {
            SelectedIndex = index;
        }
        else
        {
            _selection.Remove(id);
            if (SelectedIndex == index) SelectedIndex = FirstSelectedIndex();
        }
    }

    /// <summary>Selecciona todo lo que hay entre el ancla e <paramref name="index"/>.</summary>
    private void ExtendSelection(int index)
    {
        var anchor = _anchorIndex ?? SelectedIndex ?? index;
        var (from, to) = (Math.Min(anchor, index), Math.Max(anchor, index));
        _selection = new HashSet<string>(_items.Skip(from).Take(to - from + 1).Select(i => i.Id), PathComparer);
        SelectedIndex = index;
        _anchorIndex = anchor;
    }

    private int? FirstSelectedIndex()
    {
        var index = _items.FindIndex(i => _selection.Contains(i.Id));
        return index >= 0 ? index : null;
    }

    // Visor

    /// <summary>Abre a pantalla completa el archivo enfocado; la selección se queda solo en él.</summary>
    public void ToggleViewer()
    {
        if (IsViewing)
        {
            CloseViewer();
        }
        else if (SelectedIndex is int index && !_items[index].IsFolder)
        {
            SelectCore(index);
            IsViewing = true;
            Notify();
        }
    }

    public void CloseViewer()
    {
        IsViewing = false;
        IsCropping = false;
        Notify();
    }

    // Recorte

    /// <summary>
    /// Abre la imagen enfocada en el visor con el marco de recorte. False si no es una imagen que la
    /// app pueda volver a escribir.
    /// </summary>
    public bool StartCrop()
    {
        if (SelectedIndex is not int index || !Crop.CanCrop(_items[index].Path)) return false;
        SelectCore(index);
        CropRect = Crop.Full;
        IsViewing = true;
        IsCropping = true;
        Notify();
        return true;
    }

    public void CancelCrop()
    {
        IsCropping = false;
        Notify();
    }

    /// <summary>Sobrescribe la imagen con el recorte. Guarda una copia del original para que Ctrl+Z la devuelva.</summary>
    public async Task ApplyCropAsync()
    {
        if (!IsCropping || SelectedItem is not { } item) return;
        var rect = CropRect;
        IsCropping = false;
        Notify();
        if (rect == Crop.Full) return;
        try
        {
            var backup = Backup(item.Path);
            await Crop.ApplyAsync(rect, item.Path);
            lock (_history) _history.Add(new CroppedChange(item.Path, backup));
        }
        catch (Exception e)
        {
            Fail(e);
            return;
        }
        Refresh();
    }

    private static string Backup(string path)
    {
        var folder = Path.Combine(Path.GetTempPath(), "GrosView-undo", Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(folder);
        var copy = Path.Combine(folder, Path.GetFileName(path));
        File.Copy(path, copy);
        return copy;
    }

    private void Uncrop(string path, string backup)
    {
        try
        {
            File.Move(backup, path, overwrite: true);
            // Su carpeta temporal queda vacía; Directory.Delete sin recursive no borra nada que tenga dentro.
            try { Directory.Delete(Path.GetDirectoryName(backup)!); } catch (IOException) { } catch (UnauthorizedAccessException) { }
        }
        catch (Exception e)
        {
            Fail(e);
            return;
        }
        var parent = AppPaths.Parent(path)!;
        if (AppPaths.SamePath(parent, Folder)) Refresh(); else Open(parent);
        var index = _items.FindIndex(i => AppPaths.SamePath(i.Id, path));
        if (index >= 0) Select(index);
    }

    // Borrar y deshacer

    /// <summary>
    /// Manda a la papelera los archivos seleccionados; en el visor, solo el mostrado. Las carpetas nunca
    /// se borran. La vista avanza al momento y los envíos van en cola en segundo plano, así que se puede
    /// borrar tan rápido como se pulse.
    /// </summary>
    public async Task DeleteSelectedAsync()
    {
        var targets = _items
            .Select((item, index) => (Index: index, Item: item))
            .Where(t => !t.Item.IsFolder && (IsViewing ? t.Index == SelectedIndex : _selection.Contains(t.Item.Id)))
            .ToList();
        if (targets.Count == 0) return;
        var firstIndex = targets[0].Index;

        var removed = new HashSet<string>(targets.Select(t => t.Item.Id), PathComparer);
        // Antes de avisar: al cerrarse el visor la ventana vuelve a activarse y relee la carpeta.
        lock (_sending) _sending.UnionWith(removed);
        _items = _items.Where(i => !removed.Contains(i.Id)).ToList();
        _selection.ExceptWith(removed);
        // Todo lo anterior a firstIndex sigue ahí, así que vale como punto de partida en los dos sentidos.
        if (IsViewing && (FileIndex(firstIndex, true) ?? FileIndex(firstIndex - 1, false)) is int next)
        {
            SelectCore(next);
        }
        else
        {
            IsViewing = false;
            if (_items.Count == 0) ClearSelectionCore(); else SelectCore(Math.Min(firstIndex, _items.Count - 1));
        }
        Notify();

        Interlocked.Increment(ref _pendingTrashes);
        var job = RunTrashJob(_trashQueue, targets);
        _trashQueue = job;
        await job;
    }

    private async Task RunTrashJob(Task? previous, List<(int Index, FileItem Item)> targets)
    {
        try
        {
            if (previous != null) await previous;
            await MoveToTrashAsync(targets);
        }
        finally
        {
            Interlocked.Decrement(ref _pendingTrashes);
        }
    }

    private async Task MoveToTrashAsync(List<(int Index, FileItem Item)> targets)
    {
        var trashed = new List<TrashedFile>();
        Exception? firstError = null;
        foreach (var (index, item) in targets)
        {
            try
            {
                var location = await Task.Run(() => _trash.MoveToTrash(item.Path));
                trashed.Add(new TrashedFile(item.Path, location, index));
            }
            catch (Exception e)
            {
                firstError ??= e;
            }
            finally
            {
                lock (_sending) _sending.Remove(item.Path);
            }
        }
        if (trashed.Count > 0)
        {
            lock (_history) _history.Add(new TrashedChange(trashed));
        }
        if (firstError != null)
        {
            // Lo que no se pudo mover sigue en el disco: vuelve a mostrarse.
            Refresh();
            Fail(firstError);
        }
        Notify();
    }

    /// <summary>
    /// Revierte el último borrado (todos sus archivos), favorito quitado o recorte. Espera a los envíos a
    /// la papelera que sigan en marcha, así que siempre deshace lo último que se hizo.
    /// </summary>
    public async Task UndoAsync()
    {
        if (_trashQueue is { } queue) await queue;
        if (IsCropping) return;
        Change last;
        lock (_history)
        {
            if (_history.Count == 0) return;
            last = _history[^1];
            _history.RemoveAt(_history.Count - 1);
        }
        switch (last)
        {
            case TrashedChange trashed:
                Restore(trashed.Files);
                break;
            case UnfavoritedChange favorite:
                Favorites.Add(favorite.Path, favorite.Index);
                break;
            case CroppedChange cropped:
                Uncrop(cropped.Path, cropped.Backup);
                break;
        }
        Notify();
    }

    /// <summary>Devuelve los archivos a su carpeta y posición, y los selecciona.</summary>
    private void Restore(IReadOnlyList<TrashedFile> files)
    {
        var restored = new List<TrashedFile>();
        foreach (var file in files)
        {
            try
            {
                Trash.PutBack(file.Trashed, file.Original);
                restored.Add(file);
            }
            catch (Exception e)
            {
                Fail(e);
            }
        }
        if (restored.Count == 0) return;
        var parent = AppPaths.Parent(restored[0].Original)!;
        if (AppPaths.SamePath(parent, Folder))
        {
            // En orden ascendente: cada índice es una posición en la lista de antes del borrado.
            foreach (var file in restored.OrderBy(f => f.Index))
            {
                // Por si una relectura ya lo había vuelto a mostrar: nunca dos veces el mismo.
                if (_items.Any(i => PathComparer.Equals(i.Id, file.Original))) continue;
                var item = new FileItem(file.Original, IsFolder: false, Modified: File.GetLastWriteTimeUtc(file.Original));
                _items.Insert(Math.Min(file.Index, _items.Count), item);
            }
        }
        else
        {
            Open(parent);
        }
        SetSelection(restored.Select(f => f.Original));
    }

    // Favoritos

    /// <summary>Quita un acceso del sidebar. La carpeta del disco no se toca.</summary>
    public void RemoveFavorite(string path)
    {
        if (Favorites.Remove(path) is int index)
        {
            lock (_history) _history.Add(new UnfavoritedChange(path, index));
            Notify();
        }
    }

    /// <summary>Ctrl+Shift+T: la carpeta seleccionada en el mosaico o, si no, la que se está viendo.</summary>
    public void AddSelectionToFavorites(bool sidebarFocused)
    {
        var target = !sidebarFocused && SelectedItem is { IsFolder: true } folder ? folder.Target : Folder;
        if (target != null) Favorites.Add(target);
    }

    // Sidebar

    public bool IsExpanded(string path) => _expanded.Contains(AppPaths.Normalize(path));

    public void SetExpanded(string path, bool value)
    {
        var key = AppPaths.Normalize(path);
        if (value)
        {
            // Se relee cada vez que se despliega, para recoger carpetas creadas después.
            IReadOnlyList<string> children;
            try { children = Contents(key).Where(i => i.IsFolder).Select(i => i.Path).ToList(); }
            catch (Exception) { children = []; }
            var same = _subfolders.TryGetValue(key, out var old)
                && old.SequenceEqual(children, StringComparer.OrdinalIgnoreCase);
            _subfolders[key] = children;
            // Solo se avisa si algo cambia: el árbol despliega y repliega filas al redibujarse.
            if (_expanded.Add(key) || !same) Notify();
        }
        else if (_expanded.Remove(key))
        {
            Notify();
        }
    }

    // Ayudas

    /// <summary>Primer archivo (no carpeta) desde <paramref name="start"/>, hacia delante o hacia atrás.</summary>
    private int? FileIndex(int start, bool forward)
    {
        for (var i = start; forward ? i < _items.Count : i >= 0; i += forward ? 1 : -1)
        {
            if (i >= 0 && i < _items.Count && !_items[i].IsFolder) return i;
        }
        return null;
    }

    private void Fail(Exception error)
    {
        Debug.WriteLine($"GrosView: {error.GetType().Name} 0x{error.HResult:X8}");
        IsViewing = false;
        ErrorMessage = error.Message;
        Notify();
    }

    private void Notify() => OnPropertyChanged(string.Empty);

    /// <summary>
    /// Elementos visibles de una carpeta: primero subcarpetas y luego archivos, en el orden natural
    /// del Explorador. Sin ocultos ni de sistema. Enlaces, uniones y accesos directos a carpetas
    /// cuentan como carpetas.
    /// </summary>
    private List<FileItem> WithoutSending(List<FileItem> items)
    {
        lock (_sending) return _sending.Count == 0 ? items : items.Where(i => !_sending.Contains(i.Path)).ToList();
    }

    public static List<FileItem> Contents(string folder)
    {
        var options = new EnumerationOptions
        {
            AttributesToSkip = FileAttributes.Hidden | FileAttributes.System,
            IgnoreInaccessible = true,
            RecurseSubdirectories = false,
        };
        var items = new List<FileItem>();
        foreach (var entry in new DirectoryInfo(folder).EnumerateFileSystemInfos("*", options))
        {
            var isFolder = entry is DirectoryInfo;
            var modified = SafeModified(entry);
            string? target = null;
            if (entry.LinkTarget != null)
            {
                // Enlace simbólico o unión: describe su destino.
                target = SafeResolve(entry);
                isFolder = target != null && Directory.Exists(target);
                if (target != null) modified = SafeModified(isFolder ? new DirectoryInfo(target) : new FileInfo(target));
            }
            else if (!isFolder && entry.Extension.Equals(".lnk", StringComparison.OrdinalIgnoreCase)
                     && Native.ResolveShortcut(entry.FullName) is string shortcut && Directory.Exists(shortcut))
            {
                target = shortcut;
                isFolder = true;
            }
            items.Add(new FileItem(entry.FullName, isFolder, target != null, modified, target));
        }
        items.Sort((a, b) => a.IsFolder != b.IsFolder ? (a.IsFolder ? -1 : 1) : Native.CompareNames(a.Name, b.Name));
        return items;
    }

    private static string? SafeResolve(FileSystemInfo entry)
    {
        try { return entry.ResolveLinkTarget(returnFinalTarget: true)?.FullName; }
        catch (Exception) { return null; }
    }

    private static DateTime? SafeModified(FileSystemInfo entry)
    {
        try { return entry.Exists ? entry.LastWriteTimeUtc : null; }
        catch (Exception) { return null; }
    }
}
