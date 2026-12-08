using System.Runtime.InteropServices;
using System.Text;

namespace GrosView.Core;

/// <summary>Una app que puede abrir un archivo, para el submenú "Abrir con".</summary>
public sealed class AppHandler
{
    internal AppHandler(OpenWith.IAssocHandler? handler, string name, string iconLocation, int iconIndex, bool isDefault)
    {
        Handler = handler;
        Name = name;
        IconLocation = iconLocation;
        IconIndex = iconIndex;
        IsDefault = isDefault;
    }

    /// <summary>Null para la predeterminada que Windows no da en la lista: se abre como con doble clic.</summary>
    internal OpenWith.IAssocHandler? Handler { get; }
    public string Name { get; }
    /// <summary>Un .exe/.dll con su índice, o una cadena "@{...}" de las apps de la Store.</summary>
    public string IconLocation { get; }
    public int IconIndex { get; }
    public bool IsDefault { get; }

    /// <summary>
    /// Archivo con el icono: para las apps de la Store, la imagen que indica su cadena "@{...}"; para
    /// el resto, el propio .exe (se dibuja con su icono). Null si no se puede resolver.
    /// </summary>
    public string? IconFile
    {
        get
        {
            if (string.IsNullOrEmpty(IconLocation)) return null;
            if (!IconLocation.StartsWith('@')) return Environment.ExpandEnvironmentVariables(IconLocation);
            var buffer = new StringBuilder(1024);
            return OpenWith.SHLoadIndirectString(IconLocation, buffer, buffer.Capacity, IntPtr.Zero) == 0 ? buffer.ToString() : null;
        }
    }
}

/// <summary>"Abrir con" del Explorador: las apps recomendadas para un archivo, la predeterminada primero.</summary>
public static class OpenWith
{
    /// <summary>Apps recomendadas para el tipo del archivo; la predeterminada, si la hay, va primero.</summary>
    public static IReadOnlyList<AppHandler> Handlers(string path)
    {
        var extension = Path.GetExtension(path);
        var result = new List<AppHandler>();
        if (string.IsNullOrEmpty(extension)) return result;
        var defaultName = QueryString(ASSOCSTR_FRIENDLYAPPNAME, extension);
        try
        {
            if (SHAssocEnumHandlers(extension, ASSOC_FILTER_RECOMMENDED, out var handlers) == 0 && handlers != null)
            {
                while (handlers.Next(1, out var handler, out var fetched) == 0 && fetched == 1 && handler != null)
                {
                    if (handler.GetUIName(out var name) != 0 || string.IsNullOrWhiteSpace(name)) continue;
                    if (result.Any(h => string.Equals(h.Name, name, StringComparison.OrdinalIgnoreCase))) continue;
                    handler.GetIconLocation(out var icon, out var index);
                    var isDefault = string.Equals(name, defaultName, StringComparison.OrdinalIgnoreCase);
                    var app = new AppHandler(handler, name, icon ?? "", index, isDefault);
                    // Windows no siempre da la predeterminada primero (con Chrome para PDF sale Edge antes).
                    if (isDefault) result.Insert(0, app); else result.Add(app);
                }
            }
        }
        catch (Exception)
        {
            // Sin lista de apps: queda, como mucho, la predeterminada.
        }
        if (!string.IsNullOrWhiteSpace(defaultName) && (result.Count == 0 || !result[0].IsDefault))
        {
            // La predeterminada no está en la lista (pasa con algunas apps de la Store): se abre como con
            // doble clic, con el nombre y el icono que da Windows.
            var icon = QueryString(ASSOCSTR_APPICONREFERENCE, extension) ?? "";
            if (!icon.StartsWith('@') && icon.LastIndexOf(',') is var comma and > 0) icon = icon[..comma];
            result.Insert(0, new AppHandler(null, defaultName, icon.Trim('"'), 0, isDefault: true));
        }
        return result;
    }

