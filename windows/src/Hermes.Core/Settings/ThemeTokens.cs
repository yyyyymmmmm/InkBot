namespace Hermes.Core.Settings;

/// One resolved colour set per mode (HermesKit/Theme/ThemeTokens.swift; spec 3x-desktoplook §4.3, §5.1, §5.5, §6).
public sealed record ThemeTokens
{
    public Rgba Page { get; set; }
    public Rgba Label { get; set; }
    public Rgba Label2 { get; set; }
    public Rgba Label3 { get; set; }
    public Rgba Tint { get; set; }
    public Rgba TintText { get; set; }
    public Rgba OnTint { get; set; }
    public Rgba Separator { get; set; }
    public Rgba Fill1 { get; set; }
    public Rgba Fill2 { get; set; }
    public Rgba Fill2OnPage { get; set; }
    public Rgba Fill3 { get; set; }
    public Rgba Fill4 { get; set; }
    public Rgba CellPressed { get; set; }
    public Rgba GroupedCard { get; set; }
    public Rgba Lifted { get; set; }
    public Rgba SearchFill { get; set; }
    public Rgba Orange { get; set; }
    public Rgba Red { get; set; }
    public Rgba AlertRed { get; set; }
    public Rgba Green { get; set; }
    public Rgba Muted { get; set; }
    public Rgba BotBubble { get; set; }
    /// [cards] A standalone card in the chat (draft, approval, ask, question, order, product, offer, error, expanded
    /// tool or phone card): lifted off Page with a crisp border (PromptEdge) in every skin, look and mode.
    public Rgba PromptCard { get; set; }
    public Rgba PromptEdge { get; set; }
    public Rgba MeBubble { get; set; }
    public Rgba MeText { get; set; }
    public Rgba MeTime { get; set; }
    public Rgba CodeFill { get; set; }
    public Rgba CodeFillOnBubble { get; set; }
    public Rgba CodeText { get; set; }
    public Rgba Grouped { get; set; }
    public Rgba StatusWorking { get; set; }
    /// Cards, the message bar, code: the desktop's editor surface.
    public Rgba Editor { get; set; }
    /// Floating panels.
    public Rgba Elevated { get; set; }
    /// The sidebar's ground.
    public Rgba Sidebar { get; set; }
    /// Match the badge rings to the opaque sidebar underneath them.
    public Rgba SidebarPanel { get; set; }
    public Rgba NavIcon { get; set; }
    public Rgba SettingsField { get; set; }
    public Rgba SettingsHair { get; set; }
    public Rgba SettingsHint { get; set; }
    public Rgba SettingsIcon { get; set; }
    public Rgba SettingsChevron { get; set; }
    public Rgba ToggleOn { get; set; }
    public Rgba ToggleOff { get; set; }
    public Rgba StrokePrimary { get; set; }
    public Rgba StrokeSecondary { get; set; }
    public Rgba StrokeTertiary { get; set; }
    public Rgba MeBorder { get; set; }
    public Rgba ComposerBorder { get; set; }
    public Rgba ComposerGlyph { get; set; }
    public Rgba Caret { get; set; }
    public Rgba TabIdle { get; set; }
    /// [crisp-frosted-chrome] Whisper hairline framing frosted top and bottom bars (App/Theme/DesktopFrost.swift
    /// `whisperLine`): `0.09` dark / `0.07` light alpha of `Label`, or full `Separator` under high contrast.
    public Rgba WhisperLine { get; set; }
    /// A skin's own iOS look, null for the general rules and in the Desktop Look.
    public SkinOwnLook? OwnLook { get; set; }
    /// The colour of the chosen row where it isn't the tint (Paper's warm grey).
    public Rgba? RowAccent { get; set; }

    public Rgba ChosenRow => RowAccent ?? Tint;
    public Rgba IconTile => OwnLook?.IconTile ?? Rgba.Clear;
    // ChatCells.swift:519–546 (Mac 1245). Only the painted reply gets softer, not every
    // consumer of BotBubble. Multiply the resolved skin's alpha rather than replacing it.
    internal bool SoftReply { get; set; }
    public Rgba ReplyFill => SoftReply ? BotBubble.Alpha(BotBubble.A * 0.5) : BotBubble;
    public Rgba ReplyEdge => SoftReply ? Label.Alpha(Label.A * 0.12) : OwnLook?.ReplyEdge ?? Rgba.Clear;

    public ThemeTokens Copy() => this with { };
}

/// Light and dark tokens plus the state they came from.
public sealed record ThemeSet(ThemeState State, ThemeTokens Light, ThemeTokens Dark, bool? ForcedDark)
{
    public ThemeTokens Tokens(bool dark) => dark ? Dark : Light;

    public bool IsStandardLook => !State.DesktopLook;
}

