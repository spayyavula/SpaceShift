using SpaceShift.App.ViewModels;
using System.Windows.Controls;

namespace SpaceShift.App.Views;

public partial class ScanPage : Page
{
    public ScanPage(ScanViewModel viewModel)
    {
        InitializeComponent();
        DataContext = viewModel;
    }
}
