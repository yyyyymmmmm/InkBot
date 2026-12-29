using Hermes.Core.BotPages;
using Hermes.Core.QuickActions;
using InkBot.Pages;

namespace InkBot.Shell;

/// Where a sidebar row goes. The Mac sidebar's places (App/Mac/MacSidebar.swift) and More's pages
/// (App/Pages/More/Kit/MorePages.swift), in the same order and with the same names.
public sealed record Place(string Id, string Title, string Glyph, string Section, Type Page, string[] Keywords)
{
    /// Each feature registers its page here, replacing the placeholder.
    public Type Page { get; set; } = Page;
    public Func<bool, Microsoft.UI.Xaml.FrameworkElement?>? Badge { get; set; }
    public Func<string?>? BadgeAccessibility { get; set; }
}

public static class Places
{
    public static event Action? BadgesChanged;
    public static void InvalidateBadges() => BadgesChanged?.Invoke();
    public const string Main = "main", Tools = "tools";

    /// Navigation, search and the Places flyout share each destination's glyph.
    public static readonly List<Place> All =
    [
        new("sessions", "Sessions", ShellIcons.Sessions, Main, typeof(SessionsPage), ["chats", "history"]),
        new("jobs", "Jobs", ShellIcons.Jobs, Main, typeof(PlaceholderPage), ["cron", "schedule"]),
        new("artifacts", "Artifacts", ShellIcons.Artifacts, Main, typeof(PlaceholderPage), ["files", "images"]),
        // First ordinary Tool, not a forced sidebar preference. The old name still finds this same place.
        new(QuickTileStore.RowID, "Favorites", ShellIcons.Favorites, Tools, typeof(PlaceholderPage),
            [.. MoreSearch.PageKeywords["favorites"], "Quick Actions", "tiles", "actions", "quick"]),
        new("briefs", "Briefs", ShellIcons.Briefs, Tools, typeof(PlaceholderPage), ["cron", "digest", "scheduled", "updates"]),
        new("tasks", "Tasks", ShellIcons.Tasks, Tools, typeof(PlaceholderPage), ["todo"]),
        new("files", "Files", ShellIcons.Files, Tools, typeof(PlaceholderPage), ["folder", "browse"]),
        new("review", "Changes", ShellIcons.Changes, Tools, typeof(PlaceholderPage), ["diff", "review", "git"]),
        new("terminal", "Terminal", ShellIcons.Terminal, Tools, typeof(PlaceholderPage), ["shell", "console"]),
        new("kanban", "Kanban", ShellIcons.Kanban, Tools, typeof(PlaceholderPage), ["board", "tasks"]),
        new("tiles", "Tiles", ShellIcons.Tiles, Tools, typeof(PlaceholderPage), ["dashboard"]),
        new("command-center", "Status & Maintenance", ShellIcons.Maintenance, Tools, typeof(PlaceholderPage), ["status", "logs", "doctor"]),
        new("usage", "Usage", ShellIcons.Usage, Tools, typeof(PlaceholderPage), ["cost", "tokens", "limits"]),
        new("spawn-tree", "Spawn Tree", ShellIcons.SpawnTree, Tools, typeof(PlaceholderPage), ["subagents", "helpers"]),
        new("star-map", "Star Map", ShellIcons.StarMap, Tools, typeof(PlaceholderPage), ["memory", "skills"]),
        new("marketplace", "Marketplace", ShellIcons.Marketplace, Tools, typeof(PlaceholderPage), ["plugins", "store"]),
        new("profiles", "Bot Profiles", ShellIcons.Profiles, Tools, typeof(PlaceholderPage), ["soul", "persona"]),
        new("messaging", "Messaging", ShellIcons.Messaging, Tools, typeof(PlaceholderPage), ["telegram", "whatsapp", "slack"]),
        new("capabilities", "Capabilities", ShellIcons.Capabilities, Tools, typeof(PlaceholderPage), ["skills", "connectors", "tools"]),
        new("webhooks", "Webhooks", ShellIcons.Webhooks, Tools, typeof(PlaceholderPage), ["hooks", "triggers"]),
        new("import-sessions", "Import Sessions", ShellIcons.ImportSessions, Tools, typeof(PlaceholderPage), ["claude", "codex"]),
        new("settings", "Settings", ShellIcons.Settings, Tools, typeof(PlaceholderPage), ["preferences", "appearance"]),
    ];

    public static Place Get(string id) => All.First(p => p.Id == id);

    /// A feature claims its place: Places.Register("jobs", typeof(JobsPage)).
    public static void Register(string id, Type page) => Get(id).Page = page;
}

/// Segoe Fluent Icons. Keep the registry independent of XAML: menu and navigation
/// hosts create their own FontIcon instances and inherit their local foreground.
internal static class ShellIcons
{
    public const string Sessions = "\uE8BD";
    public const string Jobs = "\uE823";
    public const string Artifacts = "\uE8B9";
    public const string Favorites = "\uE735";
    public const string Briefs = "\uE8A1";
    public const string Tasks = "\uE9D5";
    public const string Files = "\uE8B7";
    public const string Changes = "\uF28B";
    public const string Terminal = "\uE756";
    public const string Kanban = "\uF207";
    public const string Tiles = GridView;
    public const string Maintenance = "\uE9D9";
    public const string Usage = "\uE9D2";
    public const string SpawnTree = "\uEF90";
    public const string StarMap = "\uE734";
    public const string Marketplace = "\uE719";
    public const string Profiles = "\uE77B";
    public const string Messaging = Sessions;
    public const string Capabilities = "\uE90F";
    public const string Webhooks = "\uE71B";
    public const string ImportSessions = "\uE8B5";
    public const string Settings = "\uE713";
    public const string Back = "\uE72B";
    public const string Forward = "\uE72A";
    public const string Close = "\uE711";
    public const string Bot = "\uE99A";
    public const string NewBot = "\uE710";
    public const string AllTools = GridView;
    public const string KeyboardShortcuts = "\uE765";
    public const string Support = "\uE897";
    public const string Updates = "\uE895";
    public const string Pin = "\uE718";
    public const string ListView = "\uEA37";
    public const string GridView = "\uF0E2";
    public const string Muted = "\uE7ED";
    public const string Hidden = "\uED1A";
    public const string Collapsed = "\uE76C";
    public const string Expanded = "\uE70D";
}
