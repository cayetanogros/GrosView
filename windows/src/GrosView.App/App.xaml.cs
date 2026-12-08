using GrosView.Core;
using Microsoft.UI.Xaml;

namespace GrosView.App;

public partial class App : Application
{
    private Window? _window;

    public App()
    {
        InitializeComponent();
        UnhandledException += (_, e) => Log(e.Exception);
        AppDomain.CurrentDomain.UnhandledException += (_, e) => Log(e.ExceptionObject as Exception);
        TaskScheduler.UnobservedTaskException += (_, e) => Log(e.Exception);
#if DEBUG
        DebugSettings.XamlResourceReferenceFailed += (_, e) => Log(new InvalidOperationException("XAML resource: " + e.Message));
        DebugSettings.BindingFailed += (_, e) => Log(new InvalidOperationException("XAML binding: " + e.Message));
        DebugSettings.IsXamlResourceReferenceTracingEnabled = true;
        DebugSettings.IsBindingTracingEnabled = true;
#endif
    }

    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
        try
        {
            _window = new MainWindow();
            _window.Activate();
        }
        catch (Exception e)
        {
            Log(e);
            throw;
        }
    }

    /// <summary>Lanza una tarea sin esperarla; si falla, el error queda en el registro en vez de perderse.</summary>
    internal static async void Run(Task task)
    {
        try { await task; }
        catch (Exception e) { Log(e); }
    }

    /// <summary>
    /// Registro de errores en %LOCALAPPDATA%\GrosView\errores.log: tipo, código y pila, sin nombres de
    /// archivo. El mensaje (que puede llevar rutas) solo se guarda al depurar.
    /// </summary>
    internal static void Log(Exception? exception)
    {
        if (exception == null) return;
        try
        {
            Directory.CreateDirectory(AppPaths.Data);
#if DEBUG
            var detail = exception.ToString();
#else
            var detail = $"{exception.GetType().FullName} 0x{exception.HResult:X8}{Environment.NewLine}{exception.StackTrace}";
#endif
            File.AppendAllText(Path.Combine(AppPaths.Data, "errores.log"),
                $"{DateTime.Now:yyyy-MM-dd HH:mm:ss} {detail}{Environment.NewLine}{Environment.NewLine}");
        }
        catch (Exception)
        {
            // Si no se puede escribir el registro, no hay nada más que hacer.
        }
    }
}
