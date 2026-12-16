using System.Globalization;
using System.Net.Http.Headers;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;
using Hermes.Core.Browser;
using Hermes.Core.Capabilities;
using Hermes.Core.Settings;

namespace Hermes.Core.Notifications;

/// Port of HermesKit/Push/AddOnChanges.swift: parses release commits from yyyyymmmmm/hermes-plugins into
/// one line per version newer than Hermes's copy, merges live GitHub notes with curated built-in release notes
/// so offline or rate-limited checks still explain every InkBot add-on update, and compares semver with pre-releases.
public static class AddOnChanges
{
    public const string PushPluginName = "inkbot-bridge";
    public const string PushWantedVersion = "0.1.0";
    public const string BrowserPluginName = "inkbot-browser";
    public const string ProactivePluginName = ProactivityBeta.PluginName;
    public const string ScreenPluginName = "inkbot-screen";
    public const string DefaultRepo = "yyyyymmmmm/hermes-plugins";

    public sealed record Change(string Version, string Line);

    private sealed record ParsedVersion(int[] Core, string[] PreRelease);

    private static readonly HttpClient SharedHttp = new() { Timeout = TimeSpan.FromSeconds(10) };

    /// Any first-party InkBot plugin published in `yyyyymmmmm/hermes-plugins` (the `inkbot-*` line).
    public static bool IsInkBotPlugin(string? plugin) =>
        !string.IsNullOrWhiteSpace(plugin)
        && plugin.Trim().StartsWith("inkbot-", StringComparison.OrdinalIgnoreCase);

    /// Friendly display name shown in update sheets and reminders.
    public static string DisplayTitle(string plugin) => plugin switch
    {
        PushPluginName => "Mobile Link",
        BrowserPluginName => "Browser",
        ProactivePluginName => "Proactive",
        ScreenPluginName => "Screen Sharing",
        _ => DisplayName.Title(plugin),
    };

    /// Commit subject prefixes used in `yyyyymmmmm/hermes-plugins` for each plugin.
    public static IReadOnlyList<string> CommitAliases(string plugin) => [plugin];

    /// Minimum known target version for built-in InkBot plugins when live GitHub notes are unavailable.
    public static string? DefaultTargetVersion(string plugin) => plugin switch
    {
        PushPluginName => PushWantedVersion,
        BrowserPluginName => BrowserAddOn.WantedVersion,
        ProactivePluginName => BuiltInNotes.TryGetValue(plugin, out var notes) && notes.Count > 0 ? notes[0].Version : null,
        _ => null,
    };

    /// GitHub's commit list for one add-on's folder, newest first.
    public static Uri? CommitsUrl(string plugin, string repo = DefaultRepo) =>
        Uri.TryCreate($"https://api.github.com/repos/{repo}/commits?path={Uri.EscapeDataString("InkBot/" + plugin)}&per_page=60", UriKind.Absolute, out var uri)
            ? uri
            : null;

    // ---------------------------------------------------------------- Version parsing & semver comparison

    private static ParsedVersion? ParseVersion(string? raw)
    {
        if (string.IsNullOrWhiteSpace(raw)) return null;
        var text = raw.Trim();
        if (text.StartsWith('v') || text.StartsWith('V')) text = text[1..];
        if (text.Length == 0) return null;
        var plus = text.IndexOf('+');
        if (plus >= 0) text = text[..plus];

        string coreText;
        string[] preRelease;
        var dash = text.IndexOf('-');
        if (dash >= 0)
        {
            coreText = text[..dash];
            var pre = text[(dash + 1)..];
            if (pre.Length == 0) return null;
            preRelease = pre.Split('.');
            if (preRelease.Any(p => p.Length == 0)) return null;
        }
        else
        {
            coreText = text;
            preRelease = [];
        }

        var rawParts = coreText.Split('.');
        if (rawParts.Length == 0) return null;
        var core = new int[rawParts.Length];
        for (var i = 0; i < rawParts.Length; i++)
        {
            if (rawParts[i].Length == 0 || !int.TryParse(rawParts[i], NumberStyles.None, CultureInfo.InvariantCulture, out var part))
                return null;
            core[i] = part;
        }
        return new ParsedVersion(core, preRelease);
    }

