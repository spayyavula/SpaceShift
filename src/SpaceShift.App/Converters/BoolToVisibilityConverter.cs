using System.Globalization;
using System.Windows;
using System.Windows.Data;

namespace SpaceShift.App.Converters;

/// <summary>
/// Converts a bool to <see cref="Visibility"/>.
/// Set <see cref="Invert"/> = true for inverse behaviour (false → Visible).
/// </summary>
[ValueConversion(typeof(bool), typeof(Visibility))]
public sealed class BoolToVisibilityConverter : IValueConverter
{
    public bool Invert { get; set; }

    public object Convert(object value, Type targetType, object parameter, CultureInfo culture)
    {
        bool flag = value is true;
        if (Invert) flag = !flag;
        return flag ? Visibility.Visible : Visibility.Collapsed;
    }

    public object ConvertBack(object value, Type targetType, object parameter, CultureInfo culture)
    {
        bool visible = value is Visibility v && v == Visibility.Visible;
        return Invert ? !visible : visible;
    }
}
