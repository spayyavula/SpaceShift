using SpaceShift.App.ViewModels;
using System.Windows.Controls;

namespace SpaceShift.App.Views;

public partial class SummaryPage : Page
{
    public SummaryPage(SummaryViewModel viewModel)
    {
        InitializeComponent();
        DataContext = viewModel;
    }
}
