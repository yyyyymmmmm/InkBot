using Hermes.Core.Attachments;
using Microsoft.UI;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Windows.Foundation;
using Color = Windows.UI.Color;
using ShapePath = Microsoft.UI.Xaml.Shapes.Path;

namespace InkBot.Features;

internal static class FileIcon
{
    internal static Viewbox Create(string name, double size)
    {
        var (extension, tone) = MediaKinds.FileIcon(name);
        var (top, bottom) = tone switch
        {
            FileIconTone.Red => (Rgb(0xff875f), Rgb(0xff5069)),
            FileIconTone.Green => (Rgb(0x99de6f), Rgb(0x5fb84f)),
            FileIconTone.Orange => (Rgb(0xffa24b), Rgb(0xed705c)),
            _ => (Rgb(0x72d5fd), Rgb(0x2a9ef1)),
        };
        var fill = new LinearGradientBrush { StartPoint = new Point(0, 0), EndPoint = new Point(0, 1) };
        fill.GradientStops.Add(new GradientStop { Color = top, Offset = 0 });
        fill.GradientStops.Add(new GradientStop { Color = bottom, Offset = 1 });

        var paper = new Grid { Width = 48, Height = 48 };
        paper.Children.Add(Sheet(fill, false));
        paper.Children.Add(Sheet(new SolidColorBrush(Color.FromArgb(100, 255, 255, 255)), true));
        if (extension.Length > 0)
        {
            paper.Children.Add(new Viewbox
            {
                Width = 42, Height = 23, Margin = new Thickness(0, 11, 0, 0),
                Stretch = Stretch.Uniform, StretchDirection = StretchDirection.DownOnly,
                Child = new TextBlock
                {
                    Text = extension, FontSize = 17, FontWeight = Microsoft.UI.Text.FontWeights.Semibold,
                    Foreground = new SolidColorBrush(Colors.White), IsTextScaleFactorEnabled = false,
                    TextWrapping = TextWrapping.NoWrap,
                },
            });
        }
        return new Viewbox { Width = size, Height = size, Child = paper, IsHitTestVisible = false };
    }

    // The sheet and its translucent flap share the same rounded diagonal edge.
    private static ShapePath Sheet(Brush fill, bool flap)
    {
        var outline = new PathFigure { StartPoint = new Point(31, 0), IsClosed = true, IsFilled = true };
        void Line(int x, int y) => outline.Segments.Add(new LineSegment { Point = new Point(x, y) });
        void Bend(int cx, int cy, int x, int y) => outline.Segments.Add(new QuadraticBezierSegment
        {
            Point1 = new Point(cx, cy), Point2 = new Point(x, y),
        });
        Bend(33, 0, 35, 2);
        Line(46, 13);
        Bend(48, 15, 48, 17);
        if (flap)
        {
            Bend(48, 15, 46, 15);
            Line(38, 15);
            Bend(33, 15, 33, 10);
            Line(33, 2);
            Bend(33, 0, 31, 0);
        }
        else
        {
            Line(48, 35);
            Bend(48, 48, 35, 48);
            Line(13, 48);
            Bend(0, 48, 0, 35);
            Line(0, 13);
            Bend(0, 0, 13, 0);
        }
        var geometry = new PathGeometry();
        geometry.Figures.Add(outline);
        return new ShapePath { Data = geometry, Fill = fill, Stretch = Stretch.None };
    }

    private static Color Rgb(int value) => Color.FromArgb(255, (byte)(value >> 16), (byte)(value >> 8), (byte)value);
}
