namespace SpaceShift.Core.Models;

public class DriveInfoModel
{
    public char Letter { get; set; }
    public string Label { get; set; } = string.Empty;
    public long TotalBytes { get; set; }
    public long FreeBytes { get; set; }

    public long UsedBytes => TotalBytes - FreeBytes;

    public double FreePercentage => TotalBytes > 0
        ? (double)FreeBytes / TotalBytes * 100.0
        : 0.0;

    public string FreeDisplay => FormatBytes(FreeBytes);
    public string TotalDisplay => FormatBytes(TotalBytes);

    private static string FormatBytes(long bytes) => bytes switch
    {
        >= 1_099_511_627_776L => $"{bytes / 1_099_511_627_776.0:F2} TB",
        >= 1_073_741_824L     => $"{bytes / 1_073_741_824.0:F2} GB",
        >= 1_048_576L         => $"{bytes / 1_048_576.0:F0} MB",
        >= 1_024L             => $"{bytes / 1_024.0:F0} KB",
        _                     => $"{bytes} B"
    };
}
