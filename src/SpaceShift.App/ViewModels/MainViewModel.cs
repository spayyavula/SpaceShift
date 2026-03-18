using CommunityToolkit.Mvvm.ComponentModel;
using CommunityToolkit.Mvvm.Input;
using SpaceShift.App.Views;
using System.Diagnostics;
using System.Windows;
using System.Windows.Controls;

namespace SpaceShift.App.ViewModels;

public class NavigationEventArgs(Page page) : EventArgs
{
    public Page Page { get; } = page;
}

public partial class StepInfo : ObservableObject
{
    public int StepNumber { get; init; }
    public string Label    { get; init; } = string.Empty;
    public string Subtitle { get; init; } = string.Empty;

    [ObservableProperty] private bool _isActive;
    [ObservableProperty] private bool _isCompleted;
}

public partial class MainViewModel : ObservableObject
{
    private readonly IServiceProvider _services;
    private Frame? _frame;
    private readonly List<Page> _pages = [];

    public event EventHandler<NavigationEventArgs>? NavigationRequested;

    // ── Step sidebar data ─────────────────────────────────────────────────────

    public List<StepInfo> Steps { get; } =
    [
        new() { StepNumber = 1, Label = "Welcome",  Subtitle = "Get started"       },
        new() { StepNumber = 2, Label = "Scan",     Subtitle = "Discover folders"  },
        new() { StepNumber = 3, Label = "Select",   Subtitle = "Choose folders"    },
        new() { StepNumber = 4, Label = "Drive",    Subtitle = "Pick destination"  },
        new() { StepNumber = 5, Label = "Action",   Subtitle = "Choose operation"  },
        new() { StepNumber = 6, Label = "Progress", Subtitle = "Migration running" },
        new() { StepNumber = 7, Label = "Summary",  Subtitle = "All done"          },
    ];

    // ── Observable state ──────────────────────────────────────────────────────

    [ObservableProperty]
    [NotifyPropertyChangedFor(nameof(CurrentStepTitle))]
    [NotifyPropertyChangedFor(nameof(ShowBack))]
    [NotifyPropertyChangedFor(nameof(ShowCancel))]
    [NotifyPropertyChangedFor(nameof(NextButtonLabel))]
    private int _currentPageIndex;

    public string CurrentStepTitle => Steps.Count > CurrentPageIndex
        ? Steps[CurrentPageIndex].Label
        : string.Empty;

    public bool ShowBack   => CurrentPageIndex > 0 && CurrentPageIndex < Steps.Count - 1;
    public bool ShowCancel => CurrentPageIndex > 0 && CurrentPageIndex < Steps.Count - 1;

    public string NextButtonLabel => CurrentPageIndex switch
    {
        0 => "Get Started  →",
        5 => "Running…",
        6 => "Finish",
        _ => "Next  →"
    };

    // ── Commands ──────────────────────────────────────────────────────────────

    [RelayCommand(CanExecute = nameof(CanGoNext))]
    private void Next()
    {
        // On Summary page (last page), Finish closes the app
        if (CurrentPageIndex >= _pages.Count - 1)
        {
            Application.Current.Shutdown();
            return;
        }

        // Mark current step completed
        Steps[CurrentPageIndex].IsCompleted = true;
        Steps[CurrentPageIndex].IsActive    = false;

        CurrentPageIndex++;
        NavigateToCurrentPage();
    }

    private bool _isBusy;

    /// <summary>Pages call this to disable/enable the Next button during async work.</summary>
    public void SetBusy(bool busy)
    {
        _isBusy = busy;
        Application.Current.Dispatcher.Invoke(() => NextCommand.NotifyCanExecuteChanged());
    }

    private bool CanGoNext() => NextButtonLabel != "Running…" && !_isBusy;

    /// <summary>Restarts the wizard from the Select page so user can migrate more folders.</summary>
    public void RestartFromSelect()
    {
        Application.Current.Dispatcher.Invoke(() =>
        {
            // Reset steps 2-6
            for (int i = 2; i < Steps.Count; i++)
            {
                Steps[i].IsCompleted = false;
                Steps[i].IsActive = false;
            }
            CurrentPageIndex = 2; // Select page
            NavigateToCurrentPage();
        });
    }

