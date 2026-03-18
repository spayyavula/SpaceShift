using SpaceShift.Core.Models;

namespace SpaceShift.Core.Services;

public interface IMigrationEngine
{
    Task<MigrationResult> ExecutePhaseAsync(
        string scriptPath,
        string sourceDirectory,
        string targetDrive,
        string mode,
        IProgress<string> progress,
        CancellationToken ct);
}
