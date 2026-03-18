using SpaceShift.Core.Models;
using System.Globalization;
using System.Windows.Data;

namespace SpaceShift.App.Converters;

/// <summary>
/// Converts a <see cref="MigrationPhase"/> enum value to a display string.
/// </summary>
[ValueConversion(typeof(MigrationPhase), typeof(string))]
public sealed class PhaseToStringConverter : IValueConverter
{
    public object Convert(object value, Type targetType, object parameter, CultureInfo culture)
    {
        return value is MigrationPhase phase ? phase switch
        {
            MigrationPhase.Pending    => "Pending",
            MigrationPhase.Copying    => "Copying…",
            MigrationPhase.Verifying  => "Verifying…",
            MigrationPhase.Switching  => "Switching…",
            MigrationPhase.Complete   => "Done",
            MigrationPhase.Failed     => "Failed",
            MigrationPhase.RolledBack => "Rolled Back",
            _                         => phase.ToString()
        } : string.Empty;
    }

    public object ConvertBack(object value, Type targetType, object parameter, CultureInfo culture)
        => Binding.DoNothing;
}
