using SpaceShift.Core.Models;

namespace SpaceShift.Core.Services;

public interface IFolderScanner
{
    Task<List<UserFolder>> ScanProfileAsync(string profilePath);
}
