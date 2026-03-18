using SpaceShift.App.ViewModels;
using System.Windows.Controls;
using System.Windows.Input;

namespace SpaceShift.App.Views;

public partial class TargetDrivePage : Page
{
    private readonly TargetDriveViewModel _viewModel;

    public TargetDrivePage(TargetDriveViewModel viewModel)
    {
        InitializeComponent();
        _viewModel = viewModel;
        DataContext = viewModel;
    }

    private void DriveCard_Click(object sender, MouseButtonEventArgs e)
    {
        if (sender is System.Windows.FrameworkElement fe &&
            fe.DataContext is DriveCardItem card &&
            card.HasEnoughSpace)
        {
            _viewModel.SelectCard(card);
        }
    }
}
