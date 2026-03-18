using CommunityToolkit.Mvvm.ComponentModel;
using System.Security.Principal;

namespace SpaceShift.App.ViewModels;

public partial class WelcomeViewModel : ObservableObject, INavigatedTo
{
    private readonly WizardContext _ctx;

    [ObservableProperty] private bool   _isAdmin;
    [ObservableProperty] private string _userProfilePath = string.Empty;
    [ObservableProperty] private string _osVersion       = string.Empty;
    [ObservableProperty] private string _adminStatusText = string.Empty;

    public WelcomeViewModel(WizardContext ctx)
    {
        _ctx = ctx;
    }

    public void OnNavigatedTo()
    {
        using var identity = WindowsIdentity.GetCurrent();
        var principal      = new WindowsPrincipal(identity);
        IsAdmin            = principal.IsInRole(WindowsBuiltInRole.Administrator);
        _ctx.IsAdmin       = IsAdmin;

        AdminStatusText  = IsAdmin
            ? "Running as Administrator  ✓"
            : "Not running as Administrator  ✗";

        UserProfilePath = _ctx.UserProfilePath;
        OsVersion       = Environment.OSVersion.VersionString;
    }
}
