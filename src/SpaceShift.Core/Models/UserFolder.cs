using CommunityToolkit.Mvvm.ComponentModel;

namespace SpaceShift.Core.Models;

public partial class UserFolder : ObservableObject
{
    [ObservableProperty]
    private string _name = string.Empty;

    [ObservableProperty]
    private string _fullPath = string.Empty;

    [ObservableProperty]
    private string _relativePath = string.Empty;

    [ObservableProperty]
    private long _sizeBytes;

    [ObservableProperty]
    private FolderRiskLevel _riskLevel;

    [ObservableProperty]
    private bool _isCache;

    [ObservableProperty]
    private bool _isSelected;

    [ObservableProperty]
    private string _description = string.Empty;

    [ObservableProperty]
    private MigrationPhase _phase = MigrationPhase.Pending;

    [ObservableProperty]
    private string? _errorMessage;

    public string SizeDisplay => SizeBytes switch
    {
        >= 1_099_511_627_776L => $"{SizeBytes / 1_099_511_627_776.0:F2} TB",
        >= 1_073_741_824L     => $"{SizeBytes / 1_073_741_824.0:F2} GB",
        >= 1_048_576L         => $"{SizeBytes / 1_048_576.0:F0} MB",
        >= 1_024L             => $"{SizeBytes / 1_024.0:F0} KB",
        _                     => $"{SizeBytes} B"
    };
}