    /// <summary>Abre el archivo con esa app.</summary>
    public static void Open(AppHandler app, string path)
    {
        if (app.Handler == null)
        {
            System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(path) { UseShellExecute = true })?.Dispose();
            return;
        }
        var shellItemId = typeof(IShellItem).GUID;
        Marshal.ThrowExceptionForHR(SHCreateItemFromParsingName(path, IntPtr.Zero, in shellItemId, out var item));
        var data = IntPtr.Zero;
        try
        {
            item.BindToHandler(IntPtr.Zero, in BHID_DataObject, in IID_IDataObject, out data);
            Marshal.ThrowExceptionForHR(app.Handler.Invoke(data));
        }
        finally
        {
            if (data != IntPtr.Zero) Marshal.Release(data);
            Marshal.ReleaseComObject(item);
        }
    }

    /// <summary>
    /// "Elegir otra aplicación": el selector de Windows, que abre el archivo con la app elegida (y deja
    /// marcar "usar siempre", como el Explorador).
    /// </summary>
    public static void ChooseOther(string path, IntPtr owner)
    {
        var info = new OPENASINFO { pcszFile = path, oaifInFlags = OAIF_ALLOW_REGISTRATION | OAIF_EXEC };
        var hr = SHOpenWithDialog(owner, ref info);
        if (hr != 0 && hr != HRESULT_CANCELLED) Marshal.ThrowExceptionForHR(hr);
    }

    private static string? QueryString(int what, string extension)
    {
        var buffer = new StringBuilder(512);
        var size = buffer.Capacity;
        return AssocQueryString(0, what, extension, null, buffer, ref size) == 0 ? buffer.ToString() : null;
    }

    private const int ASSOC_FILTER_RECOMMENDED = 1;
    private const int ASSOCSTR_FRIENDLYAPPNAME = 4;
    private const int ASSOCSTR_APPICONREFERENCE = 23;
    private const int OAIF_ALLOW_REGISTRATION = 0x1;
    private const int OAIF_EXEC = 0x4;
    private const int HRESULT_CANCELLED = unchecked((int)0x800704C7);

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct OPENASINFO
    {
        public string pcszFile;
        public string? pcszClass;
        public int oaifInFlags;
    }

    [DllImport("shell32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern int SHOpenWithDialog(IntPtr hwndParent, ref OPENASINFO poainfo);
    private static readonly Guid BHID_DataObject = new("B8C0BD9F-ED24-455c-83E6-D5390C4FE8C4");
    private static readonly Guid IID_IDataObject = new("0000010e-0000-0000-C000-000000000046");

    [DllImport("shell32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern int SHAssocEnumHandlers(string pszExtra, int afFilter, out IEnumAssocHandlers ppEnumHandler);

    [DllImport("shlwapi.dll", CharSet = CharSet.Unicode, ExactSpelling = true, EntryPoint = "AssocQueryStringW")]
    private static extern int AssocQueryString(int flags, int str, string pszAssoc, string? pszExtra, StringBuilder pszOut, ref int pcchOut);

    [DllImport("shlwapi.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    internal static extern int SHLoadIndirectString(string pszSource, StringBuilder pszOutBuf, int cchOutBuf, IntPtr ppvReserved);

    [DllImport("shell32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern int SHCreateItemFromParsingName(string pszPath, IntPtr pbc, in Guid riid, out IShellItem ppv);

    [ComImport, InterfaceType(ComInterfaceType.InterfaceIsIUnknown), Guid("43826d1e-e718-42ee-bc55-a1e261c37bfe")]
    private interface IShellItem
    {
        void BindToHandler(IntPtr pbc, in Guid bhid, in Guid riid, out IntPtr ppv);
    }

    [ComImport, InterfaceType(ComInterfaceType.InterfaceIsIUnknown), Guid("F04061AC-1659-4a3f-A954-775AA57FC083")]
    internal interface IAssocHandler
    {
        [PreserveSig] int GetName([MarshalAs(UnmanagedType.LPWStr)] out string name);
        [PreserveSig] int GetUIName([MarshalAs(UnmanagedType.LPWStr)] out string name);
        [PreserveSig] int GetIconLocation([MarshalAs(UnmanagedType.LPWStr)] out string path, out int index);
        [PreserveSig] int IsRecommended();
        [PreserveSig] int MakeDefault([MarshalAs(UnmanagedType.LPWStr)] string description);
        [PreserveSig] int Invoke(IntPtr dataObject);
    }

    [ComImport, InterfaceType(ComInterfaceType.InterfaceIsIUnknown), Guid("973810ae-9599-4b88-9e4d-6ee98c9552da")]
    private interface IEnumAssocHandlers
    {
        [PreserveSig] int Next(int celt, [MarshalAs(UnmanagedType.Interface)] out IAssocHandler? handler, out int fetched);
    }
}
