using CommunityToolkit.Mvvm.ComponentModel;
using CommunityToolkit.Mvvm.Input;
using SpaceShift.Core.Models;
using System.Collections.ObjectModel;

namespace SpaceShift.App.ViewModels;

public partial class SelectFolderItem : ObservableObject
{
    public UserFolder Folder { get; init; } = null!;

    [ObservableProperty]
    private bool _isSelected;

    partial void OnIsSelectedChanged(bool value) =>
        SelectionChanged?.Invoke(this, EventArgs.Empty);

    public event EventHandler? SelectionChanged;
}

public partial class SelectViewModel : ObservableObject, INavigatedTo
{
    private readonly WizardContext _ctx;

    public ObservableCollection<SelectFolderItem> SafeItems    { get; } = [];
    public ObservableCollection<SelectFolderItem> CautionItems { get; } = [];
    public ObservableCollection<SelectFolderItem> CacheItems   { get; } = [];

    [ObservableProperty] private long _totalSelectedBytes;
    [ObservableProperty] private bool _cleanCaches;
    [ObservableProperty] private bool _hasCacheItems;
    [ObservableProperty] private bool _hasMoveableItems;

    partial void OnCleanCachesChanged(bool value)
    {
        _ctx.CleanCaches = value;
        RecalcTotal();
    }

    public SelectViewModel(WizardContext ctx) => _ctx = ctx;

    public void OnNavigatedTo()
    {
        SafeItems.Clear();
        CautionItems.Clear();
        CacheItems.Clear();

        foreach (var f in _ctx.ScannedFolders)
        {
            switch (f.RiskLevel)
            {
                case FolderRiskLevel.Safe:
                {
                    var item = MakeItem(f, autoSelect: f.SizeBytes > 100 * 1024 * 1024);
                    SafeItems.Add(item);
                    break;
                }
                case FolderRiskLevel.Caution:
                {
                    var item = MakeItem(f, autoSelect: false);
                    CautionItems.Add(item);
                    break;
                }
                case FolderRiskLevel.Cache:
                {
                    var item = MakeItem(f, autoSelect: false);
                    CacheItems.Add(item);
                    break;
                }
            }
        }

        HasCacheItems    = CacheItems.Count > 0;
        HasMoveableItems = SafeItems.Count > 0 || CautionItems.Count > 0;
        CleanCaches      = false;

        RecalcTotal();
        PushToContext();
    }

    [RelayCommand]
    private void SelectAllSafe()
    {
        foreach (var item in SafeItems) item.IsSelected = true;
    }

    [RelayCommand]
    private void DeselectAll()
    {
        foreach (var item in SafeItems)    item.IsSelected = false;
        foreach (var item in CautionItems) item.IsSelected = false;
    }

    private SelectFolderItem MakeItem(UserFolder f, bool autoSelect)
    {
        var item = new SelectFolderItem { Folder = f, IsSelected = autoSelect };
        item.SelectionChanged += (_, _) => { RecalcTotal(); PushToContext(); };
        return item;
    }

    private void RecalcTotal()
    {
        long total = SafeItems.Where(i => i.IsSelected).Sum(i => i.Folder.SizeBytes)
                   + CautionItems.Where(i => i.IsSelected).Sum(i => i.Folder.SizeBytes)
                   + (CleanCaches ? CacheItems.Sum(i => i.Folder.SizeBytes) : 0L);
        TotalSelectedBytes = total;
    }

    private void PushToContext()
    {
        _ctx.SelectedFolders.Clear();
        foreach (var i in SafeItems.Where(x => x.IsSelected))    _ctx.SelectedFolders.Add(i.Folder);
        foreach (var i in CautionItems.Where(x => x.IsSelected)) _ctx.SelectedFolders.Add(i.Folder);

        _ctx.CacheFolders.Clear();
        foreach (var i in CacheItems) _ctx.CacheFolders.Add(i.Folder);
    }
}