    /// True for standard (`0.1.0`) and pre-release (`0.1.0-beta.1`) version strings.
    public static bool IsValidVersion(string? raw) => ParseVersion(raw) != null;

    /// True when `raw` looks like a Git commit SHA (7–40 hex characters, no dot) rather than a version number.
    public static bool IsCommitSha(string? raw)
    {
        if (string.IsNullOrWhiteSpace(raw)) return false;
        var text = raw.Trim();
        if (text.Length is < 7 or > 40 || text.Contains('.')) return false;
        foreach (var ch in text)
        {
            if (!char.IsAsciiHexDigit(ch)) return false;
        }
        return true;
    }

    /// Semver comparison supporting pre-release tags (`0.1.0` > `0.1.0-beta.10` > `0.1.0-beta.2` > `0.1.0-beta.1` > `0.0.9-beta.3`).
    /// Returns `< 0` if `lhs < rhs`, `0` if equal, `> 0` if `lhs > rhs`, or `null` if either isn't a valid version.
    public static int? CompareVersions(string lhs, string rhs)
    {
        var a = ParseVersion(lhs);
        var b = ParseVersion(rhs);
        if (a == null || b == null) return null;
        var count = Math.Max(a.Core.Length, b.Core.Length);
        for (var i = 0; i < count; i++)
        {
            var av = i < a.Core.Length ? a.Core[i] : 0;
            var bv = i < b.Core.Length ? b.Core[i] : 0;
            if (av != bv) return av < bv ? -1 : 1;
        }
        if (a.PreRelease.Length == 0 && b.PreRelease.Length == 0) return 0;
        if (a.PreRelease.Length == 0) return 1; // stable > pre-release of same core
        if (b.PreRelease.Length == 0) return -1;
        var preCount = Math.Max(a.PreRelease.Length, b.PreRelease.Length);
        for (var i = 0; i < preCount; i++)
        {
            if (i >= a.PreRelease.Length) return -1;
            if (i >= b.PreRelease.Length) return 1;
            var ap = a.PreRelease[i];
            var bp = b.PreRelease[i];
            if (string.Equals(ap, bp, StringComparison.Ordinal)) continue;
            var aIsInt = int.TryParse(ap, NumberStyles.None, CultureInfo.InvariantCulture, out var ai);
            var bIsInt = int.TryParse(bp, NumberStyles.None, CultureInfo.InvariantCulture, out var bi);
            if (aIsInt && bIsInt) return ai < bi ? -1 : 1;
            if (aIsInt) return -1; // numeric identifier has lower precedence than non-numeric
            if (bIsInt) return 1;
            var cmp = string.Compare(ap, bp, StringComparison.OrdinalIgnoreCase);
            if (cmp != 0) return cmp < 0 ? -1 : 1;
            return string.CompareOrdinal(ap, bp) < 0 ? -1 : 1;
        }
        return 0;
    }

    /// Semver `version >= minimum` (supports pre-release tags like `0.1.0-beta.1`). The 0.1.0 reset: while
    /// the minimum is a 0.x line, only that line counts — a higher version from a retired line (0.9.x, 3.x)
    /// is not newer, it must be redeployed, so it never hides the 0.1.0 notes or target.
    public static bool VersionAtLeast(string? version, string minimum)
    {
        if (version == null || CompareVersions(version, minimum) is not { } cmp) return false;
        var have = ParseVersion(version);
        var need = ParseVersion(minimum);
        if (have == null || need == null) return false;
        if (need.Core.Length > 0 && need.Core[0] == 0
            && (have.Core.Length < 2 || need.Core.Length < 2 || have.Core[0] != 0 || have.Core[1] != need.Core[1]))
            return false;
        return cmp >= 0;
    }

