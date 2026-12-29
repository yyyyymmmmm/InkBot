using Hermes.Core.Activity;
using Hermes.Core.Heads;
using InkBot.Features.Heads;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Hermes.Core.Settings;
using InkBot.Features.Settings;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;

namespace InkBot.Features.Transcript;

// The enclosing Button owns focus, disclosure and the full spoken summary.
internal static class WorkCapsule
{
    internal static bool Chinese => System.Globalization.CultureInfo.CurrentUICulture.TwoLetterISOLanguageName == "zh";

    internal static string JobTitle(IReadOnlyList<BackgroundProcess> jobs, bool mixed) =>
        mixed ? NativeDesign.BackgroundCount(jobs.Count, Chinese) : jobs.Count == 1 ? jobs[0].Headline :
        Chinese ? $"{jobs.Count} 项后台任务" : BackgroundProcess.FormatChipWords(jobs)!;

    internal static FontIcon Chevron(bool open) => new()
    {
        Glyph = open ? NativeDesign.CollapseGlyph : NativeDesign.ExpandGlyph,
        FontSize = NativeDesign.SummarySize, VerticalAlignment = VerticalAlignment.Center,
    };

    internal static FrameworkElement Meter(bool animate)
    {
        var ink = ThemeService.WorkInk(NativeDesign.JobLight, NativeDesign.JobDark);
        // Process snapshots have no reliable overall percentage. Never infer one from uptime.
        FrameworkElement meter = animate
            ? new ProgressBar { IsIndeterminate = true, Foreground = ink, IsTabStop = false }
            : new Border { Background = ink, CornerRadius = new CornerRadius(NativeDesign.MeterHeight / 2d) };
        meter.MinWidth = meter.MinHeight = 0;
        meter.Width = NativeDesign.MeterWidth;
        meter.Height = NativeDesign.MeterHeight;
        meter.VerticalAlignment = VerticalAlignment.Center;
        meter.IsHitTestVisible = false;
        AutomationProperties.SetAccessibilityView(meter, AccessibilityView.Raw);
        return meter;
    }

    private static TextBlock Label(string text) => new()
    {
        Text = text, FontSize = NativeDesign.SummarySize, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
        VerticalAlignment = VerticalAlignment.Center, TextTrimming = TextTrimming.CharacterEllipsis,
    };

    public static FrameworkElement Build(ChatActivity activity, string[] ids, IReadOnlyList<BackgroundProcess> jobs, bool animate, bool contrast)
    {
        var row = new Grid { ColumnSpacing = NativeDesign.Gap, IsHitTestVisible = false };
        void Add(FrameworkElement item, bool flexible = false)
        {
            AutomationProperties.SetAccessibilityView(item, AccessibilityView.Raw);
            Grid.SetColumn(item, row.ColumnDefinitions.Count);
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = flexible ? new GridLength(1, GridUnitType.Star) : GridLength.Auto });
            row.Children.Add(item);
        }

        if (activity.LiveTodos is { Count: > 0 } plan)
        {
            var done = plan.Count(t => t.Status == TodoStatus.Completed);
            Add(new ProgressRing
            {
                Width = NativeDesign.Ring, Height = NativeDesign.Ring, MinWidth = 0, MinHeight = 0,
                IsIndeterminate = false, Maximum = plan.Count, Value = done, IsActive = true, IsTabStop = false,
                Foreground = ThemeService.WorkInk(NativeDesign.PlanLight, NativeDesign.PlanDark),
            });
            Add(Label($"{done}/{plan.Count}"));
        }

        if (contrast && ids.Length > 0)
            Add(Label(Chinese ? $"{ids.Length} 个助手" : SubagentRules.ChipWords(ids.Length)));
        else
        {
            foreach (var id in ids.Take(NativeDesign.Limit))
            {
                uint hash = 0;
                foreach (var c in id) hash = unchecked(hash * 31 + c);
                var palette = NativeDesign.Palette;
                var color = palette[hash % (uint)palette.Length];
                var head = Head.FromRecord(new HeadRecord { Theme = "pixel", Color = color, Tile = "none" });
                if (head != null) Add(new HeadFace(head, NativeDesign.Face) { Working = animate });
                else Add(Label("1"));
            }
            if (ids.Length > NativeDesign.Limit) Add(Label($"+{ids.Length - NativeDesign.Limit}"));
        }

        if (jobs.Count > 0)
        {
            Add(Meter(animate));
            Add(Label(JobTitle(jobs, activity.LiveTodos is { Count: > 0 } || ids.Length > 0)), true);
        }
        if (activity.Goal != null) Add(Label("…"));
        return row;
    }
}
