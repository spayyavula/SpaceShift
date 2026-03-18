using CommunityToolkit.Mvvm.ComponentModel;
using CommunityToolkit.Mvvm.Input;
using SpaceShift.Core.Models;
using SpaceShift.Core.Services;
using System.Collections.ObjectModel;
using System.IO;
using System.Windows;

namespace SpaceShift.App.ViewModels;

public partial class FolderProgressItem : ObservableObject
{
    public UserFolder Folder { get; init; } = null!;

    [ObservableProperty] private MigrationPhase _phase    = MigrationPhase.Pending;
    [ObservableProperty] private double         _progress;
    [ObservableProperty] private string         _statusIcon = "⏳";
    [ObservableProperty] private bool           _isFailed;
    [ObservableProperty] private bool           _isDone;
    [ObservableProperty] private bool           _isRunning;
}

public partial class ProgressViewModel : ObservableObject, INavigatedTo
{
    private readonly WizardContext    _ctx;
    private readonly IMigrationEngine _engine;
    private readonly MainViewModel    _main;

    private CancellationTokenSource? _cts;

    public ObservableCollection<FolderProgressItem> Items    { get; } = [];
    public ObservableCollection<string>             LogLines { get; } = [];

    [ObservableProperty] private double _overallProgress;
    [ObservableProperty] private string _overallStatusText = "Preparing…";
    [ObservableProperty] private bool   _isRunning;
    [ObservableProperty] private bool   _isCancelled;
    [ObservableProperty] private bool   _canCancel = true;

    public ProgressViewModel(WizardContext ctx, IMigrationEngine engine, MainViewModel main)
    {
        _ctx    = ctx;
        _engine = engine;
        _main   = main;
    }

    public void OnNavigatedTo() => _ = RunMigrationAsync();