public static class ThemeResolver
{
    /// [bubble-ink] Minimum contrast ratio for white words on a picked or bot message bubble (`ThemeTokens.swift`).
    public const double MessageInk = 4.7;
    /// [crisp-frosted-chrome] Frosted bar veil alphas (`App/Theme/DesktopFrost.swift`, `ddcf7975e`).
    public const double DesktopBarTintAlpha = 0.94;
    public const double CompactBarTintAlpha = 0.72;
    public const double TabBarTintAlpha = 0.76;

    public static ThemeSet Resolve(ThemeState state)
    {
        var skin = state.Skin;
        ThemeTokens Tokens(bool dark) => state.DesktopLook
            ? Desktop(skin.Seeds(dark), dark, state.HighContrast)
            : Base(dark);
        return new ThemeSet(state with { SkinId = skin.Id }, Tokens(false), Tokens(true), null);
    }

    /// [crisp-frosted-chrome] Whisper hairline framing frosted bars (`DesktopFrost.whisperLine`, `ddcf7975e`):
    /// `0.09` dark / `0.07` light alpha of `Label`, or full `Separator` when high contrast is active.
    public static Rgba WhisperLine(ThemeTokens t, bool dark, bool highContrast) =>
        highContrast ? t.Separator : t.Label.Alpha(dark ? 0.09 : 0.07);

    /// [crisp-frosted-chrome] Frosted top bar veil (`DesktopFrost.barAppearance`, `ddcf7975e`):
    /// solid `Page` when `reduceTransparency` is true, else `Page` at `DesktopBarTintAlpha` (0.94).
    public static Rgba FrostedBarVeil(ThemeTokens t, bool reduceTransparency = false) =>
        reduceTransparency ? t.Page.Alpha(1) : t.Page.Alpha(DesktopBarTintAlpha);

    /// [bot-colour] A near-black message colour (an ink face) in dark mode (`687406870`): `#363B44` cool slate
    /// charcoal on Nous dark, and a hue-matched step above the reply bubble on every other skin (ΔE >= 8 while
    /// preserving >= 4.7 white contrast) so it never turns warm or washes out memo cards.
    public static Rgba DarkInkBubble(ThemeTokens t)
    {
        if (t.Page == Rgba.Hex(0x0D1015) && t.BotBubble == Rgba.Hex(0x26282C))
            return Rgba.Hex(0x363B44);
        var page = t.Page.Over(Rgba.White);
        var reply = t.BotBubble.Over(page);
        var ink = t.Label.Over(page);
        var @base = reply.Luminance > page.Luminance ? reply : page.Mix(90, ink);
        var keep = 88.0;
        var bubble = @base.Mix(keep, ink);
        while (keep > 50 && bubble.LabDistance(reply) < 8)
        {
            keep -= 2;
            var next = @base.Mix(keep, ink);
            if (Rgba.White.Contrast(next) < MessageInk) break;
            bubble = next;
        }
        return bubble;
    }

    /// Resolves a custom message bubble color (`ThemeTokens.swift` `paintMessage(.custom)`): when `dark` and
    /// `seed.LabL < 10`, delegates to `DarkInkBubble(t)`, deepening toward black if needed for `MessageInk` (4.7:1).
    public static Rgba CustomMessageBubble(ThemeTokens t, Rgba seed, bool dark)
    {
        var start = dark && seed.LabL < 10
            ? DarkInkBubble(t)
            : (dark ? seed.RaisingL(57).Mix(75, Rgba.Black) : seed);
        var bubble = start;
        var keep = 100.0;
        while (keep > 0 && Rgba.White.Contrast(bubble) < MessageInk)
        {
            keep -= 1;
            bubble = start.Mix(keep, Rgba.Black);
        }
        return bubble;
    }

    /// [sidebar-light] The glass panel's tint (MacSidebar.swift `glassTintColor`): the page's colour 10 % of the way to its
    /// ink in light, 14 % in dark, at 0.85. The ink's channels as `getRed` reads them (its own alpha left out).
    public static Rgba GlassTint(Rgba page, Rgba label, bool dark) => ChatVisualTokens.GlassTint(page, label, dark);

    /// The same solid colours for both layouts. Separate grouped cards, replies and
    /// the settings field so changing one surface never tints all the others.
    public static ThemeTokens Base(bool dark) => Palette(SkinCatalog.All[0].Seeds(dark), dark);

