using SpaceShift.App.ViewModels;
using System.Windows.Controls;

namespace SpaceShift.App.Views;

public partial class WelcomePage : Page
{
    public WelcomePage(WelcomeViewModel viewModel)
    {
        InitializeComponent();
        DataContext = viewModel;
    }
}
