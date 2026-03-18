using System.Diagnostics;
using SpaceShift.Core.Models;

namespace SpaceShift.Core.Services;

public class MigrationEngine : IMigrationEngine
{
    public async Task<MigrationResult> ExecutePhaseAsync(
        string scriptPath,
        string sourceDirectory,
        string targetDrive,
        string mode,
        IProgress<string> progress,
        CancellationToken ct)
    {
        var started = DateTime.UtcNow;
        var result = new MigrationResult
        {
            FolderPath = sourceDirectory,
            Phase = MigrationPhase.Copying
        };

        // Strip colon from drive letter if present (script expects just "E", not "E:")
        targetDrive = targetDrive.TrimEnd(':');

        var args = $"-NoProfile -ExecutionPolicy Bypass -File \"{scriptPath}\" " +
                   $"-SourceDirectory \"{sourceDirectory}\" " +
                   $"-TargetDrive {targetDrive} " +
                   $"-Mode {mode} " +
                   $"-AutoConfirm";

        progress?.Report($"Running: powershell.exe {args}");

        try
        {
            var allOutput = new List<string>();

            var psi = new ProcessStartInfo
            {
                FileName = "powershell.exe",
                Arguments = args,
                UseShellExecute = false,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                CreateNoWindow = true,
                WorkingDirectory = Path.GetDirectoryName(scriptPath) ?? Environment.CurrentDirectory,
            };

            using var proc = new Process { StartInfo = psi };

            proc.OutputDataReceived += (_, e) =>
            {
                if (!string.IsNullOrWhiteSpace(e.Data))
                {
                    allOutput.Add(e.Data);
                    progress?.Report(e.Data);
                }
            };

            proc.ErrorDataReceived += (_, e) =>
            {
                if (!string.IsNullOrWhiteSpace(e.Data))
                {
                    allOutput.Add($"[ERROR] {e.Data}");
                    progress?.Report($"[ERROR] {e.Data}");
                }
            };

            proc.Start();
            proc.BeginOutputReadLine();
            proc.BeginErrorReadLine();

            // Wait for process to exit, with cancellation support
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

            int exitCode = proc.ExitCode;
            result.RobocopyExitCode = exitCode;

            progress?.Report($"Process exited with code: {exitCode}");

            // Determine success from output content
            bool outputIndicatesSuccess = allOutput.Any(line =>
                line.Contains("SUCCESSFULLY", StringComparison.OrdinalIgnoreCase) ||
                line.Contains("VERIFICATION PASSED", StringComparison.OrdinalIgnoreCase) ||
                line.Contains("completed SUCCESSFULLY", StringComparison.OrdinalIgnoreCase) ||
                line.Contains("Copy phase completed SUCCESSFULLY", StringComparison.OrdinalIgnoreCase));

            bool outputIndicatesFailure = allOutput.Any(line =>
                line.Contains("ABORTING", StringComparison.OrdinalIgnoreCase) ||
                line.Contains("FAILED to rename", StringComparison.OrdinalIgnoreCase) ||
                line.Contains("FAILED to create junction", StringComparison.OrdinalIgnoreCase) ||
                line.Contains("PRE-FLIGHT FAILED", StringComparison.OrdinalIgnoreCase));

            // For Copy mode: robocopy exit codes 0-7 are OK, script also logs success
            // For Verify mode: script logs "VERIFICATION PASSED"
            // For Switch mode: script logs "SWITCH COMPLETED SUCCESSFULLY"
            if (outputIndicatesSuccess && !outputIndicatesFailure)
            {
                result.Success = true;
                result.Phase = MigrationPhase.Complete;
            }
            else if (outputIndicatesFailure)
            {
                result.Success = false;
                result.Phase = MigrationPhase.Failed;
                result.ErrorMessage = allOutput.LastOrDefault(l =>
                    l.Contains("FAILED", StringComparison.OrdinalIgnoreCase) ||
                    l.Contains("ABORT", StringComparison.OrdinalIgnoreCase))
                    ?? "Migration phase failed";
            }
            else
            {
                // No clear markers — check exit code (0 = success for non-robocopy scripts)
                // For Copy phase, robocopy exit codes 0-3 are success
                bool isCopyPhase = mode.Equals("Copy", StringComparison.OrdinalIgnoreCase);
                if (isCopyPhase)
                {
                    // The script itself exits 0 even if robocopy had minor issues
                    result.Success = exitCode == 0;
                }
                else
                {
                    result.Success = exitCode == 0;
                }
                result.Phase = result.Success ? MigrationPhase.Complete : MigrationPhase.Failed;
                if (!result.Success)
                    result.ErrorMessage = $"Process exited with code {exitCode}";
            }

            progress?.Report($"Phase result: {(result.Success ? "SUCCESS" : "FAILED")} - {result.ErrorMessage ?? "OK"}");
        }
        catch (OperationCanceledException)
        {
            result.Success = false;
            result.Phase = MigrationPhase.Failed;
            result.ErrorMessage = "Operation was cancelled.";
        }
        catch (Exception ex)
        {
            result.Success = false;
            result.Phase = MigrationPhase.Failed;
            result.ErrorMessage = $"Unexpected error: {ex.Message}";
            progress?.Report($"[FATAL] {ex.GetType().Name}: {ex.Message}");
        }
        finally
        {
            result.Duration = DateTime.UtcNow - started;
        }

        return result;
    }
}
