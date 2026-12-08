using System.Diagnostics;

namespace GrosView.Core;

/// <summary>
/// Manda archivos a la papelera sin diálogos y sin borrar nunca nada para siempre.
/// Primero la Papelera de reciclaje de Windows; donde no la hay (unidades de red, extraíbles...) o la
/// rechaza, una carpeta propia: <see cref="Folder"/>, por defecto %LOCALAPPDATA%\GrosView\Papelera.
/// </summary>
public sealed class Trash(string? folder = null)
{
    public static string DefaultFolder { get; } = Path.Combine(AppPaths.Data, "Papelera");

    public string Folder { get; } = folder ?? DefaultFolder;

    /// <summary>
    /// Mueve un archivo a la papelera y devuelve dónde ha quedado, para deshacer. Si la Papelera de
    /// reciclaje no sirve, lo mueve a <see cref="Folder"/>; si tampoco se puede mover (algunas nubes lo
    /// rechazan), lo copia y solo después borra el original. Si todo falla, lo reintenta dos veces.
    /// </summary>
    public string MoveToTrash(string path)
    {
        Exception lastError = new IOException("No se pudo mover a la papelera.");
        for (var attempt = 0; attempt < 3; attempt++)
        {
            if (attempt > 0) Thread.Sleep(400 * attempt);
            if (RecycleBin.CanRecycle(path))
            {
                try
                {
                    if (RecycleBin.Recycle(path) is string recycled) return recycled;
                    // Windows no dijo dónde quedó. Si el archivo sigue ahí, se prueba la carpeta propia.
                    if (!File.Exists(path)) throw new IOException("El archivo se envió a la papelera pero no se pudo localizar allí.");
                }
                catch (Exception e) when (File.Exists(path))
                {
                    lastError = e;
                    Log("recycle", attempt, e);
                }
            }
            try
            {
                return MoveIntoTrashFolder(path);
            }
            catch (Exception e)
            {
                lastError = e;
                Log("move", attempt, e);
            }
            try
            {
                return CopyIntoTrashFolder(path);
            }
            catch (Exception e)
            {
                lastError = e;
                Log("copy", attempt, e);
            }
        }
        throw lastError;
    }

    /// <summary>Mueve el archivo a <see cref="Folder"/> con un nombre libre.</summary>
    public string MoveIntoTrashFolder(string path) =>
        PlaceInTrash(path, destination => File.Move(path, destination, overwrite: false));

    /// <summary>
    /// Último recurso para carpetas que no dejan sacar archivos: copia a la papelera y después borra el
    /// original. El original solo se borra con la copia completa, y si borrarlo falla se quita la copia,
    /// así que el archivo nunca se pierde ni queda dos veces.
    /// </summary>
    public string CopyIntoTrashFolder(string path) =>
        PlaceInTrash(path, destination =>
        {
            File.Copy(path, destination, overwrite: false);
            try
            {
                File.Delete(path);
            }
            catch (Exception)
            {
                File.Delete(destination);
                throw;
            }
        });

    /// <summary>Devuelve un archivo de la papelera a su sitio. Si no se puede mover, lo copia.</summary>
    public static void PutBack(string trashed, string original)
    {
        try
        {
            File.Move(trashed, original, overwrite: false);
        }
        catch (Exception e) when (e is not FileNotFoundException && !File.Exists(original))
        {
            Log("put back by move", 0, e);
            File.Copy(trashed, original, overwrite: false);
            try { File.Delete(trashed); } catch (Exception) { /* Queda una copia en la papelera: no se pierde nada. */ }
        }
        RecycleBin.ForgetMetadata(trashed);
    }

    /// <summary>
    /// Ejecuta <paramref name="place"/> con "foto.jpg", "foto 2.jpg", "foto 3.jpg"... hasta dar con un
    /// nombre libre. No lista la carpeta: un nombre ocupado solo aparece como error al moverlo o copiarlo.
    /// </summary>
    private string PlaceInTrash(string path, Action<string> place)
    {
        Directory.CreateDirectory(Folder);
        var name = Path.GetFileName(path);
        var baseName = Path.GetFileNameWithoutExtension(name);
        var extension = Path.GetExtension(name);
        for (var number = 1; number <= 500; number++)
        {
            var candidate = number == 1 ? name : $"{baseName} {number}{extension}";
            var destination = Path.Combine(Folder, candidate);
            if (File.Exists(destination) || Directory.Exists(destination)) continue;
            try
            {
                place(destination);
                return destination;
            }
            catch (IOException e) when (IsNameTaken(e))
            {
            }
        }
        throw new IOException("No hay un nombre libre en la papelera.");
    }

    private static bool IsNameTaken(IOException e) =>
        (e.HResult & 0xFFFF) is 80 /* ERROR_FILE_EXISTS */ or 183 /* ERROR_ALREADY_EXISTS */;

    /// <summary>Solo códigos de error, sin nombres de archivo.</summary>
    private static void Log(string step, int attempt, Exception e) =>
        Debug.WriteLine($"GrosView trash: {step} failed, attempt {attempt}: {e.GetType().Name} 0x{e.HResult:X8}");
}
