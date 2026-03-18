using SpaceShift.App.ViewModels;
using System.Windows.Controls;

namespace SpaceShift.App.Views;

public partial class SelectPage : Page
{
    public SelectPage(SelectViewModel viewModel)
    {
        InitializeComponent();
        DataContext = viewModel;
    }
}
