using SpaceShift.Core.Models;

namespace SpaceShift.Core.KnowledgeBase;

public static class FolderClassifier
{
    // Rules ordered from most-specific to least-specific within each tier so
    // StartsWith matching picks up the narrowest rule first.
    private static readonly (string Prefix, FolderRiskLevel Level)[] _rules =
    [
        // --- DANGEROUS ---
        (@"AppData\Local\Microsoft",                   FolderRiskLevel.Dangerous),
        (@"AppData\Roaming\Microsoft",                 FolderRiskLevel.Dangerous),
        (@"AppData\Local\ConnectedDevicesPlatform",    FolderRiskLevel.Dangerous),
        (@"NTUSER.DAT",                                FolderRiskLevel.Dangerous),
        (@".ssh",                                      FolderRiskLevel.Dangerous),
        (@".gnupg",                                    FolderRiskLevel.Dangerous),

        // --- CACHE ---
        (@"AppData\Local\npm-cache",                   FolderRiskLevel.Cache),
        (@"AppData\Local\pip",                         FolderRiskLevel.Cache),
        (@"AppData\Local\uv",                          FolderRiskLevel.Cache),
        (@"AppData\Local\pypoetry",                    FolderRiskLevel.Cache),
        (@"AppData\Local\ms-playwright",               FolderRiskLevel.Cache),
        (@"AppData\Local\Temp",                        FolderRiskLevel.Cache),
        (@"AppData\Local\CrashDumps",                  FolderRiskLevel.Cache),

        // --- CAUTION ---
        (@"AppData\Local\Packages",                    FolderRiskLevel.Caution),
        (@"AppData\Local\Programs",                    FolderRiskLevel.Caution),
        (@"AppData\Local\Google",                      FolderRiskLevel.Caution),
        (@"AppData\Local\JetBrains",                   FolderRiskLevel.Caution),
        (@"AppData\Local\Zed",                         FolderRiskLevel.Caution),
        (@"AppData\Roaming\Code",                      FolderRiskLevel.Caution),
        (@"AppData\Roaming\npm",                       FolderRiskLevel.Caution),
        (@"AppData\Roaming\Cursor",                    FolderRiskLevel.Caution),

        // --- SAFE ---
        (@".vscode",                                   FolderRiskLevel.Safe),
        (@".cursor",                                   FolderRiskLevel.Safe),
        (@".claude",                                   FolderRiskLevel.Safe),
        (@".docker",                                   FolderRiskLevel.Safe),
        (@".config",                                   FolderRiskLevel.Safe),
        (@"Documents",                                 FolderRiskLevel.Safe),
        (@"Downloads",                                 FolderRiskLevel.Safe),
        (@"Music",                                     FolderRiskLevel.Safe),
        (@"Videos",                                    FolderRiskLevel.Safe),
        (@"Pictures",                                  FolderRiskLevel.Safe),
        (@"Desktop",                                   FolderRiskLevel.Safe),
        (@"Saved Games",                               FolderRiskLevel.Safe),
        (@"OneDrive",                                  FolderRiskLevel.Safe),
    ];

    private static readonly Dictionary<string, string> _descriptions = new(StringComparer.OrdinalIgnoreCase)
    {
        [@"AppData\Local\Microsoft"]                = "Core Windows and Microsoft app data — do not move",
        [@"AppData\Roaming\Microsoft"]              = "Roaming Microsoft settings — do not move",
        [@"AppData\Local\ConnectedDevicesPlatform"] = "Windows Connected Devices — system critical",
        [@"NTUSER.DAT"]                             = "Windows user registry hive — never move",
        [@".ssh"]                                   = "SSH keys and config — sensitive, do not move",
        [@".gnupg"]                                 = "GPG keys — sensitive, do not move",

        [@"AppData\Local\npm-cache"]                = "npm package cache — safe to clean",
        [@"AppData\Local\pip"]                      = "pip package cache — safe to clean",
        [@"AppData\Local\uv"]                       = "uv package cache — safe to clean",
        [@"AppData\Local\pypoetry"]                 = "Poetry cache — safe to clean",
        [@"AppData\Local\ms-playwright"]            = "Playwright browser binaries cache",
        [@"AppData\Local\Temp"]                     = "Windows temporary files — safe to clean",
        [@"AppData\Local\CrashDumps"]               = "Application crash dumps — safe to clean",

        [@"AppData\Local\Packages"]                 = "UWP / Store app packages",
        [@"AppData\Local\Programs"]                 = "User-installed applications",
        [@"AppData\Local\Google"]                   = "Google app data (Chrome, etc.)",
        [@"AppData\Local\JetBrains"]                = "JetBrains IDE caches and indexes",
        [@"AppData\Local\Zed"]                      = "Zed editor data",
        [@"AppData\Roaming\Code"]                   = "VS Code user settings and extensions",
        [@"AppData\Roaming\npm"]                    = "Globally installed npm packages",
        [@"AppData\Roaming\Cursor"]                 = "Cursor editor settings and extensions",

        [@".vscode"]                                = "VS Code workspace settings",
        [@".cursor"]                                = "Cursor workspace settings",
        [@".claude"]                                = "Claude AI workspace config",
        [@".docker"]                                = "Docker config and contexts",
        [@".config"]                                = "User application config files",
        [@"Documents"]                              = "User documents",
        [@"Downloads"]                              = "Downloaded files",
        [@"Music"]                                  = "Music library",
        [@"Videos"]                                 = "Video library",
        [@"Pictures"]                               = "Photo and image library",
        [@"Desktop"]                                = "Desktop files and shortcuts",
        [@"Saved Games"]                            = "Game save files",
        [@"OneDrive"]                               = "OneDrive synced files",
    };

    /// <summary>Returns the risk level for a folder given its path relative to the user profile.</summary>
    public static FolderRiskLevel Classify(string relativePath)
    {
        foreach (var (prefix, level) in _rules)
        {
            if (relativePath.StartsWith(prefix, StringComparison.OrdinalIgnoreCase))
                return level;
        }

        // Unknown AppData sub-folder -> Caution; anything else at top level -> Safe.
        return relativePath.StartsWith(@"AppData", StringComparison.OrdinalIgnoreCase)
            ? FolderRiskLevel.Caution
            : FolderRiskLevel.Safe;
    }

    /// <summary>Returns true when the folder is classified as a cache.</summary>
    public static bool IsCache(string relativePath) =>
        Classify(relativePath) == FolderRiskLevel.Cache;

    /// <summary>Returns a human-readable description for the folder.</summary>
    public static string GetDescription(string relativePath)
    {
        foreach (var (prefix, _) in _rules)
        {
            if (relativePath.StartsWith(prefix, StringComparison.OrdinalIgnoreCase)
                && _descriptions.TryGetValue(prefix, out var desc))
                return desc;
        }

        return relativePath.StartsWith(@"AppData", StringComparison.OrdinalIgnoreCase)
            ? "AppData folder — review before moving"
            : "User folder";
    }
}
