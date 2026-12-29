using NativeDesign = Hermes.Core.Settings.NativeDesign;
using InkBot.Features.Settings;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Windows.UI.ViewManagement;
using Hermes.Core.Activity;
using Hermes.Core.Chat;
using Hermes.Core.Net;
using InkBot.Services;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;

namespace InkBot.Features.Transcript;

/// The shelf above the message box (App/Chat/Activity/ActivityShelfView.swift, ShelfBodies.swift, SubagentBodies.swift):
/// one card whose header reads the chips ("Tasks 2/5 · 1 helper · Goal active · Turn 3/20"), opening on the task list,
/// each helper (with Steer and Stop) and the goal (with its menu).
public sealed class ActivityShelf
{
    private readonly ChatSession _session;
    private readonly ActivityStore _store;
    private readonly BackgroundTasksPanel _backgroundPanel;
    private readonly Border _card = new();
    private readonly Button _header = new()
    {
        Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent), BorderThickness = new Thickness(0),
        HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch,
        Padding = new Thickness(NativeDesign.PadX, NativeDesign.PadY, NativeDesign.PadX, NativeDesign.PadY),
        IsTabStop = true, UseSystemFocusVisuals = true,
    };
    private readonly ScrollViewer _details = new()
    {
        MaxHeight = 320, VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
        HorizontalScrollMode = ScrollMode.Disabled, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
        Margin = new Thickness(NativeDesign.PadX, 0, NativeDesign.PadX, NativeDesign.PadY),
        Visibility = Visibility.Collapsed,
    };
    private readonly UISettings _settings = new();
    private Microsoft.UI.System.ThemeSettings? _windowTheme;
    private FrameworkElement? _host;
    private bool _narrow;
    private bool Animate => _settings.AnimationsEnabled && !ThemeService.SystemHighContrast && !ThemeService.State.HighContrast;
    private readonly Microsoft.UI.Dispatching.DispatcherQueue _ui = Microsoft.UI.Dispatching.DispatcherQueue.GetForCurrentThread();
    private readonly Dictionary<string, BotDeliveryState> _dismissedTeammates = [];
    private IReadOnlyList<BotDeliveryRow> _teammates = [];
    private bool _teammatesUnsupported;
    private bool _teammatesPolling;
    private Button? _teammatesButton;
    private Button? _backgroundButton;
    private bool _teammatesOpen;
    private bool _open;
    private bool _backgroundOpen;
    private string? _lastKey;
    private static readonly Dictionary<string, string> SteerDrafts = [];

    public FrameworkElement View => _card;

    /// Running background processes panel hosted inside the `"Background"` shelf piece.
    public BackgroundTasksPanel BackgroundPanel => _backgroundPanel;

    public ActivityShelf(ChatSession session, ActivityStore store)
    {
        _session = session;
        _store = store;
        _backgroundPanel = new BackgroundTasksPanel(session, store);
        // The process panel already refreshes its own output and timers. Keep other controls focused.
        _backgroundPanel.ProcessesChanged += () => Refresh();
        var panel = new StackPanel();
        panel.Children.Add(_header);
        panel.Children.Add(_details);
        _card.Child = panel;
        AutomationProperties.SetAutomationId(_header, "chat.shelf.toggle");
        _header.Click += (_, _) => ToggleShelf();
        _card.BorderThickness = new Thickness(1);
        _card.Visibility = Visibility.Collapsed;
        _card.KeyDown += (_, e) =>
        {
            if (!_open || e.Handled || e.Key != global::Windows.System.VirtualKey.Escape) return;
            e.Handled = true;
            ToggleShelf();
        };
        _card.Loaded += OnLoaded;
        _card.Unloaded += OnUnloaded;
    }

    private void OnLoaded(object sender, RoutedEventArgs args)
    {
        _host = _card.Parent as FrameworkElement;
        if (_host != null) _host.SizeChanged += OnHostSizeChanged;
        if (App.Window is { } window)
        {
            _windowTheme = Microsoft.UI.System.ThemeSettings.CreateForWindowId(window.AppWindow.Id);
            _windowTheme.Changed += OnSystemChanged;
        }
        _settings.ColorValuesChanged += OnSystemChanged;
        if (OperatingSystem.IsWindowsVersionAtLeast(10, 0, 19041)) _settings.AnimationsEnabledChanged += OnSystemChanged;
        _settings.TextScaleFactorChanged += OnSystemChanged;
        ThemeService.Changed += OnAppearanceChanged;
        _backgroundPanel.SetAttached(true);
        OnAppearanceChanged();
        _ = RefreshTeammateWaitsAsync();
    }

    private void OnUnloaded(object sender, RoutedEventArgs args)
    {
        ThemeService.Changed -= OnAppearanceChanged;
        _settings.ColorValuesChanged -= OnSystemChanged;
        if (OperatingSystem.IsWindowsVersionAtLeast(10, 0, 19041)) _settings.AnimationsEnabledChanged -= OnSystemChanged;
        _settings.TextScaleFactorChanged -= OnSystemChanged;
        if (_windowTheme != null) _windowTheme.Changed -= OnSystemChanged;
        _windowTheme = null;
        if (_host != null) _host.SizeChanged -= OnHostSizeChanged;
        _host = null;
        _backgroundPanel.SetAttached(false);
    }

    private void OnSystemChanged(object sender, object args) => _ui.TryEnqueue(() =>
    {
        if (!_card.IsLoaded || AppShutdown.Stopping) return;
        ThemeService.RefreshContrastBrushes();
        OnAppearanceChanged();
    });

    // Measure the available chat column, never the shrink-wrapped button itself.
    private bool Narrow => _host is { ActualWidth: > 0 } host && host.ActualWidth < 320 * _settings.TextScaleFactor;

    private void OnHostSizeChanged(object sender, SizeChangedEventArgs args)
    {
        if (_narrow == Narrow) return;
        _narrow = Narrow;
        if (!_open) Refresh(force: true);
    }

    private void OnAppearanceChanged()
    {
        _narrow = Narrow;
        _backgroundPanel.AnimateMeter = Animate;
        _card.Background = Res<Brush>("InkBotPromptCardBrush");
        _card.BorderBrush = Res<Brush>("InkBotPromptEdgeBrush");
        Refresh(force: true);
    }

    private void ToggleShelf()
    {
        _open = !_open;
        if (_open && _backgroundPanel.RunningProcesses.Count > 0) _backgroundOpen = true;
        Refresh(force: true);
        _header.Focus(FocusState.Programmatic);
    }

    private async Task RefreshTeammateWaitsAsync()
    {
        if (_teammatesUnsupported || _teammatesPolling) return;
        _teammatesPolling = true;
        try
        {
            var result = await TeammateWaitsApi.ListAsync(_session.Client.Rpc, _session.Profile);
            if (result.Unsupported)
            {
                _teammatesUnsupported = true;
                _teammates = [];
                return;
            }
            _teammates = result.Rows;
            _ui.TryEnqueue(() => { if (!AppShutdown.Stopping) Refresh(force: true); });
        }
        catch (Exception) { }
        finally { _teammatesPolling = false; }
    }

    private IReadOnlyList<BotDeliveryRow> VisibleTeammates()
    {
        var now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
        return [.. _teammates.Where(r => !r.IsStale(now)
            && (!_dismissedTeammates.TryGetValue(r.DeliveryId, out var dismissed) || dismissed != r.State))];
    }

    /// Redraws from the store's snapshot, active background tasks, and unsettled teammate deliveries; hidden while empty.
    public void Refresh(bool force = false)
    {
        var a = _store.Snapshot;
        var bg = _backgroundPanel.RunningProcesses;
        var teammates = VisibleTeammates();
        if (_card.IsLoaded && (_session.Busy || bg.Count > 0)) _backgroundPanel.EnsurePolling();
        if (bg.Count == 0) _backgroundOpen = false;

        if (teammates.Count == 0) _teammatesOpen = false;

        if (a.Todos.Count == 0 && a.RetainedTodos.Count == 0 && a.Subagents.Count == 0 && a.Goal == null
            && a.UnreadHelperFailures.Count == 0 && bg.Count == 0 && teammates.Count == 0)
        {
            _open = false;
            _backgroundButton = _teammatesButton = null;
            _lastKey = null;
            UiTree.DetachFromParent(_backgroundPanel);
            UiTree.DeactivateProgressRings(_card);
            _card.Visibility = Visibility.Collapsed;
            _header.Content = null;
            _details.Content = null;
            _details.Visibility = Visibility.Collapsed;
            return;
        }
        var todos = a.LiveTodos is { Count: > 0 } current ? current : a.RetainedTodos;
        var helpers = a.Subagents.Concat(a.UnreadHelperFailures).DistinctBy(child => child.Id).ToList();
        var key = $"{_open}|{_backgroundOpen}|{_teammatesOpen}|{a.HasLiveSubagents}|{a.Control.PendingAction}|{a.Goal?.Title}|{a.Goal?.Status}|"
            + $"{string.Join(";", todos.Select(t => $"{t.Status}:{t.Content}"))}|"
            + $"{string.Join(";", a.Subagents.Select(c => $"{c.Id}:{(int)c.Status}:{c.Goal}:{SubagentWords.RowLine(c)}"))}|"
            + $"{string.Join(";", bg.Select(b => $"{b.Id}:{b.FullHeadline}"))}|"
            + $"{string.Join(";", teammates.Select(t => $"{t.DeliveryId}:{(int)t.State}:{t.StatusLine}"))}";
        key += $"|live:{a.LiveTodos != null}|failed:{string.Join(";", a.UnreadHelperFailures.Select(c => c.Id))}";
        if (!force && key == _lastKey) return;
        _lastKey = key;
        _backgroundButton = _teammatesButton = null;

        _card.Visibility = Visibility.Visible;
        _card.HorizontalAlignment = _open ? HorizontalAlignment.Stretch : HorizontalAlignment.Center;
        _card.CornerRadius = _header.CornerRadius = new CornerRadius(_open ? NativeDesign.ExpandedRadius : NativeDesign.Radius);
        var ids = a.LiveSubagents.Select(c => c.Id).Distinct().ToArray();
        var chinese = WorkCapsule.Chinese;
        var hasPlanOrHelpers = a.LiveTodos is { Count: > 0 } || ids.Length > 0;
        var chips = new List<string>();
        if (a.LiveTodos is { Count: > 0 } live)
            chips.Add(chinese ? $"待办 {live.Count(t => t.Status == TodoStatus.Completed)}/{live.Count}" : TodoRules.ChipWords(live, false));
        else if (a.RetainedTodos.Count > 0) chips.Add(TodoRules.ChipWords(a.RetainedTodos, true));
        if (helpers.Count > 0)
            chips.Add(ids.Length == 0 ? SubagentWords.CountLine(helpers) : chinese ? $"{ids.Length} 个助手" : SubagentRules.ChipWords(ids.Length));
        if (a.HasLiveSubagents && a.UnreadHelperFailures.Count > 0)
            chips.Add(SubagentWords.CountLine(a.UnreadHelperFailures));
        var jobIndex = chips.Count;
        if (bg.Count > 0) chips.Add(WorkCapsule.JobTitle(bg, hasPlanOrHelpers));
        if (teammates.Count > 0)
            chips.Add(TeammateWaitsSummary.From(teammates).PillWords);
        if (a.Goal is { } goal) chips.Add(ControlRules.ChipWords(goal));

        UiTree.DetachFromParent(_backgroundPanel);
        UiTree.DeactivateProgressRings(_card);

        var summary = string.Join(" · ", chips);
        var mixed = (hasPlanOrHelpers && bg.Count > 0) || (a.LiveTodos is { Count: > 0 } && ids.Length > 0);
        var compact = !_open && teammates.Count == 0 && a.Control.PendingAction == null && a.UnreadHelperFailures.Count == 0
            && (hasPlanOrHelpers || bg.Count > 0)
            && !(_narrow && mixed);
        var content = new Grid { ColumnSpacing = NativeDesign.Gap, IsHitTestVisible = false };
        content.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        content.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        FrameworkElement label = compact
            ? WorkCapsule.Build(a, ids, bg, Animate, ThemeService.SystemHighContrast || ThemeService.State.HighContrast)
            : new TextBlock
            {
                Text = summary, FontSize = NativeDesign.SummarySize, FontWeight = FontWeights.SemiBold,
                TextWrapping = TextWrapping.Wrap, MaxLines = 2, TextTrimming = TextTrimming.CharacterEllipsis,
            };
        var arrow = WorkCapsule.Chevron(_open);
        Grid.SetColumn(arrow, 1);
        AutomationProperties.SetAccessibilityView(label, AccessibilityView.Raw);
        AutomationProperties.SetAccessibilityView(arrow, AccessibilityView.Raw);
        content.Children.Add(label);
        content.Children.Add(arrow);
        _header.Content = content;
        if (bg.Count == 1) chips[jobIndex] = $"{NativeDesign.BackgroundCount(1, chinese)} · {bg[0].FullHeadline}";
        var spoken = string.Join(" · ", chips);
        AutomationProperties.SetName(_header, spoken);
        AutomationProperties.SetItemStatus(_header, _open ? (chinese ? "已展开" : "Expanded") : (chinese ? "已收起" : "Collapsed"));
        ToolTipService.SetToolTip(_header, spoken);
        _details.Visibility = _open ? Visibility.Visible : Visibility.Collapsed;
        var stack = new StackPanel { Spacing = NativeDesign.Gap };
        if (_open)
        {
            foreach (var t in todos) stack.Children.Add(TodoRow(t));
            if (helpers.Count > 1)
                stack.Children.Add(HelperStatusRows.BuildDisclosureRow(_session, helpers, _store));
            foreach (var child in helpers) stack.Children.Add(HelperRow(_session, child, compact: true, _store));
            if (bg.Count > 0)
            {
                stack.Children.Add(BackgroundPiece(bg));
                if (_backgroundOpen)
                {
                    _backgroundPanel.Rebuild();
                    stack.Children.Add(_backgroundPanel);
                }
            }
            if (teammates.Count > 0)
            {
                stack.Children.Add(TeammatesPiece(teammates));
                if (_teammatesOpen) stack.Children.Add(TeammatesBody(teammates));
            }
            if (a.Goal is { } g) stack.Children.Add(GoalRow(g, a.Control.PendingAction != null));
        }
        _details.Content = _open ? stack : null;
    }

    /// [v0.23.3+] "Waiting on Teammates" shelf disclosure piece (`bot_delivery.list`).
    private FrameworkElement TeammatesPiece(IReadOnlyList<BotDeliveryRow> rows)
    {
        var summary = TeammateWaitsSummary.From(rows);
        var grid = new Grid { ColumnSpacing = 8 };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var label = new TextBlock { Text = "Waiting on Teammates", FontSize = NativeDesign.SummarySize, FontWeight = FontWeights.SemiBold, VerticalAlignment = VerticalAlignment.Center };
        grid.Children.Add(label);

        var overview = new TextBlock
        {
            Text = summary.OverviewValue,
            FontSize = 12,
            Foreground = Res<Brush>(summary.NeedsAttention ? "SystemFillColorCautionBrush" : "TextFillColorSecondaryBrush"),
            VerticalAlignment = VerticalAlignment.Center,
        };
        Grid.SetColumn(overview, 1);
        grid.Children.Add(overview);

        var chevron = WorkCapsule.Chevron(_teammatesOpen);
        Grid.SetColumn(chevron, 2);
        grid.Children.Add(chevron);

        var btn = new Button
        {
            Content = grid,
            Background = Res<Brush>("SubtleFillColorSecondaryBrush"),
            BorderThickness = new Thickness(0),
            CornerRadius = new CornerRadius(8),
            Padding = new Thickness(10, 6, 10, 6),
            HorizontalAlignment = HorizontalAlignment.Stretch,
            HorizontalContentAlignment = HorizontalAlignment.Stretch,
        };
        AutomationProperties.SetAutomationId(btn, "chat.shelf.teammates");
        AutomationProperties.SetName(btn, $"Waiting on Teammates · {summary.OverviewValue}");
        AutomationProperties.SetItemStatus(btn, _teammatesOpen ? "Expanded" : "Collapsed");
        _teammatesButton = btn;
        btn.Click += (_, _) =>
        {
            _teammatesOpen = !_teammatesOpen;
            Refresh(force: true);
            (_teammatesButton ?? _header).Focus(FocusState.Programmatic);
        };
        return btn;
    }

    private FrameworkElement TeammatesBody(IReadOnlyList<BotDeliveryRow> rows)
    {
        var panel = new StackPanel { Spacing = 6, Padding = new Thickness(4, 2, 4, 2) };
        foreach (var row in rows)
        {
            var g = new Grid { ColumnSpacing = 8 };
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            var text = new StackPanel { Spacing = 2 };
            text.Children.Add(new TextBlock { Text = $"{row.Target} · {row.StatusLine}", FontSize = NativeDesign.SummarySize, FontWeight = FontWeights.SemiBold, TextWrapping = TextWrapping.Wrap });
            if (row.Preview.Length > 0)
                text.Children.Add(new TextBlock { Text = row.Preview, FontSize = 12, Foreground = Res<Brush>("TextFillColorSecondaryBrush"), MaxLines = 2, TextTrimming = TextTrimming.CharacterEllipsis });
            g.Children.Add(text);

            var dismiss = new Button { Content = "Dismiss", Padding = new Thickness(8, 2, 8, 2), FontSize = 12 };
            var captured = row;
            dismiss.Click += (_, _) => { _dismissedTeammates[captured.DeliveryId] = captured.State; Refresh(force: true); };
            Grid.SetColumn(dismiss, 1);
            g.Children.Add(dismiss);
            panel.Children.Add(g);
        }
        panel.Children.Add(new TextBlock
        {
            Text = BotDeliveryRow.NeverResentNotice,
            FontSize = 12,
            Foreground = Res<Brush>("TextFillColorSecondaryBrush"),
            TextWrapping = TextWrapping.Wrap,
        });
        return panel;
    }

    /// The `"Background"` shelf piece header showing running count and active chip; clicking toggles `BackgroundTasksPanel`.
    private FrameworkElement BackgroundPiece(IReadOnlyList<BackgroundProcess> running)
    {
        var grid = new Grid { ColumnSpacing = 8 };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        grid.Children.Add(WorkCapsule.Meter(Animate));

        var label = new TextBlock
        {
            Text = "Background",
            FontSize = NativeDesign.SummarySize,
            FontWeight = FontWeights.SemiBold,
            VerticalAlignment = VerticalAlignment.Center,
        };
        Grid.SetColumn(label, 1);
        grid.Children.Add(label);

        var count = new TextBlock
        {
            Text = $"{running.Count} running",
            FontSize = 12,
            Foreground = Res<Brush>("TextFillColorSecondaryBrush"),
            VerticalAlignment = VerticalAlignment.Center,
        };
        Grid.SetColumn(count, 2);
        grid.Children.Add(count);

        var chevron = WorkCapsule.Chevron(_backgroundOpen);
        Grid.SetColumn(chevron, 3);
        grid.Children.Add(chevron);

        var piece = new Button
        {
            Content = grid,
            Background = Res<Brush>("SubtleFillColorSecondaryBrush"),
            BorderThickness = new Thickness(0),
            CornerRadius = new CornerRadius(8),
            Padding = new Thickness(10, 6, 10, 6),
            HorizontalAlignment = HorizontalAlignment.Stretch,
            HorizontalContentAlignment = HorizontalAlignment.Stretch,
        };
        AutomationProperties.SetAutomationId(piece, "chat.shelf.background");
        AutomationProperties.SetName(piece, BackgroundProcess.FormatChipWords(running) ?? "Background task");
        AutomationProperties.SetItemStatus(piece, _backgroundOpen ? "Expanded" : "Collapsed");
        _backgroundButton = piece;
        piece.Click += (_, _) =>
        {
            _backgroundOpen = !_backgroundOpen;
            Refresh(force: true);
            (_backgroundButton ?? _header).Focus(FocusState.Programmatic);
        };
        return piece;
    }

    private static FrameworkElement TodoRow(TodoItem t)
    {
        var glyph = t.Status switch
        {
            TodoStatus.Completed => "", TodoStatus.InProgress => "", TodoStatus.Cancelled => "", _ => "",
        };
        var row = new Grid { ColumnSpacing = NativeDesign.Gap, Margin = new Thickness(t.Parent == null ? 0 : 18, 0, 0, 0) };
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        var icon = new FontIcon { Glyph = glyph, FontSize = 12, Foreground = Res<Brush>("TextFillColorSecondaryBrush") };
        AutomationProperties.SetAccessibilityView(icon, AccessibilityView.Raw);
        row.Children.Add(icon);
        var text = new TextBlock { Text = t.Content, FontSize = NativeDesign.SummarySize, TextWrapping = TextWrapping.Wrap };
        if (t.Status is TodoStatus.Completed or TodoStatus.Cancelled)
        {
            text.Foreground = Res<Brush>("TextFillColorTertiaryBrush");
            text.TextDecorations = Windows.UI.Text.TextDecorations.Strikethrough;
        }
        Grid.SetColumn(text, 1);
        var state = t.Status == TodoStatus.InProgress ? "In progress" : t.Status.ToString();
        AutomationProperties.SetName(text, $"{state}: {t.Content}");
        row.Children.Add(text);
        return row;
    }

    /// One helper: its goal, status and timer, its newest step; clicking opens `HelperStatusRows.ShowTailDialogAsync`;
    /// while it runs, Steer (a box) and Stop.
    internal static FrameworkElement HelperRow(ChatSession session, SubagentProgress child, bool compact, ActivityStore? store = null)
    {
        var stack = new StackPanel { Spacing = 2 };
        var top = new Grid();
        top.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        top.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var titleBtn = new Button
        {
            Content = new TextBlock { Text = child.Goal, FontSize = NativeDesign.SummarySize, FontWeight = FontWeights.SemiBold, TextTrimming = TextTrimming.CharacterEllipsis },
            Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent),
            BorderThickness = new Thickness(0),
            Padding = new Thickness(0),
            HorizontalAlignment = HorizontalAlignment.Stretch,
            HorizontalContentAlignment = HorizontalAlignment.Left,
        };
        AutomationProperties.SetName(titleBtn, SubagentWords.RowAccessibilityLabel(child));
        titleBtn.Click += async (_, _) => await HelperStatusRows.ShowTailDialogAsync(titleBtn.XamlRoot, session, child, store);
        top.Children.Add(titleBtn);
        var now = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() / 1000.0;
        var status = new TextBlock
        {
            Text = $"{SubagentWords.Status(child.Status)} · {SubagentWords.Timer(child, now)}", FontSize = 12,
            Foreground = Res<Brush>(child.Status == SubagentStatus.Failed ? "SystemFillColorCriticalBrush" : "TextFillColorSecondaryBrush"),
        };
        var right = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, VerticalAlignment = VerticalAlignment.Center };
        right.Children.Add(status);
        var detailsBtn = new Button
        {
            Content = "Details", FontSize = 12, Padding = new Thickness(8, 2, 8, 2),
            Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent), BorderThickness = new Thickness(1),
            BorderBrush = Res<Brush>("CardStrokeColorDefaultBrush"), CornerRadius = new CornerRadius(6),
        };
        AutomationProperties.SetAutomationId(detailsBtn, "activity.helper.details." + child.Id);
        AutomationProperties.SetName(detailsBtn, $"Details: {child.Goal}");
        detailsBtn.Click += async (_, _) => await HelperStatusRows.ShowTailDialogAsync(detailsBtn.XamlRoot, session, child, store);
        right.Children.Add(detailsBtn);
        Grid.SetColumn(right, 1);
        top.Children.Add(right);
        stack.Children.Add(top);
        stack.Children.Add(new TextBlock
        {
            Text = SubagentWords.RowLine(child), FontSize = 12, TextTrimming = TextTrimming.CharacterEllipsis, MaxLines = compact ? 1 : 3,
            TextWrapping = TextWrapping.Wrap, Foreground = Res<Brush>("TextFillColorSecondaryBrush"),
        });
        AutomationProperties.SetName(stack, SubagentWords.RowAccessibilityLabel(child));
        if (child.IsLive && session.RuntimeId is { } runtime)
        {
            var note = new TextBlock { FontSize = 12, Foreground = Res<Brush>("TextFillColorTertiaryBrush"), Visibility = Visibility.Collapsed };
            var steerRow = new Grid { ColumnSpacing = 6, Margin = new Thickness(0, 4, 0, 0) };
            steerRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            steerRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            steerRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            var box = new TextBox
            {
                PlaceholderText = SubagentWords.SteerPlaceholder, FontSize = 12,
                Text = SteerDrafts.TryGetValue(child.Id, out var savedDraft) ? savedDraft : "",
            };
            AutomationProperties.SetName(box, $"{SubagentWords.SteerPlaceholder}: {child.Goal}");
            box.TextChanged += (_, _) => SteerDrafts[child.Id] = box.Text;
            var steer = new Button { Content = SubagentWords.Steer, FontSize = 12 };
            var stop = new Button { Content = SubagentWords.Stop, FontSize = 12 };
            AutomationProperties.SetName(steer, $"{SubagentWords.Steer}: {child.Goal}");
            AutomationProperties.SetName(stop, $"{SubagentWords.Stop}: {child.Goal}");
            Grid.SetColumn(steer, 1);
            Grid.SetColumn(stop, 2);
            steerRow.Children.Add(box);
            steerRow.Children.Add(steer);
            steerRow.Children.Add(stop);
            steer.Click += async (_, _) =>
            {
                if (ActivityStore.Steer(runtime, session.Profile, child.Id, box.Text) is not { } req) return;
                try
                {
                    var answer = await session.CallAsync(req.Method, req.Params, ActivityStore.ReadTimeout);
                    var queued = ActivityStore.ReadSteer(answer) == SteerOutcome.Queued;
                    note.Text = queued ? SubagentWords.SteerQueued : SubagentWords.Rejected;
                    if (queued) { SteerDrafts.Remove(child.Id); box.Text = ""; }
                }
                catch (GatewayException x) { note.Text = x.Message; }
                note.Visibility = Visibility.Visible;
            };
            stop.Click += async (_, _) =>
            {
                var req = ActivityStore.StopChild(runtime, session.Profile, child.Id);
                try
                {
                    var answer = await session.CallAsync(req.Method, req.Params, ActivityStore.ReadTimeout);
                    if (ActivityStore.ReadInterrupt(answer)) { note.Text = SubagentWords.StopRequested; note.Visibility = Visibility.Visible; }
                }
                catch (GatewayException x) { note.Text = x.Message; note.Visibility = Visibility.Visible; }
            };
            stack.Children.Add(steerRow);
            stack.Children.Add(note);
        }
        return new Border
        {
            Child = stack, Padding = new Thickness(10, 6, 10, 6), CornerRadius = new CornerRadius(8),
            Background = Res<Brush>("SubtleFillColorSecondaryBrush"),
        };
    }

    /// The goal: its title and state, and its ⋯ menu (Pause / Resume / Resume Now / Clear Goal…).
    private FrameworkElement GoalRow(GoalSnapshot goal, bool pending)
    {
        var grid = new Grid { ColumnSpacing = 8 };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var words = new StackPanel();
        words.Children.Add(new TextBlock { Text = goal.Title, FontSize = NativeDesign.SummarySize, FontWeight = FontWeights.SemiBold, TextWrapping = TextWrapping.Wrap });
        words.Children.Add(new TextBlock { Text = ControlRules.ChipWords(goal), FontSize = 12, Foreground = Res<Brush>("TextFillColorSecondaryBrush") });
        grid.Children.Add(words);
        var menu = new MenuFlyout();
        foreach (var item in GoalWords.Menu(goal))
        {
            var entry = new MenuFlyoutItem { Text = item.Title, IsEnabled = !pending && item.Action != null };
            if (item.Destructive) entry.Foreground = Res<Brush>("SystemFillColorCriticalBrush");
            var action = item.Action;
            var confirm = item.Confirm;
            entry.Click += async (_, _) =>
            {
                if (action == null) return;
                if (confirm != null && _card.XamlRoot != null)
                {
                    var ask = new ContentDialog
                    {
                        Title = confirm.Title, Content = confirm.Message, PrimaryButtonText = confirm.Action, CloseButtonText = "Cancel",
                    };
                    if (await SafeDialog.ShowAsync(_card.XamlRoot, ask) != ContentDialogResult.Primary) return;
                }
                await RunGoalAction(action);
            };
            menu.Items.Add(entry);
        }
        var more = new Button { Content = new FontIcon { Glyph = "", FontSize = 12 }, Flyout = menu, Padding = new Thickness(6, 4, 6, 4) };
        // [WIN-55] ActivityShelfView.swift: `more.accessibilityLabel = "Goal Actions"`.
        AutomationProperties.SetName(more, "Goal Actions");
        Grid.SetColumn(more, 1);
        grid.Children.Add(more);
        return grid;
    }

    private async Task RunGoalAction(string action)
    {
        if (_store.Control(action) is not { } req) return;
        _store.BeginControl(action);
        Refresh();
        try { _store.EndControl(await _session.CallAsync(req.Method, req.Params, ActivityStore.ReadTimeout)); }
        catch (GatewayException x) { _store.FailControl(x.Message); AppLog.Note("activity", $"goal action failed: {x.Code}"); }
        Refresh();
    }

    private static T Res<T>(string key) => ThemeBrushes.Res<T>(key);
}