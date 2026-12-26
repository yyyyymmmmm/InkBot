// A sidebar badge must be ringed in the exact opaque surface beneath it.
using System.Text.RegularExpressions;
using Hermes.Core.Bots;
using Hermes.Core.Settings;
using Hermes.Core.Shell;

namespace Hermes.Core.Tests;

public class BadgeRingTests
{
    private static void Near(double expected255, double actual01) => Assert.InRange(actual01 * 255, expected255 - 0.01, expected255 + 0.01);

    private static void Same(Rgba expected, Rgba actual)
    {
        Near(expected.R * 255, actual.R); Near(expected.G * 255, actual.G); Near(expected.B * 255, actual.B);
        Assert.Equal(expected.A, actual.A, 6);
    }

    [Fact]
    public void TheStandardPanelUsesTheDrawerSurface()
    {
        var set = ThemeResolver.Resolve(ThemeState.Default);
        Same(Rgba.Hex(0xFAFAFA), set.Light.SidebarPanel);
        Same(Rgba.Hex(0x191A1C), set.Dark.SidebarPanel);
        Assert.NotEqual(set.Light.Page, set.Light.SidebarPanel);
        Assert.NotEqual(set.Dark.Page, set.Dark.SidebarPanel);
    }

    [Fact]
    public void TheGlassTintReadsTheInksChannelsNotItsAlpha()
    {
        var tint = ThemeResolver.GlassTint(Rgba.White, Rgba.Black.Alpha(0.94), dark: false);
        Near(229.5, tint.R); Near(229.5, tint.G); Near(229.5, tint.B);
        Assert.Equal(0.85, tint.A, 6);
        var night = ThemeResolver.GlassTint(Rgba.Black, Rgba.White.Alpha(0.94), dark: true);
        Near(35.7, night.R);
        Assert.Equal(0.85, night.A, 6);
    }

    [Fact]
    public void TheDesktopAndHighContrastPanelsMatchTheDrawer()
    {
        var standard = ThemeResolver.Resolve(ThemeState.Default);
        foreach (var contrast in new[] { false, true })
        {
            var set = ThemeResolver.Resolve(ThemeState.Default with { DesktopLook = true, HighContrast = contrast });
            foreach (var dark in new[] { false, true })
            {
                var t = set.Tokens(dark);
                Assert.Equal(1, t.SidebarPanel.A);
                Same(standard.Tokens(dark).SidebarPanel, t.SidebarPanel);
                Assert.True(t.Label.Contrast(t.SidebarPanel) >= 4.5);
            }
        }
    }

    [Fact]
    public void TheRingIsTwoWideInThePageByDefaultAndThePanelInTheSidebar()
    {
        Assert.Equal(2, BotList.BadgeRingWidth);
        var t = ThemeResolver.Resolve(ThemeState.Default).Light;
        Assert.Equal(t.Page, BotList.BadgeRing(BotList.BadgeGround.Page, t));
        Assert.Equal(t.SidebarPanel, BotList.BadgeRing(BotList.BadgeGround.SidebarPanel, t));
        Assert.Equal("InkBotPageBrush", BotList.BadgeRingBrushKey(BotList.BadgeGround.Page));
        Assert.Equal("InkBotSidebarPanelBrush", BotList.BadgeRingBrushKey(BotList.BadgeGround.SidebarPanel));
        // Under a Windows contrast theme the panel is a ground: Window, as the sidebar's.
        Assert.Equal("Window", HighContrastWalkProof.SystemColourFor("InkBotSidebarPanelBrush"));
    }

    // MARK: The Windows sidebar draws it

    private static string Source(params string[] parts)
    {
        var dir = AppContext.BaseDirectory;
        while (!File.Exists(Path.Combine(dir, "InkBot.sln"))) dir = Path.GetDirectoryName(dir) ?? throw new InvalidOperationException("no windows dir");
        return File.ReadAllText(Path.Combine([dir, "src", "InkBot.Windows", .. parts]));
    }

    private static string Body(string source, string signature) =>
        Regex.Match(source, Regex.Escape(signature) + @"(?<b>.*?)\n    \}", RegexOptions.Singleline).Groups["b"].Value;

    [Fact]
    public void TheSidebarsBadgesAreRingedInThePanelTwoWide()
    {
        var theme = Source("Features", "Settings", "ThemeService.cs");
        Assert.Contains("(\"InkBotSidebarPanelBrush\", t => t.SidebarPanel)", theme);
        var items = Source("Shell", "SidebarItems.cs");
        Assert.Contains("private static Brush Ring => Res(BotList.BadgeRingBrushKey(BotList.BadgeGround.SidebarPanel));", items);
        foreach (var signature in new[] { "private static Grid RingedDot(double dot, string fill)", "private static Grid RingedBadge(double badge, UIElement content)" })
        {
            var body = Body(items, signature);
            Assert.NotEmpty(body);
            Assert.Contains("g.Children.Add(new Ellipse { Fill = Ring });", body);
            Assert.Contains("const double ring = BotList.BadgeRingWidth;", body);
            Assert.DoesNotContain("SolidBackgroundFillColorBaseBrush", body);   // the page colour: a halo on the panel
        }
        // A dot sits 1 outside the face, a badge 2, each with its ring round it.
        Assert.Contains("Margin = new Thickness(0, 0, -(1 + ring), -(1 + ring))", Body(items, "private static Grid RingedDot(double dot, string fill)"));
        Assert.Contains("Margin = new Thickness(0, 0, -(2 + ring), -(2 + ring))", Body(items, "private static Grid RingedBadge(double badge, UIElement content)"));
        // Every bot face badge goes through the two ringed holders (the rail's tile and the open sidebar's row alike).
        foreach (var badge in new[] { "PresenceDot(double dot)", "WaitingBadge(double dot)" })
            Assert.Contains("RingedDot(", Body(items, "private static Grid " + badge));
        foreach (var badge in new[] { "WorkingBadge(double badge)", "AttentionBadge(double badge)", "WakingBadge(double badge)" })
            Assert.Contains("RingedBadge(", Body(items, "private static Grid " + badge));
    }
}
