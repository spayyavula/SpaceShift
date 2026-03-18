using CommunityToolkit.Mvvm.ComponentModel;
using CommunityToolkit.Mvvm.Input;
using SpaceShift.Core.Models;
using System.Collections.ObjectModel;
using System.Windows;

namespace SpaceShift.App.ViewModels;

public partial class SummaryViewModel : ObservableObject, INavigatedTo
{
    private readonly WizardContext _ctx;
    private readonly MainViewModel _main;

    public ObservableCollection<MigrationResult> Results { get; } = [];

    [ObservableProperty] private bool   _overallSuccess;
    [ObservableProperty] private string _bannerTitle    = string.Empty;
    [ObservableProperty] private string _bannerMessage  = string.Empty;
    [ObservableProperty] private int    _successCount;
    [ObservableProperty] private int    _failureCount;
    [ObservableProperty] private bool   _hasFailures;
    [ObservableProperty] private string _whatHappenedText = string.Empty;

    // MigrationResult has no BytesMoved or OldFolderPath in Core — derive from folder sizes
    [ObservableProperty] private long _totalSpaceFreed;

    public SummaryViewModel(WizardContext ctx, MainViewModel main)
    {
        _ctx = ctx;
        _main = main;
    }

    public void OnNavigatedTo()
    {
        Results.Clear();
        foreach (var r in _ctx.Results) Results.Add(r);

        SuccessCount = Results.Count(r => r.Success);
        FailureCount = Results.Count(r => !r.Success);
        HasFailures  = FailureCount > 0;
        OverallSuccess = FailureCount == 0;

        // Estimate space freed from the selected + cache folders that succeeded
        var succeededPaths = Results
            .Where(r => r.Success)
            .Select(r => r.FolderPath)
            .ToHashSet(StringComparer.OrdinalIgnoreCase);

        TotalSpaceFreed = _ctx.SelectedFolders
            .Where(f => succeededPaths.Contains(f.FullPath))
            .Sum(f => f.SizeBytes)
            + _ctx.CacheFolders
            .Where(f => succeededPaths.Contains(f.FullPath))
            .Sum(f => f.SizeBytes);

        if (OverallSuccess)
        {
            BannerTitle   = "Migration Complete!";
            BannerMessage = $"Successfully processed {SuccessCount} folder(s). Your C: drive now has more space.";
        }
        else if (SuccessCount > 0)
        {
            BannerTitle   = "Partially Complete";
            BannerMessage = $"{SuccessCount} succeeded, {FailureCount} failed. Check the details below.";
        }
        else
        {
            BannerTitle   = "Migration Failed";
            BannerMessage = "All operations failed. Your files are unchanged — nothing was moved.";
        }

        WhatHappenedText = BuildWhatHappenedText();
    }

    private string BuildWhatHappenedText()
    {
        var lines = new List<string>();

        if (SuccessCount > 0)
        {
            lines.Add($"• {SuccessCount} folder(s) were moved to {_ctx.TargetDrive?.Letter}: and replaced with directory junctions.");
            lines.Add("• Apps and programs will find these folders exactly where they expect them.");
            lines.Add("• A backup copy (ending in .old) was kept on your C: drive for safety.");
        }

        if (_ctx.CleanCaches)
            lines.Add("• Cache folders were deleted. They will rebuild automatically when you use those apps.");

        if (HasFailures)
            lines.Add($"• {FailureCount} folder(s) failed — your originals are untouched and safe.");

        return string.Join(Environment.NewLine, lines);
    }

    [RelayCommand]
    private void Finish() => Application.Current.Shutdown();

    [RelayCommand]
    private void MigrateMore() => _main.RestartFromSelect();
}
