using SpaceShift.Core.Models;

namespace SpaceShift.Core.Services;

public interface ICacheCleanerService
{
    Task<List<UserFolder>> PreviewAsync(string profilePath);
    Task<bool> CleanAsync(string scriptPath, IProgress<string> progress, CancellationToken ct);
}
