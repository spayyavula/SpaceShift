using SpaceShift.Core.Models;
using IODriveInfo = System.IO.DriveInfo;

namespace SpaceShift.Core.Services;

public class DriveAnalyzer : IDriveAnalyzer
{
    public List<DriveInfoModel> GetAvailableDrives()
    {
        var drives = new List<DriveInfoModel>();

        foreach (var drive in IODriveInfo.GetDrives())
        {
            // Only fixed drives, not C:, and only those that are ready
            if (drive.DriveType != DriveType.Fixed)
                continue;
            if (!drive.IsReady)
                continue;
            if (drive.Name.StartsWith("C", StringComparison.OrdinalIgnoreCase))
                continue;

            drives.Add(new DriveInfoModel
            {
                Letter = drive.Name[0],
                Label = drive.VolumeLabel,
                TotalBytes = drive.TotalSize,
                FreeBytes = drive.AvailableFreeSpace
            });
        }

        return drives;
    }
}
