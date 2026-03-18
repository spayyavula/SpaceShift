using SpaceShift.Core.KnowledgeBase;
using SpaceShift.Core.Models;

namespace SpaceShift.Core.Services;

public class FolderScanner : IFolderScanner
{
    private const long MinSizeBytes = 1_048_576L; // 1 MB

    public async Task<List<UserFolder>> ScanProfileAsync(string profilePath)
    {
        var results = new List<UserFolder>();

        await Task.Run(() =>
        {
            var profileDir = new DirectoryInfo(profilePath);
            if (!profileDir.Exists)
                return;

            // Collect directories to scan: top-level + AppData\Local and AppData\Roaming first-level subs
            var dirsToScan = new List<(DirectoryInfo Dir, string RelativePath)>();

            foreach (var dir in SafeEnumerateDirectories(profileDir))
            {
                string rel = dir.Name;
                dirsToScan.Add((dir, rel));

                // Expand AppData\Local and AppData\Roaming one level deep
                if (dir.Name.Equals("AppData", StringComparison.OrdinalIgnoreCase))
                {
                    foreach (var subTier in SafeEnumerateDirectories(dir))
                    {
                        if (!subTier.Name.Equals("Local", StringComparison.OrdinalIgnoreCase) &&
                            !subTier.Name.Equals("Roaming", StringComparison.OrdinalIgnoreCase))
                            continue;

                        foreach (var leaf in SafeEnumerateDirectories(subTier))
                        {
                            string leafRel = Path.Combine("AppData", subTier.Name, leaf.Name);
                            dirsToScan.Add((leaf, leafRel));
                        }
                    }
                }
            }

            foreach (var (dir, relativePath) in dirsToScan)
            {
                // Skip reparse points (junctions / symlinks)
                if (dir.Attributes.HasFlag(FileAttributes.ReparsePoint))
                    continue;

                long size = CalculateDirectorySize(dir);
                if (size < MinSizeBytes)
                    continue;

                var riskLevel = FolderClassifier.Classify(relativePath);
                var folder = new UserFolder
                {
                    Name = dir.Name,
                    FullPath = dir.FullName,
                    RelativePath = relativePath,
                    SizeBytes = size,
                    RiskLevel = riskLevel,
                    IsCache = FolderClassifier.IsCache(relativePath),
                    IsSelected = false,
                    Description = FolderClassifier.GetDescription(relativePath),
                    Phase = MigrationPhase.Pending
                };

                results.Add(folder);
            }
        });

        results.Sort((a, b) => b.SizeBytes.CompareTo(a.SizeBytes));
        return results;
    }

    private static long CalculateDirectorySize(DirectoryInfo dir)
    {
        long total = 0;
        try
        {
            foreach (var file in dir.EnumerateFiles("*", new EnumerationOptions
            {
                RecurseSubdirectories = true,
                IgnoreInaccessible = true,
                AttributesToSkip = FileAttributes.ReparsePoint
            }))
            {
                try { total += file.Length; }
                catch { /* skip files we cannot read */ }
            }
        }
        catch { /* skip directories we cannot access */ }
        return total;
    }

    private static IEnumerable<DirectoryInfo> SafeEnumerateDirectories(DirectoryInfo dir)
    {
        try
        {
            return dir.EnumerateDirectories();
        }
        catch
        {
            return Enumerable.Empty<DirectoryInfo>();
        }
    }
}
