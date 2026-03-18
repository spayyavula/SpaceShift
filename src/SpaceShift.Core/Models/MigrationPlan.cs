namespace SpaceShift.Core.Models;

public class MigrationPlan
{
    public string UserProfilePath { get; set; } = string.Empty;
    public List<UserFolder> SelectedFolders { get; set; } = new();
    public List<UserFolder> CacheFolders { get; set; } = new();
    public DriveInfoModel? TargetDrive { get; set; }
    public MigrationAction Action { get; set; }
}
