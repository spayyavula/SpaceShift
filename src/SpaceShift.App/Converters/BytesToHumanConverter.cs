using System.Globalization;
using System.Windows.Data;

namespace SpaceShift.App.Converters;

/// <summary>
/// Converts a long byte count to a human-readable string such as "3.57 GB", "761 MB", "134 KB".
/// </summary>
[ValueConversion(typeof(long), typeof(string))]
public sealed class BytesToHumanConverter : IValueConverter
{
    public object Convert(object value, Type targetType, object parameter, CultureInfo culture)
    {
        if (value is not long bytes) return "—";
        return FormatBytes(bytes);
    }

    public object ConvertBack(object value, Type targetType, object parameter, CultureInfo culture)
        => Binding.DoNothing;

    public static string FormatBytes(long bytes)
    {
        if (bytes < 0) return "—";
        if (bytes < 1_024L)          return $"{bytes} B";
        if (bytes < 1_048_576L)      return $"{bytes / 1_024.0:F2} KB";
        if (bytes < 1_073_741_824L)  return $"{bytes / 1_048_576.0:F2} MB";
        return $"{bytes / 1_073_741_824.0:F2} GB";
    }
}