    private async Task RunMigrationAsync()
    {
        IsRunning = true;
        CanCancel = true;
        Items.Clear();
        LogLines.Clear();

        _cts = new CancellationTokenSource();

        // Build the list of folders to process
        var foldersToMove = new List<UserFolder>();
        if (_ctx.ChosenAction is MigrationAction.CopyAndJunction or MigrationAction.Both)
            foldersToMove.AddRange(_ctx.SelectedFolders);

        var foldersToClean = new List<UserFolder>();
        if (_ctx.ChosenAction is MigrationAction.CleanCaches or MigrationAction.Both && _ctx.CleanCaches)
            foldersToClean.AddRange(_ctx.CacheFolders);

        var allFolders = foldersToMove.Concat(foldersToClean).ToList();

        foreach (var f in allFolders)
            Items.Add(new FolderProgressItem { Folder = f });

        // Locate the PowerShell scripts
        string moveScript  = Path.Combine(_ctx.ScriptDirectory, "Move-UsersFolder.ps1");
        string cleanScript = Path.Combine(_ctx.ScriptDirectory, "Clean-ProfileCaches.ps1");

        // Also check the scripts\ subdirectory
        if (!File.Exists(moveScript))
            moveScript = Path.Combine(_ctx.ScriptDirectory, "scripts", "Move-UsersFolder.ps1");
        if (!File.Exists(cleanScript))
            cleanScript = Path.Combine(_ctx.ScriptDirectory, "scripts", "Clean-ProfileCaches.ps1");

        string targetDrive = _ctx.TargetDrive is { } td ? td.Letter.ToString() : "D";

        AddLog("SpaceShift migration starting…");
        AddLog($"Action  : {_ctx.ChosenAction}");
        AddLog($"Target  : {targetDrive}:");
        AddLog($"Folders : {allFolders.Count}");
        AddLog($"Script  : {moveScript}");

        if (!File.Exists(moveScript))
        {
            AddLog($"ERROR: Script not found: {moveScript}");
            OverallStatusText = "Migration failed — script not found";
            _main.AdvanceToSummary();
            return;
        }

        _ctx.Results.Clear();
        int completed = 0;

        try
        {
            OverallStatusText = "Migration running…";

            foreach (var folder in allFolders)
            {
                var item = Items.First(i => i.Folder == folder);

                // Determine phases: move folders go through Copy→Verify→Switch
                // Cache folders are handled separately below (not through MigrationEngine)
                if (folder.IsCache)
                {
                    // Cache cleaning: just delete the folder directly
                    Application.Current.Dispatcher.Invoke(() =>
                    {
                        item.IsRunning  = true;
                        item.Phase      = MigrationPhase.Switching;
                        item.StatusIcon = "🧹";
                        item.Progress   = 50;
                    });

                    AddLog($"  Cleaning cache: {folder.Name}");
                    bool cleanOk = false;
                    string? cleanErr = null;
                    try
                    {
                        if (Directory.Exists(folder.FullPath))
                        {
                            Directory.Delete(folder.FullPath, recursive: true);
                            cleanOk = true;
                            AddLog($"  ✓ Cleaned {folder.Name}");
                        }
                        else
                        {
                            cleanOk = true;
                            AddLog($"  Already cleaned: {folder.Name}");
                        }
                    }
                    catch (Exception ex)
                    {
                        cleanErr = ex.Message;
                        AddLog($"  ✗ Failed to clean {folder.Name}: {ex.Message}");
                    }

                    _ctx.Results.Add(new MigrationResult
                    {
                        FolderPath   = folder.FullPath,
                        Success      = cleanOk,
                        Phase        = cleanOk ? MigrationPhase.Complete : MigrationPhase.Failed,
                        ErrorMessage = cleanErr,
                        Duration     = TimeSpan.FromSeconds(1),
                    });

                    Application.Current.Dispatcher.Invoke(() =>
                    {
                        item.Progress   = 100;
                        item.IsDone     = cleanOk;
                        item.IsFailed   = !cleanOk;
                        item.IsRunning  = false;
                        item.Phase      = cleanOk ? MigrationPhase.Complete : MigrationPhase.Failed;
                        item.StatusIcon = cleanOk ? "✅" : "❌";
                    });

                    completed++;
                    OverallProgress   = allFolders.Count > 0
                        ? (double)completed / allFolders.Count * 100.0
                        : 0;
                    OverallStatusText = $"Processing {completed} / {allFolders.Count}…";
                    continue;
                }

                var phases = new[] { ("Copy", "Copying…", "📋"), ("Verify", "Verifying…", "🔍"), ("Switch", "Switching…", "🔗") };
                string currentScript = moveScript;
                bool folderSuccess = true;
                string? folderError = null;
                var folderStart = DateTime.UtcNow;

                Application.Current.Dispatcher.Invoke(() =>
                {
                    item.IsRunning  = true;
                    item.Progress   = 0;
                    item.StatusIcon = "📋";
                });

                AddLog($"Processing: {folder.Name} ({folder.SizeDisplay})");

                int phaseIdx = 0;
                foreach (var (phaseMode, phaseLabel, phaseIcon) in phases)
                {
                    if (_cts.Token.IsCancellationRequested) break;

                    Application.Current.Dispatcher.Invoke(() =>
                    {
                        item.Phase      = phaseMode == "Copy" ? MigrationPhase.Copying
                                        : phaseMode == "Verify" ? MigrationPhase.Verifying
                                        : MigrationPhase.Switching;
                        item.StatusIcon = phaseIcon;
                        item.Progress   = phaseIdx * 33;
                    });

                    AddLog($"  {phaseLabel} {folder.Name}");

                    var progressReporter = new Progress<string>(msg =>
                    {
                        if (!string.IsNullOrWhiteSpace(msg))
                            AddLog($"    {msg}");
                    });

                    var result = await _engine.ExecutePhaseAsync(
                        currentScript,
                        folder.FullPath,
                        targetDrive,
                        phaseMode,
                        progressReporter,
                        _cts.Token);

                    if (!result.Success)
                    {
                        folderSuccess = false;
                        folderError = result.ErrorMessage ?? $"{phaseMode} phase failed";
                        AddLog($"  FAILED at {phaseMode}: {folderError}");
                        break;
                    }

                    AddLog($"  {phaseMode} complete");
                    phaseIdx++;
                }

                var migrationResult = new MigrationResult
                {
                    FolderPath   = folder.FullPath,
                    Success      = folderSuccess,
                    Phase        = folderSuccess ? MigrationPhase.Complete : MigrationPhase.Failed,
                    ErrorMessage = folderError,
                    Duration     = DateTime.UtcNow - folderStart,
                };
                _ctx.Results.Add(migrationResult);

                Application.Current.Dispatcher.Invoke(() =>
                {
                    item.Progress   = folderSuccess ? 100 : item.Progress;
                    item.IsDone     = folderSuccess;
                    item.IsFailed   = !folderSuccess;
                    item.IsRunning  = false;
                    item.Phase      = migrationResult.Phase;
                    item.StatusIcon = folderSuccess ? "✅" : "❌";
                });

                completed++;
                OverallProgress   = allFolders.Count > 0
                    ? (double)completed / allFolders.Count * 100.0
                    : 0;
                OverallStatusText = $"Processing {completed} / {allFolders.Count}…";

                AddLog(folderSuccess
                    ? $"  ✓ {folder.Name} — done in {migrationResult.Duration.TotalSeconds:F1}s"
                    : $"  ✗ {folder.Name} — {folderError}");

                if (_cts.Token.IsCancellationRequested) break;
            }

            OverallProgress   = 100;
            bool allOk        = _ctx.Results.All(r => r.Success);
            int  failCount    = _ctx.Results.Count(r => !r.Success);
            OverallStatusText = allOk
                ? "Migration complete!"
                : $"Finished with {failCount} error(s)";

            AddLog(OverallStatusText);
            _main.AdvanceToSummary();
        }
        catch (OperationCanceledException)
        {
            IsCancelled       = true;
            OverallStatusText = "Cancelled by user.";
            AddLog("Migration cancelled.");
        }
        catch (Exception ex)
        {
            OverallStatusText = $"Fatal error: {ex.Message}";
            AddLog($"ERROR: {ex.Message}");
        }
        finally
        {
            IsRunning = false;
            CanCancel = false;
            _cts.Dispose();
        }
    }

    [RelayCommand(CanExecute = nameof(CanCancel))]
    private void CancelMigration()
    {
        _cts?.Cancel();
        CanCancel = false;
        AddLog("Cancellation requested…");
    }

    private void AddLog(string message)
    {
        Application.Current.Dispatcher.Invoke(() =>
        {
            LogLines.Add($"[{DateTime.Now:HH:mm:ss}] {message}");
            while (LogLines.Count > 50)
                LogLines.RemoveAt(0);
        });
    }
}
