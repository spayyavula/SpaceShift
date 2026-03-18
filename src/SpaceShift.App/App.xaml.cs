using Microsoft.Extensions.DependencyInjection;
using SpaceShift.App.ViewModels;
using SpaceShift.App.Views;
using SpaceShift.Core.Services;
using System.Security.Principal;
using System.Windows;

namespace SpaceShift.App;

public partial class App : Application
{
    private ServiceProvider? _serviceProvider;

    public static ServiceProvider Services { get; private set; } = null!;

    protected override void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);

        // Global exception handlers — log to file since dialogs may close with the app
        var crashLog = System.IO.Path.Combine(AppContext.BaseDirectory, "crash.log");

        DispatcherUnhandledException += (_, args) =>
        {
            var msg = $"[{DateTime.Now:o}] UI EXCEPTION:\n{args.Exception}\n\n";
            System.IO.File.AppendAllText(crashLog, msg);
            args.Handled = true; // try to keep the app alive
        };
        AppDomain.CurrentDomain.UnhandledException += (_, args) =>
        {
            if (args.ExceptionObject is Exception ex)
            {
                var msg = $"[{DateTime.Now:o}] FATAL EXCEPTION:\n{ex}\n\n";
                System.IO.File.AppendAllText(crashLog, msg);
            }
        };
        TaskScheduler.UnobservedTaskException += (_, args) =>
        {
            var msg = $"[{DateTime.Now:o}] TASK EXCEPTION:\n{args.Exception}\n\n";
            System.IO.File.AppendAllText(crashLog, msg);
            args.SetObserved();
        };

        if (!IsRunningAsAdmin())
        {
            MessageBox.Show(
                "SpaceShift requires administrator privileges to create directory junctions.\n\nPlease right-click the application and select 'Run as administrator'.",
                "Administrator Required",
                MessageBoxButton.OK,
                MessageBoxImage.Warning);
            Shutdown(1);
            return;
        }

        var services = new ServiceCollection();
        ConfigureServices(services);
        _serviceProvider = services.BuildServiceProvider();
        Services = _serviceProvider;

        var mainWindow = _serviceProvider.GetRequiredService<MainWindow>();
        mainWindow.Show();
    }

    private static void ConfigureServices(IServiceCollection services)
    {
        // Core services
        services.AddSingleton<IFolderScanner, FolderScanner>();
        services.AddSingleton<IMigrationEngine, MigrationEngine>();

        // Shared wizard context
        services.AddSingleton<WizardContext>();

        // ViewModels
        services.AddSingleton<MainViewModel>();
        services.AddTransient<WelcomeViewModel>();
        services.AddTransient<ScanViewModel>();
        services.AddTransient<SelectViewModel>();
        services.AddTransient<TargetDriveViewModel>();
        services.AddTransient<ActionViewModel>();
        services.AddTransient<ProgressViewModel>();
        services.AddTransient<SummaryViewModel>();

        // Views
        services.AddSingleton<MainWindow>();
        services.AddTransient<WelcomePage>();
        services.AddTransient<ScanPage>();
        services.AddTransient<SelectPage>();
        services.AddTransient<TargetDrivePage>();
        services.AddTransient<ActionPage>();
        services.AddTransient<ProgressPage>();
        services.AddTransient<SummaryPage>();
    }

    protected override void OnExit(ExitEventArgs e)
    {
        _serviceProvider?.Dispose();
        base.OnExit(e);
    }

    private static bool IsRunningAsAdmin()
    {
        using var identity = WindowsIdentity.GetCurrent();
        var principal = new WindowsPrincipal(identity);
        return principal.IsInRole(WindowsBuiltInRole.Administrator);
    }
}
