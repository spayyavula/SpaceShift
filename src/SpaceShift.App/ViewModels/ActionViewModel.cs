using CommunityToolkit.Mvvm.ComponentModel;
using CommunityToolkit.Mvvm.Input;
using SpaceShift.App.Converters;
using SpaceShift.Core.Models;
using System.Collections.ObjectModel;

namespace SpaceShift.App.ViewModels;

public partial class ActionCardItem : ObservableObject
{
    public MigrationAction Action      { get; init; }
    public string          Icon        { get; init; } = string.Empty;
    public string          Title       { get; init; } = string.Empty;
    public string          Description { get; init; } = string.Empty;

    [ObservableProperty] private bool _isSelected;
    [ObservableProperty] private long _estimatedSavingsBytes;

    public string EstimatedSavingsText =>
        EstimatedSavingsBytes > 0
            ? $"Save ~{BytesToHumanConverter.FormatBytes(EstimatedSavingsBytes)}"
            : "No space savings";
}

public partial class ActionViewModel : ObservableObject, INavigatedTo
{
    private readonly WizardContext _ctx;

    public ObservableCollection<ActionCardItem> ActionCards { get; } = [];

    [ObservableProperty] private string _targetDriveLabel  = string.Empty;
    [ObservableProperty] private long   _totalSelectedBytes;
    [ObservableProperty] private bool   _hasCacheAction;
    [ObservableProperty] private bool   _hasMoveAction;

    public ObservableCollection<UserFolder> SummaryFolders { get; } = [];

    private ActionCardItem? _selectedCard;

    public ActionViewModel(WizardContext ctx) => _ctx = ctx;

    public void OnNavigatedTo()
    {
        long cacheBytes = _ctx.CleanCaches ? _ctx.CacheFolders.Sum(f => f.SizeBytes) : 0L;
        long moveBytes  = _ctx.SelectedFolders.Sum(f => f.SizeBytes);
        long totalBytes = cacheBytes + moveBytes;

        TotalSelectedBytes = totalBytes;
        HasCacheAction     = _ctx.CleanCaches && _ctx.CacheFolders.Count > 0;
        HasMoveAction      = _ctx.SelectedFolders.Count > 0;

        TargetDriveLabel = _ctx.TargetDrive is { } td
            ? $"{td.Letter}: ({td.Label}) — {BytesToHumanConverter.FormatBytes(td.FreeBytes)} free"
            : "No drive selected";

        SummaryFolders.Clear();
        foreach (var f in _ctx.SelectedFolders) SummaryFolders.Add(f);

        BuildActionCards(cacheBytes, moveBytes, totalBytes);

        // Default selection: prefer Both, then CopyAndJunction, then CleanCaches
        var defaultAction = HasMoveAction && HasCacheAction ? MigrationAction.Both
            : HasMoveAction                                 ? MigrationAction.CopyAndJunction
            :                                                 MigrationAction.CleanCaches;

        var card = ActionCards.FirstOrDefault(c => c.Action == defaultAction);
        if (card is not null) SelectCard(card);
    }

    private void BuildActionCards(long cacheBytes, long moveBytes, long totalBytes)
    {
        ActionCards.Clear();

        if (HasCacheAction)
        {
            ActionCards.Add(new ActionCardItem
            {
                Action                = MigrationAction.CleanCaches,
                Icon                  = "🧹",
                Title                 = "Clean Caches Only",
                Description           = "Delete temporary cache folders to free up space immediately. Zero risk — caches rebuild automatically.",
                EstimatedSavingsBytes = cacheBytes,
            });
        }

        if (HasMoveAction)
        {
            ActionCards.Add(new ActionCardItem
            {
                Action                = MigrationAction.CopyAndJunction,
                Icon                  = "📦",
                Title                 = "Move Folders",
                Description           = "Copy selected folders to the target drive, then replace them with a directory junction. Apps continue working unchanged.",
                EstimatedSavingsBytes = moveBytes,
            });
        }

        if (HasCacheAction && HasMoveAction)
        {
            ActionCards.Add(new ActionCardItem
            {
                Action                = MigrationAction.Both,
                Icon                  = "🚀",
                Title                 = "Clean & Move",
                Description           = "Do everything: clean caches and move selected folders. Maximum space savings in a single operation.",
                EstimatedSavingsBytes = totalBytes,
            });
        }
    }

    [RelayCommand]
    private void SelectAction(ActionCardItem card) => SelectCard(card);

    private void SelectCard(ActionCardItem card)
    {
        if (_selectedCard is not null) _selectedCard.IsSelected = false;
        _selectedCard     = card;
        card.IsSelected   = true;
        _ctx.ChosenAction = card.Action;
    }
}
