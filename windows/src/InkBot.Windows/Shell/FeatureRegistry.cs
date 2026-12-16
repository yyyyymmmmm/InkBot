namespace InkBot.Shell;

/// Each ported feature adds one line here: its Register() claims places, chat hooks and part renderers.
/// One line per feature keeps parallel work from colliding anywhere else.
public static class FeatureRegistry
{
    public static void RegisterAll()
    {
        // Features register below, one line each, in PARITY.md order.
        Features.Gateways.GatewaysFeature.Register();
        Features.Heads.HeadsFeature.Register();
        Features.Questions.QuestionsFeature.Register();
        Features.Transcript.TranscriptFeature.Register();
        Features.Attachments.AttachmentsFeature.Register();
        InkBot.Features.Composer.ComposerFeature.Register();
        Features.Bots.BotsFeature.Register();
        Features.Sessions.SessionsFeature.Register();
        InkBot.Features.Jobs.JobsFeature.Register();
        Features.Settings.SettingsFeature.Register();
        Features.Workspace.WorkspaceFeature.Register();
        Features.Kanban.KanbanFeature.Register();
        Features.Tasks.TasksFeature.Register();
        Features.Briefs.BriefsFeature.Register();
        Features.Artifacts.ArtifactsFeature.Register();
        InkBot.Features.BotPages.BotPagesFeature.Register();
        InkBot.Features.Insights.InsightsFeature.Register();
        InkBot.Features.Capabilities.CapabilitiesFeature.Register();
        InkBot.Features.Capabilities.PluginPagesService.Register();
        InkBot.Features.ConnectApps.ConnectAppsFeature.Register();
        InkBot.Features.Notifications.NotificationsFeature.Register();
        InkBot.Features.TypeToChat.TypeToChatFeature.Register();   // MacTypeToChat: keys typed with nothing focused go to the open chat
        InkBot.Features.ChatFind.ChatFindFeature.Register();
        InkBot.Features.QuickActions.QuickActionsFeature.Register();   // the Quick Actions page (Ctrl+Shift+K, the Mac's ⇧⌘K)
        InkBot.Features.Groups.GroupManageFeature.Register();   // [groups] the room row menu, Group Info, the bots picker, Add to Group Chat…
        InkBot.Features.Voice.ReadAloudFeature.Register();   // [WIN-54] Read Aloud on a reply, Read Replies Aloud
        InkBot.Features.Voice.VoiceMemosFeature.Register();  // Voice Memos recorder, draft chip & transcript player
        InkBot.Features.Voice.DictationFeature.Register();   // Dictation with live words
        InkBot.Features.Voice.TalkFeature.Register();        // Live & Classic Talk voice sessions
        InkBot.Features.Browser.BrowserFeature.Register();   // Watch Browser viewer, tabs, Chrome profiles & chat card
        InkBot.Features.Coding.CodingFeature.Register();     // Coding Pipeline View, PR Cards & interactive diffs
        InkBot.Features.PhoneCalls.PhoneCallsFeature.Register(); // Phone Calls, samplehost setup, live call window & history
        InkBot.Features.Threads.ThreadsFeature.Register();       // Inline thread cards and thread window
        InkBot.Features.ChatIntro.ChatIntroFeature.Register();   // [WIN-CHAT-INTRO] the empty chat's intro
#if !HERMES_SHIP_RELEASE
        Services.ProofWalks.Register();   // the CI's /new, Auto-Archive and Keyboard Shortcuts pictures
#endif
    }
}
