using NativeDesign = Hermes.Core.Settings.NativeDesign;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace InkBot.Shell;

/// The templates in App.xaml share a 24×24 grid. Each button gets its own canvas
/// and uses the same live theme brush as the surrounding labels.
internal static class InkGlyph
{
    public static Viewbox Sidebar() => Make("InkSidebarGlyph", NativeDesign.IconSmall);
    public static Viewbox Settings() => Make("InkSettingsGlyph", NativeDesign.IconSmall);
    public static Viewbox Add() => Make("InkAddGlyph", NativeDesign.IconSmall);
    public static Viewbox Search(double size) => Make("InkSearchGlyph", size, quiet: true);
    public static Viewbox Compose(double size, bool quiet = false) => Make("InkComposeGlyph", size, quiet);

    private static Viewbox Make(string key, double size, bool quiet = false)
    {
        var template = (DataTemplate)Application.Current.Resources[key];
        var canvas = (Canvas)template.LoadContent();
        canvas.DataContext = ThemeBrushes.Get(quiet ? "InkBotLabel2Brush" : "InkBotLabelBrush");
        return new Viewbox
        {
            Child = canvas,
            Width = size,
            Height = size,
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center,
            IsHitTestVisible = false,
        };
    }
}
