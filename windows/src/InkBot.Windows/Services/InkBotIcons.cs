using InkBot.Features.Transcript;

namespace InkBot.Services;

/// The executable and package keep the primary icon. A user's choice applies to their window and notifications.
internal static class InkBotIcons
{
    private const string Key = "InkBot.WindowIcon";
    internal static readonly (string Title, string Value)[] Choices =
    [
        ("Feather Trail", ""), ("Ink Dot", "InkDot"), ("Wing Bot", "WingBot"), ("Glow", "Glow"),
        ("Ink Swift", "InkSwift"), ("Star Matrix", "StarMatrix"), ("Pixel Bird", "PixelBird"),
        ("Paper Kite", "PaperKite"), ("Chat Wing", "ChatWing"), ("Blue Swift", "BlueSwift"),
        ("Pen Nib", "PenNib"), ("Tides", "Tides"), ("Letter", "Letter"), ("Orbit", "Orbit"),
        ("Night Flight", "NightFlight")
    ];

    internal static string Current
    {
        get
        {
            var stored = FilePreferences.Shared.Get(Key);
            // Feather Trail was an alternate before it became the primary icon.
            if (stored == "FeatherTrail") return "";
            return Choices.FirstOrDefault(item => item.Value == stored).Value ?? "";
        }
    }

    internal static void Select(string id)
    {
        if (id == Current || !Choices.Any(item => item.Value == id)) return;
        FilePreferences.Shared.Set(Key, id);
        App.Window?.ApplyWindowIcon();
    }

    private static string Asset(string name, string fallback)
    {
        var id = Current;
        if (id.Length != 0)
        {
            var relative = $"Assets/Icons/{id}/{name}";
            if (File.Exists(Path.Combine(AppContext.BaseDirectory, relative))) return relative;
        }
        return "Assets/" + fallback;
    }

    internal static string WindowPath => Path.Combine(AppContext.BaseDirectory, Asset("InkBot.ico", "InkBot.ico"));
    internal static string NotificationPath => Path.Combine(AppContext.BaseDirectory, Asset("InkBot-256.png", "InkBot-256.png"));
    internal static Uri Image(bool dark = false) => new("ms-appx:///" + (dark
        ? Asset("Welcome-dark.png", "Onboarding/Welcome-dark.png")
        : Asset("InkBot-256.png", "InkBot-256.png")));
}
