using SpaceShift.App.ViewModels;
using System.Windows.Controls;
using System.Windows.Input;

namespace SpaceShift.App.Views;

public partial class ActionPage : Page
{
    private readonly ActionViewModel _viewModel;

    public ActionPage(ActionViewModel viewModel)
    {
        InitializeComponent();
        _viewModel = viewModel;
        DataContext = viewModel;
    }

    private void ActionCard_Click(object sender, MouseButtonEventArgs e)
    {
        if (sender is System.Windows.FrameworkElement fe &&
            fe.DataContext is ActionCardItem card)
        {
            _viewModel.SelectActionCommand.Execute(card);
        }
    }
}
