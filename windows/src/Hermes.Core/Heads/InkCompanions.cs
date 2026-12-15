namespace Hermes.Core.Heads;

/// Stable identifiers and drawing layers shared with the native InkBot editor.
public static class InkCompanions
{
    public static readonly (string Id, string Title, HeadColor Color, P Pivot)[] Styles =
    [
        ("Dot", "Ink Dot", HeadColor.Cobalt, new(.50, .59)),
        ("Wing", "Wing Bot", HeadColor.Cobalt, new(.50, .51)),
        ("Glow", "Glow", HeadColor.Lilac, new(.65, .40)),
        ("Swift", "Ink Swift", HeadColor.Denim, new(.76, .44)),
        ("Matrix", "Star Matrix", HeadColor.Sky, new(.50, .50)),
        ("Pixel", "Pixel Bird", HeadColor.Teal, new(.59, .50)),
        ("Paper", "Paper Kite", HeadColor.Cobalt, new(.70, .47))
    ];

    public static readonly string[] Forms = ["round", "blob", "square", "pill", "hex", "cloud"];
    public static readonly string[] Colors = [.. Head.DefaultColours.Select(HeadWire.Name)];
    private static readonly uint[] Palette =
    [
        0xEC403A, 0xFF6657, 0xFF9662, 0xFFBA29, 0xA7D938, 0x4DB858, 0x33D5AA,
        0x008E99, 0x33B7F2, 0x2467FF, 0xA392FF, 0x803CED, 0xED4470, 0xFF87BC,
        0xD831AC, 0x9F438F, 0x3C51AB, 0x187659, 0xAE2C51, 0x80554B, 0xC37B37
    ];

    public static string? Known(string? id) => Styles.Any(s => s.Id == id) ? id : null;
    public static HeadRgb Swatch(string name) => new(Palette[Array.IndexOf(Colors, name)]);
    private static bool WhiteEyes(HeadColor color)
    {
        var rgb = Swatch(HeadWire.Name(color));
        return rgb.R * .25 + rgb.G * .65 + rgb.B * .1 < 119;
    }

    public static HeadRecord Select(HeadRecord record, string id)
    {
        var style = Styles.First(s => s.Id == id);
        return record with { Theme = "shape", Companion = id, Color = HeadWire.Name(style.Color), Form = "round", Tile = "none" };
    }

    public sealed record Artwork(string Body, string Eyes, P Pivot);

    public static Artwork Layers(Head head, bool dark)
    {
        var style = Styles.First(s => s.Id == head.Companion);
        var color = Head.DefaultColours.Contains(head.Color) ? head.Color : style.Color;
        var form = HeadWire.Name(head.Form);
        if (style.Id != "Dot" || !Forms.Contains(form)) form = "round";
        var standard = color == style.Color && form == "round";
        var prefix = "Ink" + style.Id + "-";
        var variant = (style.Id == "Dot" ? form + "-" : "") + HeadWire.Name(color) + "-";
        var body = standard ? "body" : variant + "body";
        var eyes = style.Id switch
        {
            "Wing" or "Glow" => "face",
            "Swift" => standard ? "face" : "color-face",
            _ => WhiteEyes(color) == WhiteEyes(style.Color) ? "face" : "contrast-face"
        };
        string Layer(string part) => prefix + part + ".imageset/" +
            (part is "body" or "face" ? (dark && style.Id == "Swift" ? "dark.png" : "light.png") : "art.png");
        return new(Layer(body), Layer(eyes), style.Pivot);
    }
}
