using SpaceShift.Core.Models;

namespace SpaceShift.Core.Services;

public interface IDriveAnalyzer
{
    List<DriveInfoModel> GetAvailableDrives();
}
