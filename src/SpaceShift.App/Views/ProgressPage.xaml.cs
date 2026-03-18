using SpaceShift.App.ViewModels;
using System.Collections.Specialized;
using System.Windows.Controls;

namespace SpaceShift.App.Views;

public partial class ProgressPage : Page
{
    private readonly ProgressViewModel _viewModel;

    public ProgressPage(ProgressViewModel viewModel)
    {
        InitializeComponent();
        _viewModel = viewModel;
        DataContext = viewModel;

        // Auto-scroll log to bottom when new lines are added
        ((INotifyCollectionChanged)viewModel.LogLines).CollectionChanged += OnLogLinesChanged;
    }

    private void OnLogLinesChanged(object? sender, NotifyCollectionChangedEventArgs e)
    {
        Dispatcher.InvokeAsync(() => LogScrollViewer.ScrollToEnd());
    }
}