    /// Strict weak ordering, newest version first: compares semver components including pre-release tags
    /// and breaks equivalent ties (e.g. "1.0" vs "1.0.0") deterministically by raw string order.
    public static bool IsNewer(string lhs, string rhs)
    {
        if (CompareVersions(lhs, rhs) is { } cmp && cmp != 0) return cmp > 0;
        return string.CompareOrdinal(lhs, rhs) > 0;
    }

    // ---------------------------------------------------------------- Parsing release commits

    /// Parses GitHub's JSON array of commits into versions newer than `after`, newest first.
    public static List<Change> Parse(string json, string plugin, string? after, int limit = 3)
    {
        if (J.Parse(json) is not JsonArray commits) return [];
        var subjects = new List<string>(commits.Count);
        foreach (var item in commits)
        {
            if (item.Obj("commit").Str("message") is not { } msg) continue;
            var newline = msg.IndexOf('\n');
            var firstLine = newline >= 0 ? msg[..newline] : msg;
            subjects.Add(firstLine.TrimEnd('\r'));
        }
        return Changes(subjects, plugin, after, limit);
    }

    /// Parses commit subjects into versions newer than `after`, newest first (oldest commit per version wins).
    public static List<Change> Changes(IEnumerable<string> subjects, string plugin, string? after, int limit = 3)
    {
        if (limit <= 0) return [];
        var order = new List<string>();
        var lines = new Dictionary<string, string>(StringComparer.Ordinal);
        foreach (var subject in subjects)
        {
            var colon = subject.IndexOf(':');
            if (colon < 0) continue;
            var header = subject[..colon];
            if (ExtractVersion(header, plugin) is not { } version) continue;
            if (!string.IsNullOrWhiteSpace(after) && VersionAtLeast(after, version)) continue;
            var words = Tidy(subject[(colon + 1)..]);
            if (words.Length == 0) continue;
            if (!lines.ContainsKey(version)) order.Add(version);
            lines[version] = words; // older commits come later: the release's own words win
        }
        order.Sort(CompareDescending);
        return [.. order.Take(limit).Select(v => new Change(v, lines[v]))];
    }

    private static int CompareDescending(string a, string b)
    {
        if (string.Equals(a, b, StringComparison.Ordinal)) return 0;
        return IsNewer(a, b) ? -1 : 1;
    }

    /// Extracts `<version>` for `plugin` from a commit header before `:`.
    /// Supports single headers (`inkbot-bridge 0.1.0`) and compound headers
    /// (`inkbot-bridge 0.1.0 & inkbot-browser 0.1.0`).
    private static string? ExtractVersion(string header, string plugin)
    {
        var aliases = CommitAliases(plugin);
        var parts = header.Split(['&', '+']);
        foreach (var rawPart in parts)
        {
            var segment = rawPart.Trim();
            foreach (var alias in aliases)
            {
                var prefix = alias + " ";
                if (segment.Length <= prefix.Length || !segment.StartsWith(prefix, StringComparison.OrdinalIgnoreCase))
                    continue;
                var candidate = segment[prefix.Length..].Trim();
                if (candidate.StartsWith('v') || candidate.StartsWith('V')) candidate = candidate[1..];
                if (candidate.Length == 0 || !char.IsAsciiDigit(candidate[0]) || !IsValidVersion(candidate))
                    continue;
                return candidate;
            }
        }
        return null;
    }

    /// Merges live GitHub release lines with curated built-in notes so future releases appear automatically while
    /// offline, rate-limited, or unusually formatted commits still explain what changed.
    public static List<Change> Merge(IEnumerable<Change> live, string plugin, string? after, int limit = 25)
    {
        if (limit <= 0) return [];
        var byVersion = new Dictionary<string, string>(StringComparer.Ordinal);
        foreach (var change in live)
        {
            if (!IsValidVersion(change.Version)) continue;
            if (!string.IsNullOrWhiteSpace(after) && VersionAtLeast(after, change.Version)) continue;
            if (!string.IsNullOrEmpty(change.Line)) byVersion[change.Version] = change.Line;
        }
        foreach (var change in BuiltInChanges(plugin, after, limit))
            byVersion[change.Version] = change.Line;
        var sorted = byVersion.Keys.ToList();
        sorted.Sort(CompareDescending);
        return [.. sorted.Take(limit).Select(v => new Change(v, byVersion[v]))];
    }

