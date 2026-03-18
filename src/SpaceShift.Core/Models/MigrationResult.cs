namespace SpaceShift.Core.Models;

public class MigrationResult
{
    public string FolderPath { get; set; } = string.Empty;
    public MigrationPhase Phase { get; set; }
    public bool Success { get; set; }
    public TimeSpan Duration { get; set; }
    public string? ErrorMessage { get; set; }
    public int RobocopyExitCode { get; set; }
}
