using CommunityToolkit.Mvvm.ComponentModel;
using SpaceShift.Core.Models;
using System.Collections.ObjectModel;
using System.IO;

namespace SpaceShift.App.ViewModels;

public partial class DriveCardItem : ObservableObject
{
    public DriveInfoModel Drive { get; init; } = null!;

    [ObservableProperty] private bool _isSelected;
    [ObservableProperty] private bool _hasEnoughSpace;

    public double UsedPercent =>
        Drive.TotalBytes > 0
            ? (double)(Drive.TotalBytes - Drive.FreeBytes) / Drive.TotalBytes * 100.0
            : 0.0;
}

public partial class TargetDriveViewModel : ObservableObject, INavigatedTo
{
    private readonly WizardContext _ctx;

    public ObservableCollection<DriveCardItem> DriveCards { get; } = [];

    [ObservableProperty] private long _requiredBytes;
    [ObservableProperty] private bool _hasDrives;

    private DriveCardItem? _selectedCard;

    public TargetDriveViewModel(WizardContext ctx) => _ctx = ctx;

    public void OnNavigatedTo()
    {
        RequiredBytes = _ctx.TotalSelectedBytes;
        DriveCards.Clear();

        // Determine source drive (where the user profile lives)
        string sourceDriveLetter = Path.GetPathRoot(_ctx.UserProfilePath)
                                       ?.TrimEnd('\\', '/')
                                       .ToUpperInvariant()
                                   ?? "C:";

        foreach (var drive in DriveInfo.GetDrives()
                     .Where(d => d.DriveType == DriveType.Fixed)
                     .OrderBy(d => d.Name))
        {
            try
            {
                if (!drive.IsReady) continue;

                string driveLetter = drive.Name.TrimEnd('\\', '/').ToUpperInvariant();
                if (driveLetter == sourceDriveLetter) continue;

                var model = new DriveInfoModel
                {
                    Letter     = driveLetter.Length > 0 ? driveLetter[0] : 'D',
                    Label      = string.IsNullOrWhiteSpace(drive.VolumeLabel) ? "Local Disk" : drive.VolumeLabel,
                    TotalBytes = drive.TotalSize,
                    FreeBytes  = drive.AvailableFreeSpace,
                };

                var card = new DriveCardItem
                {
                    Drive          = model,
                    HasEnoughSpace = model.FreeBytes >= RequiredBytes,
                };

                DriveCards.Add(card);
            }
            catch (IOException)
            {
                // Drive became unready between enumeration and property access — skip it.
            }
            catch (UnauthorizedAccessException)
            {
                // No permission to read this drive — skip it.
            }
        }

        HasDrives = DriveCards.Count > 0;

        // Auto-select first drive with enough space
        var best = DriveCards.FirstOrDefault(c => c.HasEnoughSpace);
        if (best is not null) SelectCard(best);
    }

    public void SelectCard(DriveCardItem card)
    {
        if (_selectedCard is not null) _selectedCard.IsSelected = false;
        _selectedCard    = card;
        card.IsSelected  = true;
        _ctx.TargetDrive = card.Drive;
    }
}
