namespace Hermes.Core.Settings;

/// One palette of a skin: the slots of `ThemePresetColors` the app uses (HermesKit/Theme/Skin.swift `SkinSeeds`).
public sealed record SkinSeeds(
    Rgba Background, Rgba Foreground, Rgba Card, Rgba Muted, Rgba MutedForeground, Rgba Popover, Rgba Primary,
    Rgba Secondary, Rgba Accent, Rgba Border, Rgba Input, Rgba Ring, Rgba? Midground, Rgba? ComposerRing,
    Rgba Destructive, Rgba? SidebarBackground, Rgba? SidebarBorder, Rgba? UserBubble, Rgba? UserBubbleBorder)
{
    /// The brand accent (`c.midground ?? c.ring`, context.tsx).
    public Rgba Brand => Midground ?? Ring;

    /// What the desktop paints for this palette whatever mode was asked (`renderedModeFor`, context.tsx:185-201).
    public bool RendersDark => 0.2126 * Background.R + 0.7152 * Background.G + 0.0722 * Background.B <= 0.5;
}

/// One mode of a skin's own native look (HermesKit/Theme/SkinOwnLooks.swift). Colours from the theme's own palette.
public sealed record SkinOwnLook(
    Rgba Page, Rgba Card, Rgba Pressed, Rgba MeBubble, Rgba CodeFill, Rgba Grey, double[] FillAlphas, Rgba Separator,
    Rgba ReplyEdge, Rgba TableHead, double ReplyGlassTint, Rgba Subtle, Rgba Muted, Rgba? Reply = null,
    Rgba? IconTile = null, bool FlatPills = false, Rgba? ChosenRow = null,
    Rgba? Grouped = null, Rgba? MeText = null, bool PlainIcons = false);

public sealed record SkinOwnLookPair(SkinOwnLook Light, SkinOwnLook Dark)
{
    public SkinOwnLook Pick(bool dark) => dark ? Dark : Light;
}

/// A bundled theme skin (spec 3x-desktoplook §4.2). Labels, descriptions and order are the Mac's.
public sealed record Skin(string Id, string Label, string Description, string? SansFamily, SkinSeeds Light, SkinSeeds? Dark,
    SkinOwnLookPair? OwnLook = null)
{
    /// A single palette draws the same in Light and Dark.
    public bool HasOneLook => Dark == null;

    /// The theme card's tag for a one-palette skin: "Dark Only" / "Light Only", null otherwise.
    public string? OnlyModeTag => HasOneLook ? (Light.RendersDark ? "Dark Only" : "Light Only") : null;

    public SkinSeeds Seeds(bool dark) => dark ? Dark ?? Light : Light;

    /// The accent can't be told from the text in either palette (ΔE76 under 15): Paper's ink and Cyberpunk's green.
    public bool AccentReadsAsText =>
        new[] { Light, Dark }.OfType<SkinSeeds>().Any(s => s.Brand.LabDistance(s.Foreground) < 15);
}

public static partial class SkinCatalog
{
    public const string DefaultId = "featherBlue";
    /// The default before this layer existed (the migration compares against it).
    public const string OldDefaultId = "nous";
    public const string IosId = "ios";
    public const string DesktopDefaultId = DefaultId;

    // Keep the original storage id so older clients can still read the preference.
    // Both layouts use these same two palettes.
    public static IReadOnlyList<Skin> All { get; } =
    [
        new Skin(DefaultId, "InkBot", "", null,
            Colors(0xFCFCFB, 0xFFFFFF, 0x1C1D21, 0xE5EDFC, 0x305BCB, 0xF0F1F3, 0x214EB8),
            Colors(0x151618, 0x1D1F22, 0xECEDEF, 0x263550, 0x9CB9FF, 0x222427, 0xABC5FF)),
    ];

    public static Skin? Find(string? id) => id == DefaultId ? All[0] : null;

    /// Legacy ids fall back locally without replacing any synced preference.
    public static Skin Resolved(string? id) => Find(id) ?? All[0];

    private static SkinSeeds Colors(uint page, uint sidebar, uint text, uint mine, uint send, uint reply, uint link)
    {
        var background = Rgba.Hex(page);
        var ink = Rgba.Hex(text);
        var panel = Rgba.Hex(sidebar);
        var action = Rgba.Hex(send);
        var card = Rgba.Hex(reply);
        var linkInk = Rgba.Hex(link);
        var dark = background.LabL < 50;
        var edge = Rgba.Hex(dark ? 0x35373Bu : 0xDDDEE2u);
        var muted = Rgba.Hex(dark ? 0xB3B7BFu : 0x606773u);
        var field = Rgba.Hex(dark ? 0x282A2Eu : 0xEBECEEu);
        return new SkinSeeds(background, ink, card, panel, muted, card, action,
            Rgba.Hex(mine), linkInk.Alpha(0.12).Over(background), edge, field, linkInk, linkInk, linkInk,
            Rgba.Hex(dark ? 0xFF959Au : 0xB22936u), panel, edge, Rgba.Hex(mine), edge);
    }
}
