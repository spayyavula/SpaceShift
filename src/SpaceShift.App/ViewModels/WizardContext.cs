using CommunityToolkit.Mvvm.ComponentModel;
using SpaceShift.Core.Models;
using System.Collections.ObjectModel;

namespace SpaceShift.App.ViewModels;

/// <summary>
/// Shared state object passed to all page ViewModels during wizard navigation.
/// </summary>
public partial class WizardContext : ObservableObject
{
    // ── User environment ──────────────────────────────────────────────────────

    [ObservableProperty]
    private string _userProfilePath = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);

    [ObservableProperty]
    private bool _isAdmin;

    [ObservableProperty]
    private string _osVersion = Environment.OSVersion.ToString();

    // ── Scan results ──────────────────────────────────────────────────────────

    [ObservableProperty]
    private ObservableCollection<UserFolder> _scannedFolders = [];

    // ── User selections ───────────────────────────────────────────────────────

    [ObservableProperty]
    private ObservableCollection<UserFolder> _selectedFolders = [];

    [ObservableProperty]
    private ObservableCollection<UserFolder> _cacheFolders = [];

    [ObservableProperty]
    private bool _cleanCaches;

    // ── Target ────────────────────────────────────────────────────────────────

    [ObservableProperty]
    private DriveInfoModel? _targetDrive;

    [ObservableProperty]
    private MigrationAction _chosenAction = MigrationAction.Both;

    // ── Results ───────────────────────────────────────────────────────────────

    [ObservableProperty]
    private ObservableCollection<MigrationResult> _results = [];

    // ── Script directory ──────────────────────────────────────────────────────

    [ObservableProperty]
    private string _scriptDirectory = AppContext.BaseDirectory;

    // ── Computed helpers ──────────────────────────────────────────────────────

    public long TotalSelectedBytes =>
        SelectedFolders.Sum(f => f.SizeBytes) +
        (CleanCaches ? CacheFolders.Sum(f => f.SizeBytes) : 0L);
}
