# SpaceShift

**Free up your C: drive by safely moving folders to another drive.**

SpaceShift is a Windows desktop wizard that migrates user profile folders (from `C:\Users\<you>`) to a secondary drive (D:, E:, etc.) using robocopy and NTFS directory junctions. Your apps keep working seamlessly — they find files exactly where they expect them.

![Windows](https://img.shields.io/badge/Windows-10%2F11-blue?logo=windows)
![License](https://img.shields.io/badge/License-MIT-green)
![.NET](https://img.shields.io/badge/.NET-8.0-purple)

---

## Features

- **Smart Scanner** — Automatically detects folders in your profile, classifies them by risk level (Safe / Caution / Dangerous / Cache)
- **Cache Cleaner** — Identifies and deletes regeneratable caches (npm, pip, poetry, Temp, etc.) for instant space savings
- **Safe Migration** — Copies folders with robocopy, verifies integrity, then creates transparent NTFS junctions
- **One-Click Rollback** — If anything goes wrong, the original `.old` backup is right there
- **No Reboot Required** — Single-directory mode doesn't need Safe Mode or restarts
- **Dark Theme UI** — Modern wizard interface with step-by-step guidance

## How It Works

```
C:\Users\you\AppData\Local\Programs  (3.57 GB on C:)
        ↓ Copy (robocopy)
E:\Users\you\AppData\Local\Programs  (copy on E:)
        ↓ Verify (file count + size match)
C:\Users\you\AppData\Local\Programs  →  E:\Users\you\AppData\Local\Programs
        (junction — apps see no difference)
```

Your programs, games, and tools continue working without any configuration changes.

## Download

1. Download the latest release from the [Releases](../../releases) page
2. Extract the ZIP anywhere
3. Right-click `SpaceShift.exe` → **Run as administrator**
4. Follow the 7-step wizard

**No installation required.** No .NET runtime needed — everything is bundled.

## Wizard Steps

| Step | What Happens |
|---|---|
| 1. Welcome | Checks admin privileges, shows system info |
| 2. Scan | Analyzes your user profile folders and sizes |
| 3. Select | Pick which folders to move (color-coded by risk) |
| 4. Drive | Choose destination drive (shows free space) |
| 5. Action | Clean caches, move folders, or both |
| 6. Progress | Real-time Copy → Verify → Switch per folder |
| 7. Summary | Results, space freed, option to migrate more |

## What's Safe to Move?

| Risk Level | Examples | Recommendation |
|---|---|---|
| **Safe** (green) | `.vscode`, `.cursor`, `.docker`, Documents, Downloads | Move freely |
| **Caution** (yellow) | `AppData\Local\Programs`, `AppData\Roaming\Code`, `AppData\Local\Google` | Move with apps closed |
| **Cache** (blue) | `npm-cache`, `pip`, `pypoetry`, `Temp`, `CrashDumps` | Just delete — they regenerate |
| **Dangerous** (red) | `AppData\Local\Microsoft`, `NTUSER.DAT`, `.ssh` | Never move |

## Requirements

- Windows 10 or 11
- Administrator privileges
- A secondary drive (D:, E:, etc.) with enough free space

## Rollback

If something goes wrong after migration:

```powershell
# Using the included PowerShell script:
.\scripts\Move-UsersFolder.ps1 -SourceDirectory "C:\Users\you\AppData\Local\Programs" -Mode Rollback -TargetDrive E
```

Or simply rename the `.old` backup folder back to its original name.

## Building from Source

```bash
# Clone the repo
git clone https://github.com/YOUR_USERNAME/SpaceShift.git
cd SpaceShift

# Build
dotnet build SpaceShift.sln

# Run (requires admin)
dotnet run --project src/SpaceShift.App/SpaceShift.App.csproj

# Publish self-contained
dotnet publish src/SpaceShift.App/SpaceShift.App.csproj -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -p:EnableCompressionInSingleFile=true -o publish
```

## Tech Stack

- **C# / WPF** (.NET 8) — Desktop UI with MVVM architecture
- **PowerShell** — Migration engine (robocopy + junction management)
- **Robocopy** — Reliable file copying with retry and multi-threading
- **NTFS Junctions** — Transparent directory redirection

## License

MIT License — free to use, modify, and distribute.

## Contributing

Contributions welcome! Please open an issue first to discuss what you'd like to change.

---

*Built with the help of Claude Code by Anthropic.*