    [RelayCommand(CanExecute = nameof(CanGoBack))]
    private void Back()
    {
        if (CurrentPageIndex <= 0) return;
        Steps[CurrentPageIndex].IsActive    = false;
        Steps[CurrentPageIndex].IsCompleted = false;
        CurrentPageIndex--;
        Steps[CurrentPageIndex].IsCompleted = false;
        NavigateToCurrentPage();
    }

    private bool CanGoBack() => CurrentPageIndex > 0 && CurrentPageIndex < Steps.Count - 1;

    [RelayCommand]
    private void Cancel()
    {
        var result = MessageBox.Show(
            "Are you sure you want to cancel? Any in-progress migration will be stopped.",
            "Cancel SpaceShift",
            MessageBoxButton.YesNo,
            MessageBoxImage.Question);

        if (result == MessageBoxResult.Yes)
            Application.Current.Shutdown();
    }

    // ── Constructor & init ────────────────────────────────────────────────────

    public MainViewModel(IServiceProvider services)
    {
        _services = services;
    }

    public void Initialize(Frame frame)
    {
        _frame = frame;

        // Resolve all pages from DI
        _pages.Add(_services.GetService(typeof(WelcomePage))  as Page ?? throw new InvalidOperationException());
        _pages.Add(_services.GetService(typeof(ScanPage))     as Page ?? throw new InvalidOperationException());
        _pages.Add(_services.GetService(typeof(SelectPage))   as Page ?? throw new InvalidOperationException());
        _pages.Add(_services.GetService(typeof(TargetDrivePage)) as Page ?? throw new InvalidOperationException());
        _pages.Add(_services.GetService(typeof(ActionPage))   as Page ?? throw new InvalidOperationException());
        _pages.Add(_services.GetService(typeof(ProgressPage)) as Page ?? throw new InvalidOperationException());
        _pages.Add(_services.GetService(typeof(SummaryPage))  as Page ?? throw new InvalidOperationException());

        CurrentPageIndex = 0;
        NavigateToCurrentPage();
    }

    // ── Navigation helpers ────────────────────────────────────────────────────

    private void NavigateToCurrentPage()
    {
        // Update sidebar active state
        for (int i = 0; i < Steps.Count; i++)
            Steps[i].IsActive = i == CurrentPageIndex;

        NextCommand.NotifyCanExecuteChanged();
        BackCommand.NotifyCanExecuteChanged();

        var page = _pages[CurrentPageIndex];

        // Notify page ViewModel of navigation (if it implements INavigatedTo)
        if (page.DataContext is INavigatedTo navigable)
        {
            try
            {
                navigable.OnNavigatedTo();
            }
            catch (Exception ex)
            {
                Debug.WriteLine($"[MainViewModel] OnNavigatedTo failed for page index {CurrentPageIndex}: {ex}");
                MessageBox.Show(
                    $"Failed to load page: {ex.Message}\n\nSee debug output for details.",
                    "Navigation Error",
                    MessageBoxButton.OK,
                    MessageBoxImage.Error);
            }
        }

        NavigationRequested?.Invoke(this, new NavigationEventArgs(page));
    }

    /// <summary>Called by ProgressPage ViewModel when migration completes.</summary>
    public void AdvanceToSummary()
    {
        Application.Current.Dispatcher.Invoke(() =>
        {
            Steps[CurrentPageIndex].IsCompleted = true;
            Steps[CurrentPageIndex].IsActive    = false;
            CurrentPageIndex = 6; // Summary
            NavigateToCurrentPage();
        });
    }

    /// <summary>Called by ProgressPage to lock the Next button while running.</summary>
    public void SetNextEnabled(bool enabled)
    {
        Application.Current.Dispatcher.Invoke(() =>
            NextCommand.NotifyCanExecuteChanged());
    }
}

/// <summary>Implemented by page ViewModels that need notification when they become active.</summary>
public interface INavigatedTo
{
    void OnNavigatedTo();
}
