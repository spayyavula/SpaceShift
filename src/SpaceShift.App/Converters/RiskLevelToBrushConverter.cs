using SpaceShift.Core.Models;
using System.Globalization;
using System.Windows.Data;
using System.Windows.Media;

namespace SpaceShift.App.Converters;

/// <summary>
/// Converts a <see cref="FolderRiskLevel"/> to a <see cref="SolidColorBrush"/>.
/// </summary>
[ValueConversion(typeof(FolderRiskLevel), typeof(SolidColorBrush))]
public sealed class RiskLevelToBrushConverter : IValueConverter
{
    private static readonly SolidColorBrush SafeBrush      = new(Color.FromRgb(0x4C, 0xAF, 0x50)); // #4CAF50
    private static readonly SolidColorBrush CautionBrush   = new(Color.FromRgb(0xFF, 0xC1, 0x07)); // #FFC107
    private static readonly SolidColorBrush DangerBrush    = new(Color.FromRgb(0xF4, 0x43, 0x36)); // #F44336
    private static readonly SolidColorBrush CacheBrush     = new(Color.FromRgb(0x21, 0x96, 0xF3)); // #2196F3
    private static readonly SolidColorBrush DefaultBrush   = new(Color.FromRgb(0x90, 0xA4, 0xAE)); // #90A4AE

    public object Convert(object value, Type targetType, object parameter, CultureInfo culture)
    {
        return value is FolderRiskLevel level ? level switch
        {
            FolderRiskLevel.Safe      => SafeBrush,
            FolderRiskLevel.Caution   => CautionBrush,
            FolderRiskLevel.Dangerous => DangerBrush,
            FolderRiskLevel.Cache     => CacheBrush,
            _                         => DefaultBrush
        } : DefaultBrush;
    }

    public object ConvertBack(object value, Type targetType, object parameter, CultureInfo culture)
        => Binding.DoNothing;
}