    /// Curated built-in release notes newer than `after`, newest first.
    public static List<Change> BuiltInChanges(string plugin, string? after, int limit = 25)
    {
        if (limit <= 0 || !BuiltInNotes.TryGetValue(plugin, out var all)) return [];
        var hasValidAfter = !string.IsNullOrWhiteSpace(after) && IsValidVersion(after);
        return [.. all.Where(c => !hasValidAfter || !VersionAtLeast(after, c.Version)).Take(limit)];
    }

    /// The newest version the list names (the one an update gets), or null.
    public static string? Newest(IReadOnlyList<Change> changes) => changes.Count > 0 ? changes[0].Version : null;

    /// Best human-readable target version for an update card: prefers a real version from `changes` over a raw Git SHA
    /// or older minimum target, and falls back to `fallbackTo` or the plugin's known required version.
    public static string? BestTargetVersion(string? liveNewest, string? fallbackTo, string plugin)
    {
        var trimmedFallback = string.IsNullOrWhiteSpace(fallbackTo) ? null : fallbackTo.Trim();
        var knownDefault = DefaultTargetVersion(plugin);
        var baseline = trimmedFallback != null && !IsCommitSha(trimmedFallback)
            ? trimmedFallback
            : knownDefault ?? trimmedFallback;
        var live = string.IsNullOrWhiteSpace(liveNewest) ? null : liveNewest.Trim();
        if (live == null) return baseline;
        if (baseline == null || IsCommitSha(baseline)) return live;
        return CompareVersions(live, baseline) is { } cmp ? (cmp >= 0 ? live : baseline) : live;
    }

    /// "0.0.9 → 0.1.0", "0.1.0 · newer build", "New · 0.1.0", "To 0.1.0", "0.0.9 → newest", or null.
    public static string? VersionLine(string? from, string? to, bool setUp)
    {
        var f = string.IsNullOrWhiteSpace(from) ? null : from.Trim();
        var t = string.IsNullOrWhiteSpace(to) ? null : to.Trim();
        return (f, t) switch
        {
            (not null, not null) => string.Equals(f, t, StringComparison.Ordinal) ? $"{f} · newer build" : $"{f} → {t}",
            (null, not null) => setUp ? $"New · {t}" : $"To {t}",
            (not null, null) => $"{f} → newest",
            _ => null,
        };
    }

    /// Guaranteed plain-English explanation when an update card has no per-version lines.
    public static string FallbackSummary(string plugin, string? from, string? to, bool setUp, string? botsNote = null, string? description = null)
    {
        var title = DisplayTitle(plugin);
        if (setUp)
        {
            return plugin switch
            {
                PushPluginName => "Installs Mobile Link for lock-screen alerts, question and draft cards, shared tasks, goals, and live activity updates.",
                BrowserPluginName => "Installs Browser so you can watch a bot’s browser live and take over when it needs you.",
                ScreenPluginName => "Installs Screen Sharing so you can see and control your Mac from here (the Mac helper needs separate authorization).",
                ProactivePluginName => "Installs Proactive for open-loop tracking, quiet background checks, and daily briefs (starts off until enabled).",
                _ => !string.IsNullOrWhiteSpace(description) ? description.Trim() : $"Installs {title} on Hermes.",
            };
        }
        if (!string.IsNullOrWhiteSpace(from) && !string.IsNullOrWhiteSpace(to) && string.Equals(from, to, StringComparison.Ordinal))
        {
            if (!string.IsNullOrWhiteSpace(botsNote))
                return $"Brings the remaining bots onto version {to} so every bot has the same features and fixes.";
            return $"Reinstalls version {to} with the latest build fixes for {title}.";
        }
        return plugin switch
        {
            PushPluginName => "Upgrades Mobile Link with the latest fixes and features for notifications, interactive cards, tasks, and goals.",
            BrowserPluginName => "Upgrades Browser with the latest live browser watching, takeover, and Hermes compatibility fixes.",
            ProactivePluginName => "Upgrades Proactive with the latest improvements to open-loop tracking, suggestions, and chat hand-offs.",
            _ => !string.IsNullOrWhiteSpace(description)
                ? $"Updates {title} to the newest available version. {description.Trim()}"
                : $"Updates {title} with the latest fixes and improvements.",
        };
    }

