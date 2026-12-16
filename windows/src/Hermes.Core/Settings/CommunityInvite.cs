using Hermes.Core.Transcripts;

namespace Hermes.Core.Settings;

public static class CommunityInvite
{
    public const string WebsiteUrl = "https://oneday.didichou.site";
    public const string GitHubUrl = "https://github.com/yyyyymmmmm/oneday-app";
    public const string FeedbackUrl = GitHubUrl + "/issues";
    public const string FeedbackLabel = "Send Feedback";
    public const string AgentUrl = "https://github.com/NousResearch/hermes-agent";
    public const string InkBotUrl = "https://github.com/mrcharlesiv/hermes-hq-app";
    public const string TermsUrl = WebsiteUrl + "/terms";

    /// Preference key recording that the dismissible invite card was closed (`InkBotCommunity.dismissedKey`).
    public const string DismissedKey = "hqn.more.discordInvite.closed";

    public const string WebsiteLabel = "Website";
    public const string GitHubLabel = "GitHub";

    public static IPreferences? Store { get; set; }
    public static event Action? Changed;

    public static bool IsDismissed(IPreferences? prefs) => prefs?.Get(DismissedKey) == "true";

    public static void Dismiss(IPreferences? prefs)
    {
        if (prefs == null) return;
        prefs.Set(DismissedKey, "true");
        Changed?.Invoke();
    }

    public static void Reset(IPreferences? prefs)
    {
        if (prefs == null) return;
        prefs.Set(DismissedKey, null);
        Changed?.Invoke();
    }

    public static bool CardClosed
    {
        get => IsDismissed(Store);
        set
        {
            if (Store == null) return;
            Store.Set(DismissedKey, value ? "true" : null);
            Changed?.Invoke();
        }
    }
}
