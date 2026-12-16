using System.Globalization;

namespace Hermes.Core.Capabilities;

/// Display labels are plain names in the system language, independent of the immutable IDs sent to a gateway.
public static class InkBotPlugins
{
    public static string? Label(string name, CultureInfo? culture = null)
    {
        var chinese = (culture ?? CultureInfo.CurrentUICulture).TwoLetterISOLanguageName == "zh";
        return name.Trim().ToLowerInvariant() switch
        {
            "inkbot-bridge" => chinese ? "手机互联" : "Mobile Link",
            "inkbot-browser" => chinese ? "浏览器" : "Browser",
            "inkbot-screen" => chinese ? "屏幕共享" : "Screen Sharing",
            "inkbot-proactive" => chinese ? "主动提醒" : "Proactive",
            _ => null,
        };
    }

    public static bool Retired(string name) => name.Trim().ToLowerInvariant() is
        "hermes-hq-gbrain" or "hermes-hq-theme" or "hermes-hq-push" or "dispatch-push"
        or "hermes-hq-browser" or "dispatch-browser" or "hermes-hq-screen"
        or "dispatch-screen" or "hermes-hq-proactive";
}