    /// Fetches live release commits from GitHub for `plugin`; returns empty on offline/rate-limit/error.
    public static async Task<List<Change>> FetchLiveAsync(string plugin, string? after, int limit = 25,
        HttpClient? http = null, CancellationToken ct = default)
    {
        if (CommitsUrl(plugin) is not { } url) return [];
        try
        {
            using var req = new HttpRequestMessage(HttpMethod.Get, url);
            req.Headers.Accept.Add(new MediaTypeWithQualityHeaderValue("application/vnd.github+json"));
            req.Headers.UserAgent.ParseAdd("InkBot");
            using var res = await (http ?? SharedHttp).SendAsync(req, HttpCompletionOption.ResponseContentRead, ct).ConfigureAwait(false);
            if (!res.IsSuccessStatusCode) return [];
            var text = await res.Content.ReadAsStringAsync(ct).ConfigureAwait(false);
            return Parse(text, plugin, after, limit);
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested)
        {
            throw;
        }
        catch (Exception)
        {
            return [];
        }
    }

    // ---------------------------------------------------------------- Cleaning commit lines

    /// A bracketed aside with a code name in it: a snake_case word, a dotted name or anything in backticks.
    private static readonly Regex CodeAside = new(
        @"\s*\([^()]*(?:\b[A-Za-z0-9]+_\w+|\b[a-z]\w+\.[a-z]\w+\b|`[^`]*`)[^()]*\)",
        RegexOptions.Compiled);

    /// A bracketed internal attribution or issue tag: `(owner 2026-11-23)`, `(issue #11)`, `(inkbot#413)`.
    private static readonly Regex MetaAside = new(
        @"\s*\((?:owner\b[^()]*|issue\s+#\d+[^()]*|[a-z0-9-]+#\d+[^()]*)\)",
        RegexOptions.Compiled | RegexOptions.IgnoreCase);

    /// "after an update the app reads …; the add-on says …" → "After an update the app reads …".
    public static string Tidy(string text)
    {
        var words = text.Trim();
        var semicolon = words.IndexOf(';');
        if (semicolon >= 0) words = words[..semicolon].Trim();
        if (words.Count(c => c == '(') > words.Count(c => c == ')'))
        {
            var open = words.LastIndexOf('(');
            if (open >= 0) words = words[..open].Trim();
        }
        words = CodeAside.Replace(words, "");
        words = MetaAside.Replace(words, "").Trim();
        if (words.Length > 120) words = words[..119].Trim() + "…";
        if (words.Length == 0) return "";
        return char.ToUpperInvariant(words[0]) + words[1..];
    }

    // ---------------------------------------------------------------- Curated built-in release notes

    public static readonly IReadOnlyDictionary<string, IReadOnlyList<Change>> BuiltInNotes =
        new Dictionary<string, IReadOnlyList<Change>>(StringComparer.Ordinal)
        {
            [PushPluginName] =
            [
                new("0.1.0", "Mobile Link for lock-screen alerts, question and draft cards, shared tasks, goals, and live activity updates"),
            ],
            [BrowserPluginName] =
            [
                new("0.1.0", "Browser watching and takeover, with alerts when a bot asks for your browser"),
            ],
            [ProactivePluginName] =
            [
                new("0.1.0", "Proactive reminders with open-loop tracking, quiet background checks, and daily briefs"),
            ],
            [ScreenPluginName] =
            [
                new("0.1.0", "Screen sharing from your Mac, with separate helper authorization"),
            ],
        };
}
