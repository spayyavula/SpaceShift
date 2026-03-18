using CommunityToolkit.Mvvm.ComponentModel;
using CommunityToolkit.Mvvm.Input;
using SpaceShift.Core.Models;
using SpaceShift.Core.Services;
using System.Collections.ObjectModel;
using System.Windows;

namespace SpaceShift.App.ViewModels;

public partial class ScanViewModel : ObservableObject, INavigatedTo
{
    private readonly WizardContext   _ctx;
    private readonly IFolderScanner  _scanner;
    private readonly MainViewModel   _mainVm;

    [ObservableProperty] private bool   _isScanning;
    [ObservableProperty] private string _scanStatusText = "Ready to scan…";
    [ObservableProperty] private bool   _scanComplete;
    [ObservableProperty] private bool   _hasSafeItems;
    [ObservableProperty] private bool   _hasCautionItems;
    [ObservableProperty] private bool   _hasCacheItems;
    [ObservableProperty] private bool   _hasDangerousItems;
    [ObservableProperty] private long   _safeTotalBytes;
    [ObservableProperty] private long   _cautionTotalBytes;
    [ObservableProperty] private long   _cacheTotalBytes;
    [ObservableProperty] private long   _dangerousTotalBytes;

    public ObservableCollection<UserFolder> SafeFolders      { get; } = [];
    public ObservableCollection<UserFolder> CautionFolders   { get; } = [];
    public ObservableCollection<UserFolder> CacheFolders     { get; } = [];
    public ObservableCollection<UserFolder> DangerousFolders { get; } = [];

    public ScanViewModel(WizardContext ctx, IFolderScanner scanner, MainViewModel mainVm)
    {
        _ctx     = ctx;
        _scanner = scanner;
        _mainVm  = mainVm;
    }

    public void OnNavigatedTo() => _ = StartScanAsync();

    [RelayCommand]
    private async Task StartScanAsync()
    {
        IsScanning     = true;
        ScanComplete   = false;
        ScanStatusText = "Scanning your user profile…";
        _mainVm.SetBusy(true);

        SafeFolders.Clear();
        CautionFolders.Clear();
        CacheFolders.Clear();
        DangerousFolders.Clear();

        try
        {
            var folders = await _scanner.ScanProfileAsync(_ctx.UserProfilePath);

            foreach (var folder in folders)
            {
                switch (folder.RiskLevel)
                {
                    case FolderRiskLevel.Safe:
                        Application.Current.Dispatcher.Invoke(() => SafeFolders.Add(folder));
                        break;
                    case FolderRiskLevel.Caution:
                        Application.Current.Dispatcher.Invoke(() => CautionFolders.Add(folder));
                        break;
                    case FolderRiskLevel.Cache:
                        Application.Current.Dispatcher.Invoke(() => CacheFolders.Add(folder));
                        break;
                    case FolderRiskLevel.Dangerous:
                        Application.Current.Dispatcher.Invoke(() => DangerousFolders.Add(folder));
                        break;
                }
            }

            Application.Current.Dispatcher.Invoke(() =>
            {
                _ctx.ScannedFolders.Clear();
                foreach (var f in folders) _ctx.ScannedFolders.Add(f);
            });

            SafeTotalBytes      = SafeFolders.Sum(f => f.SizeBytes);
            CautionTotalBytes   = CautionFolders.Sum(f => f.SizeBytes);
            CacheTotalBytes     = CacheFolders.Sum(f => f.SizeBytes);
            DangerousTotalBytes = DangerousFolders.Sum(f => f.SizeBytes);

            HasSafeItems      = SafeFolders.Count > 0;
            HasCautionItems   = CautionFolders.Count > 0;
            HasCacheItems     = CacheFolders.Count > 0;
            HasDangerousItems = DangerousFolders.Count > 0;

            ScanStatusText = $"Scan complete — found {folders.Count} folders";
            ScanComplete   = true;
        }
        catch (Exception ex)
        {
            ScanStatusText = $"Scan failed: {ex.Message}";
        }
        finally
        {
            IsScanning = false;
            _mainVm.SetBusy(false);
        }
    }
}
