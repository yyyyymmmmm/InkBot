namespace Hermes.Core.Capabilities;

/// Display labels are independent of the immutable IDs sent to a gateway.
public static class InkBotPlugins
{
    public static string? Label(string name) => name.Trim().ToLowerInvariant() switch
    {
        "inkbot-bridge" => "InkBot-Bridge",
        "inkbot-browser" => "InkBot-Browser",
        "inkbot-screen" => "InkBot-Screen",
        "inkbot-proactive" => "InkBot-Proactive",
        _ => null,
    };

    public static bool Retired(string name) => name.Trim().ToLowerInvariant() is
        "hermes-hq-gbrain" or "hermes-hq-theme" or "hermes-hq-push" or "dispatch-push"
        or "hermes-hq-browser" or "dispatch-browser" or "hermes-hq-screen"
        or "dispatch-screen" or "hermes-hq-proactive";
}
