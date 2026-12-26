// One live indicator from the initial wait through the tool and the first reply words.
// Uses the existing in-process fixture with synthetic content.

using System.Text.Json.Nodes;
using Hermes.Core.Chat;
using Hermes.Core.Transcripts;

namespace Hermes.Core.Tests.Voice;

public sealed partial class MemoSendTests
{
    [Fact]
    public async Task TheThinkingRowNamesTheRunningStepFromTheSocketsFrames()
    {
        await using var rig = new Rig(_stores);
        await rig.Ready();
        string? Row()
        {
            var chat = rig.Chat;
            var turn = ExternalSurfaces.Transcript(chat.Busy, chat.ExternalWorking, chat.WaitingForOwner != null);
            var messages = chat.Messages;
            var wait = ThinkingRow.Build(new ThinkingRow.Input(messages, turn.Running, "Ivy"));
            if (wait != null || messages.LastOrDefault() is not { Role: Model.Role.Assistant } reply) return wait?.Label;
            return ReplyLayout.Build(reply, new ReplyContext { Working = turn.Running }).OfType<StepsRow>().SingleOrDefault()?.Title;
        }

        await rig.Chat.SendAsync("Run the tests.");
        Assert.True(await Until(() => Row() == "Thinking"));

        var args = new JsonObject { ["command"] = "cd /Users/me/app && npm test -- --watch=false" };
        await rig.Socket.Emit("tool.start", new JsonObject { ["name"] = "terminal", ["tool_id"] = "call_t1", ["args"] = args.DeepClone() });
        Assert.True(await Until(() => Row() == "Running npm test -- --watch=false"), Row());
        await rig.Socket.Emit("tool.complete", new JsonObject
        {
            ["name"] = "terminal", ["tool_id"] = "call_t1", ["args"] = args.DeepClone(),
            ["result"] = new JsonObject { ["output"] = "42 passing", ["exit_code"] = 0 },
        });
        Assert.True(await Until(() => rig.Chat.Messages[^1].Tools.All(t => t.State != Model.ToolState.Running)));
        Assert.Equal("Thinking", Row());

        await rig.Socket.Emit("message.delta", new JsonObject { ["text"] = "All 42 tests pass." });
        Assert.True(await Until(() => Row() == "Replying"), Row());
    }
}
