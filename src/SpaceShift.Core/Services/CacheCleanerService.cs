using System.Diagnostics;
using SpaceShift.Core.Models;

namespace SpaceShift.Core.Services;

public class CacheCleanerService : ICacheCleanerService
{
    private readonly IFolderScanner _folderScanner;

    public CacheCleanerService(IFolderScanner folderScanner)
    {
        _folderScanner = folderScanner;
    }

    public async Task<List<UserFolder>> PreviewAsync(string profilePath)
    {
        var all = await _folderScanner.ScanProfileAsync(profilePath);
        return all.Where(f => f.IsCache).ToList();
    }

    public async Task<bool> CleanAsync(
        string scriptPath,
        IProgress<string> progress,
        CancellationToken ct)
    {
        try
        {
            var args = $"-NoProfile -ExecutionPolicy Bypass -File \"{scriptPath}\" -DoClean";
            progress?.Report($"Running: powershell.exe {args}");

            var psi = new ProcessStartInfo
            {
                FileName = "powershell.exe",
                Arguments = args,
                UseShellExecute = false,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                CreateNoWindow = true,
            };

            using var proc = new Process { StartInfo = psi };

            proc.OutputDataReceived += (_, e) =>
            {
                if (!string.IsNullOrWhiteSpace(e.Data))
                    progress?.Report(e.Data);
            };

            proc.ErrorDataReceived += (_, e) =>
            {
                if (!string.IsNullOrWhiteSpace(e.Data))
                    progress?.Report($"[ERROR] {e.Data}");
            };

            proc.Start();
            proc.BeginOutputReadLine();
            proc.BeginErrorReadLine();

            await Task.Run(() =>
            {
                while (!proc.HasExited)
                {
                    if (ct.IsCancellationRequested)
                    {
                        try { proc.Kill(entireProcessTree: true); } catch { }
                        ct.ThrowIfCancellationRequested();
                    }
                    Thread.Sleep(200);
                }
            }, ct);

            return proc.ExitCode == 0;
        }
        catch (OperationCanceledException)
        {
            progress?.Report("Cache cleaning was cancelled.");
            return false;
        }
        catch (Exception ex)
        {
            progress?.Report($"[ERROR] Cache cleaning failed: {ex.Message}");
            return false;
        }
    }
}
