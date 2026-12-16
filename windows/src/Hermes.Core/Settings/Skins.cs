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

    /// InkBot's ten custom palettes, identical to the Apple catalog
    /// (HermesKit/Theme/InkBotPalettes.swift). Third-party names are style references.
    public static IReadOnlyList<Skin> All { get; } =
    [
        new Skin("featherBlue", "Feather Blue", "", null, Colors(0xFFFFFF, 0xF4F7FC, 0x1C2430, 0xE6EFFF, 0x245DE5, 0xF4F5F8, 0x245DE5), Colors(0x14171D, 0x1A1E25, 0xE8ECF3, 0x2A3D5D, 0x91B5FF, 0x232830, 0x91B5FF)),
        new Skin("pineMist", "Pine Mist", "", null, Colors(0xF5F6F0, 0xE8EDE5, 0x293833, 0xD6ECE1, 0x006D5B, 0xFDFEF9, 0x006D5B), Colors(0x141F1D, 0x263631, 0xD7E3DD, 0x20463C, 0x6DD7B7, 0x202E2A, 0x6DD7B7)),
        new Skin("ios", "iOS", "", null, Colors(0xFFFFFF, 0xF2F2F7, 0x19191C, 0xE9E9EE, 0x005AC8, 0xF5F5F7, 0x004DBE), Colors(0x000000, 0x1C1C1E, 0xF5F5F7, 0x303034, 0x70B6FF, 0x1C1C1E, 0x70B6FF)),
        new Skin("notion", "Notion", "", null, Colors(0xFFFFFF, 0xF7F6F3, 0x37352F, 0xEFEDE9, 0x37352F, 0xF7F6F3, 0x195FA0), Colors(0x191919, 0x111110, 0xE7E6E3, 0x30302D, 0xE7E6E3, 0x242422, 0x83BFFF)),
        new Skin("github", "GitHub", "", null, Colors(0xFFFFFF, 0xF6F8FA, 0x1F2328, 0xE6EDF3, 0x1A7338, 0xF6F8FA, 0x0969DA), Colors(0x0D1117, 0x06090E, 0xE6EDF3, 0x1E2936, 0x62C788, 0x161B22, 0x75B6FF)),
        new Skin("codex", "Codex", "", null, Colors(0xFFFFFF, 0xF5F5F6, 0x0D0D0D, 0xF1F1F2, 0x0D0D0D, 0xF8F8F8, 0x0061B8), Colors(0x181818, 0x101010, 0xF8F8F8, 0x303030, 0xF8F8F8, 0x232323, 0x64B5FF)),
        new Skin("claude", "Claude", "", null, Colors(0xFAF9F5, 0xEFEDE6, 0x282621, 0xF2E5DB, 0xA34428, 0xF1EFE7, 0x9C4329), Colors(0x1C1B19, 0x11110F, 0xF5F1E9, 0x3A2E27, 0xF39D7C, 0x292723, 0xF39D7C)),
        new Skin("vscode", "VS Code", "", null, Colors(0xFFFFFF, 0xF8F8F8, 0x3B3B3B, 0xE4EDF5, 0x005FB8, 0xF5F6F8, 0x005FB8), Colors(0x1F1F1F, 0x181818, 0xDCDCDC, 0x303841, 0x76BFFF, 0x292929, 0x76BFFF)),
        new Skin("deepseek", "DeepSeek", "", null, Colors(0xFFFFFF, 0xF4F6FC, 0x20232A, 0xEAF0FF, 0x4057D4, 0xF5F6F9, 0x374FC8), Colors(0x25262B, 0x191A1F, 0xEDEEF4, 0x323D5A, 0x9CAFFF, 0x303136, 0x9CAFFF)),
        new Skin("paper", "Paper", "", null, Colors(0xFFFCF0, 0xF2F0E5, 0x25231F, 0xE6EEE6, 0x146963, 0xF3F0E4, 0x146963), Colors(0x191817, 0x100F0F, 0xF2F0E5, 0x253B37, 0x69C9BA, 0x282623, 0x69C9BA)),
    ];

    public static Skin? Find(string? id) => id == null ? null : All.FirstOrDefault(s => s.Id == id);

    /// Legacy ids are accepted only on read and resolve to the current catalog.
    private static string Migrated(string id) => id switch
    {
        "layeredWhite" or "olive" or "everforest" or "pineInk" or "mintWhite" => "paper",
        "linenBlue" or "terracotta" or "wheat" or "amberPaper" or "burgundy" or "ebony" or "ember" or "lobster" => "claude",
        "mauve" or "rose-pine" => "notion",
        "midnightIndigo" or "midnight" or "night-owl" or "portal" => "github",
        "silver" or "slate" or "solarized" or "cyberpunk" => "vscode",
        "messageBlue" or "lagoon" or "plumInk" or "catppuccin" or "factory-dark" => "deepseek",
        "graphite" or "mono" or "vercel" => "codex",
        "nous" or "nous-alt" or "inkbot" => DefaultId,
        _ => id,
    };

    /// A stored id that is not in the catalog (retired, corrupt) draws as the default.
    public static Skin Resolved(string? id) =>
        (id == null ? null : Find(Migrated(id))) ?? Find(DefaultId) ?? All[0];

    /// The same seven swatches drive the theme picker, native chat and desktop.
    private static SkinSeeds Colors(uint page, uint sidebar, uint text, uint mine, uint send, uint reply, uint link)
    {
        var background = Rgba.Hex(page);
        var ink = Rgba.Hex(text);
        var panel = Rgba.Hex(sidebar);
        var action = Rgba.Hex(send);
        var card = Rgba.Hex(reply);
        var linkInk = Rgba.Hex(link);
        var edge = ink.Alpha(0.14).Over(background);
        var dark = background.LabL < 50;
        return new SkinSeeds(background, ink, card, panel, ink.Mix(68, background), card, action,
            Rgba.Hex(mine), linkInk.Alpha(0.12).Over(background), edge, card, linkInk, linkInk, linkInk,
            Rgba.Hex(dark ? 0xFF8985u : 0xBC3131u), panel, edge, Rgba.Hex(mine), edge);
    }
}