    private static ThemeTokens Palette(SkinSeeds seeds, bool dark)
    {
        Rgba Pick(uint day, uint night) => Rgba.Hex(dark ? night : day);
        var ink = seeds.Foreground;
        var page = seeds.Background;
        var card = Pick(0xFFFFFF, 0x232427);
        var line = seeds.Border;
        var muted = seeds.MutedForeground;
        var code = ink.Alpha(0.045);
        var fill2 = ink.Alpha(0.12);
        return new ThemeTokens
        {
            Page = page, Label = ink, Label2 = muted, Label3 = muted,
            Tint = seeds.Primary, TintText = seeds.Brand, OnTint = Pick(0xFFFFFF, 0x101F3F),
            Separator = line, Fill1 = ink.Alpha(0.18), Fill2 = fill2, Fill2OnPage = fill2.Over(page),
            Fill3 = ink.Alpha(0.08), Fill4 = code, CellPressed = Pick(0xE7E8EB, 0x34363B),
            GroupedCard = card, Lifted = card, SearchFill = seeds.Input,
            Orange = Pick(0x865000, 0xFFCA80), Red = seeds.Destructive, AlertRed = seeds.Destructive,
            Green = Pick(0x0E704F, 0x77D9AE), Muted = muted,
            BotBubble = seeds.Card, PromptCard = seeds.Card, PromptEdge = line,
            MeBubble = seeds.Secondary, MeText = ink, MeTime = ThemeMath.Readable(muted, ink, seeds.Secondary, 4.5),
            CodeFill = code, CodeFillOnBubble = code.Over(seeds.Card), CodeText = ink,
            Grouped = Pick(0xF1F1F3, 0x131416), StatusWorking = seeds.Brand,
            Editor = card, Elevated = card, Sidebar = seeds.Muted, SidebarPanel = Pick(0xFAFAFA, 0x191A1C),
            NavIcon = Pick(0x41464E, 0xD0D2D7),
            SettingsField = Pick(0xE5E5E9, 0x292B30), SettingsHair = Pick(0xDADCE0, 0x3B3D43),
            SettingsHint = Pick(0x5C626F, 0xB5B9C1), SettingsIcon = Pick(0x565C65, 0xB3B7BF),
            SettingsChevron = Pick(0x787B84, 0x9C9EA6),
            ToggleOn = dark ? Rgba.Hex(0x426CF1) : seeds.Primary, ToggleOff = Rgba.Hex(0x777C85),
            StrokePrimary = ink.Alpha(dark ? 0.25 : 0.19), StrokeSecondary = line, StrokeTertiary = ink.Alpha(0.08),
            MeBorder = Rgba.Clear, ComposerBorder = line, ComposerGlyph = muted, Caret = seeds.Brand,
            TabIdle = muted, WhisperLine = ink.Alpha(dark ? 0.09 : 0.07),
        };
    }

    /// Desktop layout adds outlines and retains its optional contrast boost.
    public static ThemeTokens Desktop(SkinSeeds seeds, bool dark, bool contrast)
    {
        var t = Palette(seeds, dark);
        t.MeBorder = seeds.UserBubbleBorder ?? seeds.Border;
        if (!contrast) return t;
        var text = t.Label.Alpha(0.94);
        var ink = text.Over(t.Page);
        t.StrokePrimary = t.PromptEdge = text.Faded(18);
        t.StrokeSecondary = text.Faded(13);
        t.StrokeTertiary = t.Separator = t.WhisperLine = text.Faded(10);
        t.Label2 = t.Muted = t.TabIdle = t.ComposerGlyph = t.SettingsHint = t.Label2.MixOklab(65, text);
        t.Label3 = t.SettingsIcon = t.SettingsChevron = t.Label2;
        t.SettingsHair = text.Faded(35);
        t.Editor = t.GroupedCard = t.Fill4 = ink.MixOklab(dark ? 10 : 5, t.Page);
        t.Fill1 = ink.MixOklab(12, t.Page);
        t.CellPressed = seeds.Brand.MixOklab(dark ? 22 : 14, t.Page);
        t.MeBorder = seeds.Brand.MixOklab(dark ? 75 : 65, t.Page);
        t.ComposerBorder = text.Faded(50);
        t.SoftReply = true;
        return t;
    }

    /// [cards] A standalone chat card's surface: clearly separated from `page` in the skin's own hue while keeping
    /// `label` at 4.5:1 or better.
    public static Rgba LiftedCard(Rgba page, Rgba ink, Rgba label, bool dark, bool contrast)
    {
        var ground = page.Over(Rgba.White);
        if (dark)
        {
            var keep = contrast ? 89.0 : 92.0;
            var card = ground.Mix(keep, ink);
            while (keep < 98 && label.Over(card).Contrast(card) < 4.5)
            {
                keep += 1;
                card = ground.Mix(keep, ink);
            }
            return card;
        }
        if (ground.LabL < 97.5)
        {
            var light = Rgba.White.Mix(85, ground);
            if (light.LabDistance(ground) >= 2.2) return light;
        }
        var lKeep = contrast ? 93.0 : 95.0;
        var lCard = ground.Mix(lKeep, ink);
        while (lKeep < 99 && label.Over(lCard).Contrast(lCard) < 4.5)
        {
            lKeep += 1;
            lCard = ground.Mix(lKeep, ink);
        }
        return lCard;
    }
}
