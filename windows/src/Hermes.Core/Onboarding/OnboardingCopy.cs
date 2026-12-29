using System.Globalization;
using Hermes.Core.Gateways;

namespace Hermes.Core.Onboarding;

/// The web's `Step` (App/Onboarding/OnboardingCopy.swift `OnboardingStep`).
public enum OnboardingStep { Welcome, Start, GetHermes, Hermes, Where, Mac1, Mac2, Mac3, Linux1, Linux2, Linux3, Other1, Other2, Manual, Connect }

/// Every word, command and link of the welcome and the connection guide (App/Onboarding/OnboardingCopy.swift), with the
/// Mac app's desktop choices ("On this Mac" → "On this PC"; no camera, so step 3 copies the address the setup prints).
///
/// Rich lines use the Swift's small markup, drawn by the app's GuideText: `**bold**`, `[[key cap]]`, `` `code` `` and
/// `<<link text|address>>`. `GuideText.Plain` gives the words alone.
public static class OnboardingCopy
{
    private static bool Chinese => CultureInfo.CurrentUICulture.TwoLetterISOLanguageName == "zh";
    internal static string StepOfThree(int step) => Chinese ? $"第 {step} 步，共 3 步" : $"Step {step} of 3";

    public const string Device = DeviceWord.Name;

    public static class Links
    {
        public const string Hermes = "https://hermes-agent.nousresearch.com/docs/";
        public const string Dashboard = "https://hermes-agent.nousresearch.com/docs/user-guide/features/web-dashboard";
        public const string TailscaleServe = "https://tailscale.com/docs/features/tailscale-serve";
        /// The Mac's App Store page has no meaning here: Tailscale's own download page for Windows.
        public const string TailscaleApp = "https://tailscale.com/download/windows";
        public const string TailscaleAdmin = "https://login.tailscale.com/admin/dns";
    }

    /// A link that could not open, on every guide screen but the chooser.
    public static string CouldNotOpen(string address) => Chinese ? $"无法打开链接。请在浏览器中打开此地址：{address}" : $"Couldn’t open it. Open this address in your web browser: {address}";
    public static string CouldNotOpenGuide(string address) => Chinese ? $"无法打开指南。请在浏览器中打开此地址：{address}" : $"Couldn’t open the guide. Open this address in your web browser: {address}";

    // ---------------------------------------------------------------- commands and messages

    // No public one-command setup source yet (owner 2026-12-16): the upstream one-command entry is removed.
    public static string ConnectCommand => Chinese ? "一键配置脚本尚未公开，请选择“自己配置”。" : "One-command setup isn't available yet: there's no public source for it. Use Set It Up Myself instead.";

    private static string ChineseConnectPrompt(bool tailnetOnly) =>
        (tailnetOnly
            ? "请把这台电脑连接到 Hermes 的 Windows 客户端 InkBot，让我能在手机上通过 Tailscale 访问你，并用 Nous 账号登录。\n\n"
            : "请把这台电脑连接到 Hermes 的 Windows 客户端 InkBot，让我能随时随地访问你，并用 Nous 账号登录。\n\n")
        + "InkBot 的一键配置脚本尚未公开，请直接在这台电脑上手动配置。如果你的终端在容器、沙箱或其他电脑上运行，请停下来告诉我。安装并登录 Tailscale，用 `tailscale serve --bg 9119` 共享 Hermes，在 ~/.hermes/.env 中启用登录，然后用 `hermes dashboard --no-open` 启动 Hermes。如果需要我打开链接、输入验证码或密码，请原样转达提示，等我确认完成后再继续。\n\n"
        + (tailnetOnly
            ? "请在这台电脑上使用免费的 Tailscale，不向公网开放地址，只允许我的 Tailscale 网络中的设备访问。我的手机已在使用 Tailscale，请在这台电脑上登录同一账号。"
            : "请在这台电脑上使用免费的 Tailscale，获取手机可以访问的地址。我的手机不需要安装 Tailscale。")
        + "不要把这台电脑上的文件发给我。提到文件路径时，请用反引号括起来。\n\n"
        + "完成后，请把地址发给我，提醒我粘贴到 InkBot 并点击“使用 Nous 登录”。如果无法在这台电脑上运行，请说明原因。";

    public static string HermesConnectPrompt => Chinese ? ChineseConnectPrompt(tailnetOnly: false) :
        "Please connect this computer to InkBot, the Windows app for Hermes, so I can reach you from anywhere and sign in with my Nous account.\n\n"
        +
        "There's no public one-command setup source for InkBot yet, so please set it up manually on this computer itself (if your terminal runs in a container, sandbox or another machine, stop and tell me): install Tailscale and sign in, share Hermes with `tailscale serve --bg 9119`, turn on sign-in in ~/.hermes/.env, and start Hermes with `hermes dashboard --no-open`. If a step needs me (a link to open, a code, or a password), send it to me word for word and wait until I say I've done it.\n\n"
        +
        "It uses Tailscale on this computer (free) to give it an address my phone can reach; my phone doesn't need Tailscale. Never send me files from this computer, and put any file path you mention in backticks.\n\n"
        +
        "When you're done, send me the address and tell me to paste it into InkBot and tap Sign in with Nous. If it can't run on this computer, tell me why.";

    public static class Setup
    {
        public const string Serve = "tailscale serve --bg 9119";
        public const string Secret = "openssl rand -base64 32";
        public static readonly string[] EnvLines =
        [
            "HERMES_DASHBOARD_BASIC_AUTH_USERNAME=your-username",
            "HERMES_DASHBOARD_BASIC_AUTH_PASSWORD=your-long-password",
            "HERMES_DASHBOARD_BASIC_AUTH_SECRET=the-secret-you-generated",
            "HERMES_DASHBOARD_PUBLIC_URL=https://your-computer.your-tailnet.ts.net",
        ];
        public static readonly string Env = string.Join("\n", EnvLines);
        public const string Start = "hermes dashboard --no-open";
    }

    /// What Copy All Steps copies (`SETUP_STEPS_TEXT`; note the trailing newline).
    public static string SetupStepsText => Chinese ?
        "配置 InkBot（请在安装了 Hermes 的电脑上输入以下内容）\n\n"
        + $"开始前：两台电脑都已安装 Tailscale 并登录同一账号，且已在 Tailscale 管理控制台（{Links.TailscaleAdmin}）开启 MagicDNS 和 HTTPS 证书。\n\n"
        + $"1. 在你的 Tailscale 网络中共享 Hermes：\n{Setup.Serve}\n"
        + "命令会显示你的地址，例如 https://your-computer.your-tailnet.ts.net\n"
        + "（如果这台电脑已通过 Tailscale Serve 共享其他服务，上述命令会覆盖原有配置。请改用 tailscale serve --bg --https=8443 9119，并在地址末尾加上 :8443。）\n\n"
        + $"2. 启用登录。先生成密钥：\n{Setup.Secret}\n"
        + $"然后在 ~/.hermes/.env 文件中加入以下四行，填入你设置的用户名和密码、刚生成的密钥以及第 1 步得到的地址：\n{Setup.Env}\n\n"
        + $"3. 启动 Hermes 并让它保持运行：\n{Setup.Start}\n（每次修改上述配置后，都要重启 Hermes。）\n\n"
        + "4. 在 InkBot 中输入第 1 步得到的地址和第 2 步设置的用户名及密码。\n\n"
        + $"更多登录说明（包括如何使用密码哈希值）：{Links.Dashboard}\n"
        :
        "InkBot setup (type these on the computer where Hermes is installed)\n\n"
        + $"Before you start: Tailscale is installed and signed in on this computer and on your {Device}, with the same account. In the Tailscale admin console ({Links.TailscaleAdmin}), MagicDNS and HTTPS Certificates are on.\n\n"
        + "1. Share Hermes on your Tailscale network:\n"
        + Setup.Serve + "\n"
        + "It prints your address, like https://your-computer.your-tailnet.ts.net\n"
        + "(If this computer already shares something with Tailscale Serve, that command replaces it. Use: tailscale serve --bg --https=8443 9119, and add :8443 to the address.)\n\n"
        + "2. Turn on sign-in. Make a secret:\n"
        + Setup.Secret + "\n"
        + "Then add these four lines to the file ~/.hermes/.env, with your own username, password, that secret and the address from step 1:\n"
        + Setup.Env + "\n\n"
        + "3. Start Hermes and leave it running:\n"
        + Setup.Start + "\n"
        + "(Restart it whenever you change those lines.)\n\n"
        + "4. In InkBot, enter the address from step 1 and the username and password from step 2.\n\n"
        + $"More on sign-in, including a hashed password: {Links.Dashboard}\n";

    /// The Windows path's message for Hermes (`HERMES_SETUP_PROMPT`).
    public static string HermesSetupPrompt => Chinese ?
        "请配置这台电脑，让我可以通过 Hermes 的 Windows 客户端 InkBot 使用 Hermes。请用终端工具自行完成每一步，只有遇到无法自行完成的操作时才停下来问我。如果你的终端不在这台电脑上运行（例如在容器、沙箱或远程电脑中），请停下来告诉我。\n\n"
        + $"1. 用 tailscale status 检查 Tailscale 是否已安装、正在运行且已登录。如果没有，告诉我如何安装和登录，然后等我完成。提醒我在手机上安装 Tailscale 并登录同一账号，在 Tailscale 管理控制台（{Links.TailscaleAdmin}）开启 MagicDNS 和 HTTPS 证书。\n\n"
        + $"2. 运行 tailscale serve status。如果没有共享任何服务，请运行：{Setup.Serve}\n"
        + "如果已有共享服务，不要覆盖。请改用 tailscale serve --bg --https=8443 9119，并在地址末尾加上 :8443。地址由 https:// 和这台电脑的 MagicDNS 名称组成（取 tailscale status --json 中的 Self.DNSName，去掉末尾的点），例如 https://your-computer.your-tailnet.ts.net\n\n"
        + $"3. 询问我想在 InkBot 中使用的用户名和密码，或提议帮我生成强密码。这些凭据用于登录这台电脑上的 Hermes，不是 AI 服务商的账号。用以下命令生成密钥：{Setup.Secret}\n\n"
        + $"4. 备份 ~/.hermes/.env，然后在其中设置以下四行（已有同名配置项请替换，不要重复添加）：\n{Setup.Env}\n"
        + "填入我的用户名和密码、第 3 步生成的密钥和第 2 步得到的地址（如使用了 :8443，请保留端口号）。\n\n"
        + $"5. 用以下命令启动控制面板，确保对话结束后仍在运行：{Setup.Start}（例如用 nohup 在后台运行，或设为登录时启动的服务）。如果控制面板已在运行，请重启以加载新设置。\n\n"
        + "6. 用 curl -sI 检查该地址，应收到正常响应而不是“400 Invalid Host header”。如果失败，请修复后重新检查。\n\n"
        + "完成后，请用简单的话告诉我在 InkBot 中要填的地址和用户名，以及还有哪些操作需要我自己完成。不要在聊天中复述密码。"
        :
        "Please set up this computer so I can use Hermes from InkBot, the Windows app for Hermes. Use your terminal tools and do each step yourself; stop and ask me only for what you can't do. If your terminal runs somewhere other than this computer (a container, sandbox or remote machine), stop and tell me.\n\n"
        + $"1. Check that Tailscale is installed, running and signed in (tailscale status). If it isn't, tell me how to install it and sign in, and wait for me. Remind me to install Tailscale on my phone with the same account, and to turn on MagicDNS and HTTPS certificates in the Tailscale admin console ({Links.TailscaleAdmin}).\n\n"
        + $"2. Run tailscale serve status. If nothing is being served, run: {Setup.Serve}\n"
        + "If something is already served, don't replace it; run tailscale serve --bg --https=8443 9119 instead and use :8443 in the address. The address is https:// plus this computer's MagicDNS name (Self.DNSName in tailscale status --json, without the trailing dot), e.g. https://your-computer.your-tailnet.ts.net\n\n"
        + $"3. Ask me for the username and password I want to type into InkBot, or offer to generate a strong password. These are sign-in details for this computer's Hermes, not an AI provider login. Generate a secret with: {Setup.Secret}\n\n"
        + "4. Back up ~/.hermes/.env, then set these four lines in it (replace any existing values for the same keys, don't duplicate them):\n"
        + Setup.Env + "\n"
        + "using my username and password, the secret from step 3 and the address from step 2 (with :8443 if you used it).\n\n"
        + $"5. Start the dashboard so it keeps running after this chat ends: {Setup.Start} (in the background, e.g. with nohup, or as a login service). If a dashboard is already running, restart it so it reads the new settings.\n\n"
        + "6. Check it: curl -sI on the address should answer, not \"400 Invalid Host header\". If it fails, fix it and check again.\n\n"
        + "When you're done, tell me in plain words the address and username to type into InkBot, and anything I still have to do myself. Don't repeat the password back in the chat.";

    // ---------------------------------------------------------------- welcome

    public sealed record Point(string Glyph, string Title, string Text);

    public static class Welcome
    {
        public static string HeadingLine1 => Chinese ? "无论身在何处，" : "Your Hermes,";
        public static string HeadingLine2 => Chinese ? "都能用上你的 Hermes。" : "wherever you are.";
        public static string Lead => Chinese ? "在这台电脑上就能和智能体聊天、查看工作进度，任务完成时还会收到通知。" : "Chat with your agents, see what they’re working on, and get a ping when they’re done, right from your " + Device + ".";
        /// Segoe Fluent glyphs for desktopcomputer, laptopcomputer, lock.
        public static Point[] Points =>
        [
            new("", Chinese ? "Hermes 仍在原来的电脑上运行。" : "Hermes stays on your computer.", Chinese ? "智能体、聊天记录和文件都留在那里。" : "Your agents, chats and files stay there."),
            new("", Chinese ? "InkBot 将这台电脑连接到它。" : $"InkBot connects your {Device} to it.", Chinese ? "只需配置一次，几分钟就能完成。" : "Set it up once; it takes a few minutes."),
            new("", Chinese ? "只有你能登录。" : "Only you can get in.", Chinese ? "InkBot 不会保存你的密码。" : "InkBot never stores your password."),
        ];
        public static string Start => Chinese ? "开始使用" : "Get Started";
        public static string HaveAddress => Chinese ? "我已有地址" : "I Already Have an Address";
    }

    public sealed record Choice(string Id, string Glyph, string Title, string Text, OnboardingStep Step);

    /// "Where is your Hermes?": on this PC, on another computer, or no Hermes yet (the Mac's choices).
    public static class Start
    {
        public static string Heading => Chinese ? "你的 Hermes 在哪里运行？" : "Where is your Hermes?";
        public static string Lead => Chinese ? "InkBot 会连接你正在使用的 Hermes。请选择它所在的电脑。" : "InkBot connects to the Hermes you already use. Pick where yours runs.";
        public const string ComputerId = "computer", LocalId = "here", NoneId = "none";
        /// `hermes serve` listens on 127.0.0.1:9119. Not "localhost": Hermes turns away a Host it isn't bound to.
        public const string LocalAddress = "http://127.0.0.1:9119";
        public static Choice[] Choices =>
        [
            new(LocalId, "", Chinese ? "这台电脑" : $"On this {Device}", Chinese ? "登录在本机运行的 Hermes。" : "Sign in to the Hermes running here.", OnboardingStep.Connect),
            new(ComputerId, "", Chinese ? "另一台电脑" : "On another computer", Chinese ? "Mac、Linux、Windows 电脑或服务器。" : "A Mac, Linux, Windows or a server.", OnboardingStep.Hermes),
        ];
        public const string NoneGlyph = "";
        public static string NoneTitle => Chinese ? "我还没有 Hermes" : "I don’t have Hermes yet";
        public static string NoneText => Chinese ? "查看两种获取方式。" : "See the two ways to get one.";
    }

    public static class GetHermes
    {
        public static string Heading => Chinese ? "先获取 Hermes" : "Get Hermes first.";
        public static string Lead => Chinese ? "Hermes 是与 InkBot 连接的 AI 智能体。你可以通过两种方式获取它。" : "Hermes is the AI agent that InkBot talks to. There are two ways to get one.";
        public const string InstallGlyph = "";
        public static string InstallTitle => Chinese ? "在电脑上安装" : "Install it on a computer";
        public static string InstallText => Chinese ? "打开 Hermes 安装指南，按说明在 Mac、Linux、Windows 电脑或服务器上安装。" : "Opens the Hermes guide. Follow it on a Mac, Linux, Windows or a server.";
        public static string Installed => Chinese ? "我已安装 Hermes" : "I’ve Installed Hermes";
        public static string After => Chinese ? $"安装完成后，回到这里点击 **{Installed}**。" : "After you install it, come back here and " + DeviceWord.Tap + " **" + Installed + "**.";
    }

    public static class Where
    {
        public static string Eyebrow => Chinese ? "自己配置" : "Set it up yourself";
        public static string Heading => Chinese ? "哪台电脑在运行 Hermes？" : "Which computer runs Hermes?";
        public static string Lead => Chinese ? "请选择安装了 Hermes 的电脑类型。" : "Pick the computer Hermes is installed on.";
        public static Choice[] Choices =>
        [
            new("mac", "", Chinese ? "Mac" : "On a Mac", Chinese ? "运行一条命令完成配置，然后用 Nous 账号登录。" : "One command sets it up. Then you sign in with your Nous account.", OnboardingStep.Mac1),
            new("linux", "", Chinese ? "Linux 电脑或服务器" : "On Linux or a server", Chinese ? "在那台电脑上或通过 SSH 运行同一条命令，然后用 Nous 账号登录。" : "The same one command, run there or over SSH. Then you sign in with Nous.", OnboardingStep.Linux1),
            new("windows", "", Chinese ? "Windows" : "On Windows", Chinese ? "在两台电脑上使用免费应用 Tailscale，并用密码登录。" : $"Uses Tailscale, a free app, on that computer and this {Device}, with a password.", OnboardingStep.Other1),
        ];
    }

    public static class LetHermes
    {
        public static string Heading => Chinese ? "让 Hermes 帮你配置" : "Let Hermes set it up.";
        public static string Lead => Chinese ? "在平时和 Hermes 聊天的地方（Telegram、Discord、Hermes 应用或终端）发送下面的消息。Hermes 会在它所在的电脑上完成配置。" : "Send this message to your Hermes, wherever you chat with it: Telegram, Discord, the Hermes app or its terminal. Hermes sets up its own computer for you.";
        public static string Copy => Chinese ? "复制消息" : "Copy Message";
        public static string ShowMessage => Chinese ? "查看消息" : "Show the message";
        public static string[] Steps =>
        [
            Chinese ? "Hermes 会在它所在的电脑上运行配置程序。" : "Hermes runs the setup on its computer.",
            Chinese ? "你可能会收到一个或两个登录链接。两项服务都免费：**Nous** 确保只有你能登录，**Tailscale** 则为那台电脑提供一个地址，方便你随时从这台电脑访问。" : $"It may send you a link or two to sign in to, both free: **Nous**, so only you can get in, and **Tailscale**, which gives that computer an address your {Device} can reach from anywhere.",
            Chinese ? "配置完成后，Hermes 会把地址发给你。请将地址粘贴到下一页，然后点击 **使用 Nous 登录**。" : $"When it’s done, Hermes sends you the address. Paste it on the next screen and {DeviceWord.Tap} **Sign in with Nous**.",
        ];
        public static string Footnote => Chinese ? "只需在那台电脑上运行 Tailscale，这台电脑不用安装。适用于运行 Hermes 的 Mac 和 Linux 电脑，包括服务器。" : "Tailscale runs only on that computer: nothing to install on this " + Device + ". Works when Hermes runs on a Mac or Linux, servers included.";
        public static string Windows => Chinese ? "Hermes 在 Windows 上运行？请点击 **自己配置**。" : "Hermes on Windows? " + DeviceWord.TapCap + " **Set It Up Myself**.";
        public static string HaveAddress => Chinese ? "我已拿到地址" : "I Have the Address";
        public static string Myself => Chinese ? "自己配置" : "Set It Up Myself";
    }

    // ---------------------------------------------------------------- Mac and Linux, three steps each

    public enum QuickKind { Mac, Linux }

    public sealed record Trouble(string Problem, string Fix);

    public sealed record Quick
    {
        public string Eyebrow1 { get; init; } = StepOfThree(1);
        public string Eyebrow2 { get; init; } = StepOfThree(2);
        public string Eyebrow3 { get; init; } = StepOfThree(3);
        public required string Heading1 { get; init; }
        public required string Lead1 { get; init; }
        public required string Footnote1 { get; init; }
        public required string Heading2 { get; init; }
        public required string[] Steps2 { get; init; }
        public required string Note2 { get; init; }
        public required string TroubleTitle { get; init; }
        public required Trouble[] Troubles { get; init; }
        public required string Heading3 { get; init; }
        public required string Lead3 { get; init; }
        public required string[] Steps3 { get; init; }
        public required string Note3 { get; init; }
        public string Copy { get; init; } = Chinese ? "复制" : "Copy";
        public string Next { get; init; } = Chinese ? "下一步" : "Next";
        public string TypeAddress { get; init; } = Chinese ? "下一步：登录" : "Next: Sign In";
    }

    /// The Mac's words for another computer, seen from this PC (`quick(kind, onMac:)` with "this PC" for "this Mac"):
    /// step 3 copies the address printed under the setup's QR code, since a PC has no camera app to scan it with.
    public static Quick QuickFor(QuickKind kind, bool tailnetOnly = false)
    {
        var mac = kind == QuickKind.Mac;
        if (Chinese) return ChineseQuick(mac, tailnetOnly);
        const string here = Device;
        var it = mac ? "your Mac" : "that computer";
        var enter = mac ? "Return" : "Enter";
        var trouble = new List<Trouble>
        {
            new("“Hermes isn’t installed”", $"Install Hermes on {(mac ? "this Mac" : "that computer")} first (<<Hermes setup guide|{Links.Hermes}>>), then run the command again."),
            new("“Hermes didn’t start in the background”", $"{(mac ? "Open a new Terminal window with [[⌘ N]], type" : "In a second terminal, type")} `hermes serve` and press [[{enter}]]. Leave it running, then run the command again in the first one."),
        };
        if (mac) trouble.Add(new("“Needs Node.js 20 or newer”", "Update Hermes: type `hermes update` and press [[Return]], then run the command again."));
        else
        {
            trouble.Add(new("“Tailscale is installed but not signed in”", "Type `sudo tailscale up`, open the link it shows and sign in, then run the command again."));
            trouble.Add(new("“systemd user services … can’t reach”", "Log in to that computer directly or over SSH as yourself, not with su or sudo, then run the command again."));
        }
        trouble.Add(new("“Turn on MagicDNS and HTTPS Certificates”", "Open the link it shows, switch both on, then run the command again."));
        trouble.Add(new("“Restart Hermes now”", "Stop Hermes where you started it ([[Control C]] in its window) and start it again the same way. The setup carries on by itself."));
        trouble.Add(new("Anything else", "Run the command again; that’s always safe. Still stuck? Paste what the terminal says into a chat with Hermes and ask it for help."));
        var terminal = mac ? "Terminal" : "the terminal";
        var steps2 = mac
            ? new[]
            {
                "Open **Terminal**: press [[⌘ Space]], type **Terminal**, then press [[Return]].",
                "Paste the command with [[⌘ V]], then press [[Return]].",
                $"Do what it asks. It signs this Mac in to **Nous**, so only you can get in, and to **Tailscale**, which gives your Mac an address this {here} can reach from anywhere (both free). It may open your browser for you to sign in, or ask you to click **Allow**.",
            }
            : new[]
            {
                "Open a terminal on the computer running Hermes, or connect to it with **SSH**.",
                "Paste the command and press [[Enter]].",
                $"Do what it asks. It signs that computer in to **Nous**, so only you can get in, and to **Tailscale**, which gives it an address this {here} can reach from anywhere (both free). It may show a link to open in any browser (this {here}’s is fine), or ask for your password once.",
            };
        var copy = new Quick
        {
            Heading1 = $"Get the setup command onto {it}.",
            Lead1 = (mac ? "You’ll paste one line into Terminal on your Mac." : "You’ll paste one line into a terminal on the computer running Hermes, or into an SSH session to it.")
                + " It sets up everything else for you.",
            Footnote1 = "There's no public source for a one-command setup yet, so use Set It Up Myself instead.",
            Heading2 = mac ? $"Run it in Terminal on {it}." : "Run it in a terminal there.",
            Steps2 = steps2,
            Note2 = $"It takes about five minutes. Tailscale runs only on {(mac ? "your Mac" : "that computer")}: your {Device} doesn’t need it. If you stop partway, run the command again: it picks up where it left off.",
            TroubleTitle = $"If {terminal} shows a problem",
            Troubles = [.. trouble],
            Heading3 = "Copy the address it prints.",
            Lead3 = $"When the setup is done, {terminal} shows a QR code for phones. Under it, the line that starts **Can’t scan it?** ends with {(mac ? "your Mac’s" : "that computer’s")} address.",
            Steps3 =
            [
                "Select the address at the end of that line (it starts with **https://**) and copy it.",
                "Click **Next: Sign In** and paste it with [[Ctrl V]], or type it.",
                $"Click **Sign in with Nous**, with the same Nous account you used {(mac ? "on your Mac" : "there")}.",
            ],
            Note3 = $"{(mac ? "Keep your Mac on and awake" : "Keep that computer on")}: InkBot can reach Hermes only while it is.",
        };
        if (!tailnetOnly) return copy;
        var s2 = (string[])copy.Steps2.Clone();
        s2[2] = s2[2].Replace($", which gives {(mac ? "your Mac" : "it")} an address this {here} can reach from anywhere",
            $", with the same Tailscale account as this {here}");
        return copy with
        {
            Steps2 = s2,
            Note2 = $"It takes about five minutes. Sign in to Tailscale there with the same account as this {here}. If you stop partway, run the command again: it picks up where it left off.",
            Note3 = copy.Note3 + $" Leave Tailscale connected on this {here} too: the address works only on your Tailscale network.",
        };
    }

    private static Quick ChineseQuick(bool mac, bool tailnetOnly)
    {
        var computer = mac ? "你的 Mac" : "那台电脑";
        var enter = mac ? "Return" : "Enter";
        var trouble = new List<Trouble>
        {
            new("未安装 Hermes", $"请先在{computer}上安装 Hermes（<<Hermes 安装指南|{Links.Hermes}>>），然后重新运行命令。"),
            new("Hermes 未能在后台启动", (mac ? "按 [[⌘ N]] 新开一个终端窗口，" : "在另一个终端中，")
                + $"输入 `hermes serve` 并按 [[{enter}]]。让它保持运行，然后回到第一个终端重新运行命令。"),
        };
        if (mac) trouble.Add(new("需要 Node.js 20 或更高版本", "输入 `hermes update` 并按 [[Return]] 更新 Hermes，然后重新运行命令。"));
        else
        {
            trouble.Add(new("已安装 Tailscale，但尚未登录", "输入 `sudo tailscale up`，打开显示的链接并登录，然后重新运行命令。"));
            trouble.Add(new("无法连接到 systemd 用户服务", "请用自己的账号直接或通过 SSH 登录那台电脑，不要使用 su 或 sudo，然后重新运行命令。"));
        }
        trouble.Add(new("请开启 MagicDNS 和 HTTPS 证书", "打开显示的链接，开启这两项设置，然后重新运行命令。"));
        trouble.Add(new("请立即重启 Hermes", "在启动 Hermes 的窗口中按 [[Control C]] 停止运行，再用原来的方式启动。配置会自动继续。"));
        trouble.Add(new("其他问题", "可以放心地重新运行命令。如果仍有问题，请把终端显示的内容粘贴到与 Hermes 的对话中，向它求助。"));
        var signIn = "按提示登录 **Nous** 和 **Tailscale**，两项服务都免费。Nous 确保只有你能登录。"
            + (tailnetOnly ? "请使用与这台电脑相同的 Tailscale 账号。" : $"Tailscale 会为{computer}提供一个地址，方便你随时从这台电脑访问。")
            + (mac ? "浏览器可能会自动打开，提示你登录或点击 **允许**。" : "如果出现链接，可在任意浏览器中打开，包括这台电脑上的浏览器。你也可能需要输入一次密码。");
        return new Quick
        {
            Heading1 = $"把配置命令复制到{computer}上",
            Lead1 = (mac ? "只需在 Mac 的终端中粘贴一行命令。" : "只需在运行 Hermes 的电脑上打开终端，或通过 SSH 连接到它，粘贴一行命令。") + "其余配置会自动完成。",
            Footnote1 = ConnectCommand,
            Heading2 = mac ? "在 Mac 的终端中运行命令" : "在那台电脑的终端中运行命令",
            Steps2 =
            [
                mac ? "打开 **终端**：按 [[⌘ Space]]，输入 **Terminal**，然后按 [[Return]]。" : "在运行 Hermes 的电脑上打开终端，或通过 **SSH** 连接到它。",
                mac ? "按 [[⌘ V]] 粘贴命令，然后按 [[Return]]。" : "粘贴命令并按 [[Enter]]。",
                signIn,
            ],
            Note2 = "配置大约需要五分钟。" + (tailnetOnly ? "请在两台电脑上登录同一 Tailscale 账号。" : $"只需在{computer}上运行 Tailscale，这台电脑无需安装。")
                + "如果中途停止，重新运行命令即可继续。",
            TroubleTitle = "终端提示出错怎么办？",
            Troubles = [.. trouble],
            Heading3 = "复制终端显示的地址",
            Lead3 = $"配置完成后，终端会显示一个供手机扫描的二维码。在下方找到以 **Can’t scan it?** 开头的那一行，行末就是{computer}的地址。",
            Steps3 =
            [
                "选中行末以 **https://** 开头的地址并复制。",
                "点击 **下一步：登录**，按 [[Ctrl V]] 粘贴地址，或手动输入。",
                $"点击 **使用 Nous 登录**，使用与{computer}上相同的 Nous 账号。",
            ],
            Note3 = (mac ? "请让 Mac 保持开机且不进入睡眠状态，" : "请让那台电脑保持开机，") + "这样 InkBot 才能连接到 Hermes。"
                + (tailnetOnly ? "这台电脑也要保持连接 Tailscale，该地址仅在你的 Tailscale 网络内有效。" : ""),
        };
    }

    /// For someone whose PC already runs Tailscale and who wants Hermes kept off the internet (the setup's --private).
    public static class Tailnet
    {
        public static string ToggleTitle => Chinese ? "这台电脑已在使用 Tailscale" : "This " + Device + " already uses Tailscale";
        public static string ToggleText => Chinese ? "不向公网开放 Hermes，只有你的 Tailscale 网络中的设备才能访问。" : "Keep Hermes off the internet: only devices on your Tailscale network can reach it.";
        public static string Command => ConnectCommand;
        public static string Prompt => Chinese ? ChineseConnectPrompt(tailnetOnly: true) : HermesConnectPrompt
            .Replace("so I can reach you from anywhere", "so I can reach you from my phone over Tailscale")
            .Replace("It uses Tailscale on this computer (free) to give it an address my phone can reach; my phone doesn't need Tailscale.",
                "It uses Tailscale on this computer (free) and keeps the address off the internet: only devices on my Tailscale network can reach it. My phone already runs Tailscale, so sign this computer in to the same Tailscale account.");
        public static string[] LetHermesSteps =>
        [
            LetHermes.Steps[0],
            Chinese ? "你可能会收到一个或两个登录链接。两项服务都免费：**Nous** 确保只有你能登录，**Tailscale** 则需要在两台电脑上登录同一账号。" : $"It may send you a link or two to sign in to, both free: **Nous**, so only you can get in, and **Tailscale**, on that computer with the same account as this {Device}.",
            LetHermes.Steps[2],
        ];
        public static string LetHermesFootnote => Chinese ? "请让这台电脑保持连接 Tailscale。该地址仅在你的 Tailscale 网络内有效。适用于运行 Hermes 的 Mac 和 Linux 电脑，包括服务器。" : "Leave Tailscale connected on this " + Device + ": the address works only on your Tailscale network. Works when Hermes runs on a Mac or Linux, servers included.";
    }

    // ---------------------------------------------------------------- Windows, two steps

    public static class Windows
    {
        public static string Eyebrow1 => Chinese ? "第 1 步，共 2 步" : "Step 1 of 2";
        public static string Heading1 => Chinese ? "在两台电脑上安装 Tailscale" : "Install Tailscale on both.";
        public static string Lead1 => Chinese ? "Tailscale 是一款免费应用。无论你在哪里，都能通过它在这台电脑和运行 Hermes 的电脑之间建立私密连接。" : "Tailscale is a free app that privately links this " + Device + " and the computer running Hermes, wherever you are.";
        public static string[] Steps1 =>
        [
            Chinese ? "**在这台电脑上：**安装 Tailscale 并登录。" : $"**On this {Device}:** install Tailscale and sign in.",
            Chinese ? "**在运行 Hermes 的电脑上：**从 **tailscale.com/download** 安装 Tailscale，然后登录同一账号。" : "**On the computer running Hermes:** install Tailscale from **tailscale.com/download** and sign in with the same account.",
        ];
        public static string GetTailscale => Chinese ? "下载 Tailscale" : "Get Tailscale";
        public static string Next => Chinese ? "下一步" : "Next";
        public static string Eyebrow2 => Chinese ? "第 2 步，共 2 步" : "Step 2 of 2";
        public static string Heading2 => Chinese ? "让 Hermes 帮你配置" : "Let Hermes do the setup.";
        public static string Lead2 => Chinese ? "复制下面的消息，在终端、Telegram、Discord 或 Hermes 应用中发给那台电脑上的 Hermes。" : "Copy this message and send it to Hermes on that computer, wherever you chat with it: in its terminal, Telegram, Discord or the Hermes app.";
        public static string Copy => Chinese ? "复制给 Hermes 的消息" : "Copy Message for Hermes";
        public static string ShowMessage => Chinese ? "查看消息" : "Show the message";
        public static string After => Chinese ? "Hermes 会在配置时请你设置密码，然后告诉你登录用的 **地址** 和 **用户名**。" : "Hermes does the setup, has you choose a password, then tells you the **address** and **username** to sign in with.";
        public static string Myself => Chinese ? "我想自己配置" : "I’d Rather Do It Myself";
        public static string SignIn => Chinese ? "下一步：登录" : "Next: Sign In";
    }

    public static class Manual
    {
        public static string Eyebrow => Chinese ? "不借助 Hermes" : "Without Hermes’s help";
        public static string Heading => Chinese ? "自己配置" : "Set it up yourself.";
        public static string Lead => Chinese ? $"请在运行 Hermes 的电脑上输入以下内容，不是在这台电脑上。两台电脑都需要安装 Tailscale 并登录同一账号。请先在<<管理控制台|{Links.TailscaleAdmin}>>中开启 MagicDNS 和 HTTPS 证书。" : "Type these on the computer running Hermes, not on this " + Device + ". Tailscale should already be on both, signed in to the same account, with MagicDNS and HTTPS Certificates turned on in its <<admin console|" + Links.TailscaleAdmin + ">>.";
        public static string CopyAll => Chinese ? "复制全部步骤" : "Copy All Steps";
        public static string Title1 => Chinese ? "在你的 Tailscale 网络中共享 Hermes" : "Share Hermes on your Tailscale network";
        public static string Text1 => Chinese ? "命令会显示你的地址，例如 https://your-computer.your-tailnet.ts.net。如果这台电脑已通过 Tailscale Serve 共享其他服务，该命令会覆盖原有配置。请改用 --https=8443，并在地址末尾加上 :8443。" : "It prints your address, like https://your-computer.your-tailnet.ts.net. If this computer already shares something with Tailscale Serve, this replaces it: use --https=8443 instead and add :8443 to the address.";
        public static string Link1 => Chinese ? "Tailscale Serve 指南" : "Tailscale Serve guide";
        public static string OwnAddress => Chinese ? "不用 Tailscale？只要这台电脑能访问，就可以使用自己的 VPN（如 WireGuard）地址、局域网地址或自己的 https:// 地址。跳过这一步，在第 2 步填入该地址即可。" : "Not using Tailscale? Any address this " + Device + " can reach works: your own VPN such as WireGuard, your local network, or your own https:// address. Skip this step and use that address in step 2.";
        public static string Title2 => Chinese ? "启用登录" : "Turn on sign-in";
        public static string SecretLead => Chinese ? "生成密钥：" : "Make a secret:";
        public static string EnvLead => Chinese ? "在 ~/.hermes/.env 文件中加入以下四行，填入你设置的用户名和密码、刚生成的密钥以及第 1 步得到的地址：" : "Add four lines to the file ~/.hermes/.env, with your own username, password, that secret and the address from step 1:";
        public static string Text2 => Chinese ? "这里的用户名和密码由你自己设置，不是 AI 服务商的登录凭据。如果缺少最后一行，Hermes 会拒绝这台电脑的连接。" : "You choose this username and password here; they aren’t your AI provider’s login. Without the last line, Hermes turns your " + Device + " away.";
        public static string Link2 => Chinese ? "登录指南" : "Sign-in guide";
        public static string Title3 => Chinese ? "启动 Hermes" : "Start Hermes";
        public static string Text3 => Chinese ? "运行以下命令并让 Hermes 保持运行。每次修改上述配置后，都要重启 Hermes。" : "Run this and leave it running. Restart it whenever you change those lines.";
        public static string SignIn => Chinese ? "下一步：登录" : "Next: Sign In";
    }

    // ---------------------------------------------------------------- Copy feedback

    public enum FeedbackKind { Agent, Connect, ConnectLinux, Prompt, Steps }

    public static string Text(FeedbackKind kind, bool tailnetOnly = false) => kind switch
    {
        FeedbackKind.Agent => tailnetOnly ? Tailnet.Prompt : HermesConnectPrompt,
        FeedbackKind.Connect or FeedbackKind.ConnectLinux => tailnetOnly ? Tailnet.Command : ConnectCommand,
        FeedbackKind.Prompt => HermesSetupPrompt,
        _ => SetupStepsText,
    };

    public static string Copied(FeedbackKind kind) => kind switch
    {
        FeedbackKind.Agent => Chinese ? "已复制。请粘贴到你和 Hermes 的对话中。" : "Copied. Paste it into your chat with Hermes.",
        // The Mac's "same Apple Account, press ⌘V" has no meaning between a PC and a Mac.
        FeedbackKind.Connect => Chinese ? "已复制。请粘贴到 Mac 的终端中。" : "Copied. Paste it into Terminal on your Mac.",
        FeedbackKind.ConnectLinux => Chinese ? "已复制。请粘贴到那台电脑的终端或 SSH 会话中。" : "Copied. Paste it into the terminal on that computer, or your SSH session to it.",
        FeedbackKind.Prompt => Chinese ? "已复制。请粘贴到你和那台电脑上 Hermes 的对话中。" : "Copied. Paste it into a chat with Hermes on that computer.",
        _ => Chinese ? "已复制。可以粘贴到电脑上，也可以存入笔记或发给自己。" : "Copied. Paste them on your computer, or into a note or message to yourself.",
    };

    public static string CouldNotCopy(FeedbackKind kind) => kind switch
    {
        FeedbackKind.Agent or FeedbackKind.Prompt => Chinese ? "复制失败。请点击“查看消息”，选中消息后手动复制。" : $"Couldn’t copy. {DeviceWord.TapCap} Show the message to select it.",
        FeedbackKind.Connect or FeedbackKind.ConnectLinux => Chinese ? "复制失败。请选中上方的命令并手动复制。" : "Couldn’t copy. Select the command above to copy it.",
        _ => Chinese ? "复制失败。请查看下方步骤。" : "Couldn’t copy. The steps are listed below.",
    };

    // ---------------------------------------------------------------- the form's extras

    public static string NeedHelp => Chinese ? "连接时需要帮助？" : "Need help connecting?";
    public static string FormHeading => Chinese ? "登录 Hermes" : "Sign in to Hermes.";
    public static string AddHeading => Chinese ? "添加另一个 Hermes" : "Add another Hermes.";
    public static string FormLead => Chinese ? "粘贴或输入你的 Hermes 地址，然后登录。" : "Paste or type the address of your Hermes, then sign in.";
    public static string NameLabel => Chinese ? "为这个 Hermes 命名" : "Name for this Hermes";
    public static string NamePlaceholder => Chinese ? "选填，例如家里的 Mac" : "Optional, like Home Mac";
    public const int NameLimit = 60;
}

/// Which screen a signed-out launch starts on (App/Onboarding/OnboardingGate.swift): the welcome for a first run, the
/// form for a returning one.
public static class OnboardingGate
{
    public enum Entry { Welcome, Form }

    public static Entry EntryFor(string? linkAddress, string? prefillAddress, string? notice, bool signedInBefore)
    {
        static bool Has(string? t) => !string.IsNullOrWhiteSpace(t);
        return Has(linkAddress) || Has(prefillAddress) || Has(notice) || signedInBefore ? Entry.Form : Entry.Welcome;
    }
}

/// The flow's stack rule (App/Onboarding/OnboardingFlow.swift `go`): the step on show is a no-op, a step already on the
/// stack pops to it, anything else pushes; nothing moves while a sign-in runs. Pure, so tests read the stack.
public sealed class OnboardingStack
{
    private readonly List<OnboardingStep> _steps;

    /// `root`: the signed-out window (welcome at the bottom); otherwise the Add Gateway dialog (the form at the bottom).
    public OnboardingStack(bool root, OnboardingGate.Entry entry)
    {
        _steps = !root ? [OnboardingStep.Connect]
            : entry == OnboardingGate.Entry.Welcome ? [OnboardingStep.Welcome] : [OnboardingStep.Welcome, OnboardingStep.Connect];
    }

    public IReadOnlyList<OnboardingStep> Steps => _steps;
    public OnboardingStep Current => _steps[^1];
    public bool Busy { get; set; }
    /// "Let Hermes set it up." has been shown: the form's help link goes back there, not to the question before it.
    public bool SawMessage { get; private set; }
    public bool CanGoBack => !Busy && _steps.Count > 1;

    /// Where "Need help connecting?" goes.
    public OnboardingStep HelpStep => SawMessage ? OnboardingStep.Hermes : OnboardingStep.Start;

    /// Returns whether the stack changed; `popped` tells the caller the form was left (it forgets the password).
    public bool Go(OnboardingStep step, out bool leftForm)
    {
        leftForm = false;
        if (Busy || step == Current) return false;
        leftForm = Current == OnboardingStep.Connect;
        if (step == OnboardingStep.Hermes) SawMessage = true;
        var at = _steps.IndexOf(step);
        if (at >= 0) _steps.RemoveRange(at + 1, _steps.Count - at - 1);
        else _steps.Add(step);
        return true;
    }

    public bool Back()
    {
        if (!CanGoBack) return false;
        _steps.RemoveAt(_steps.Count - 1);
        return true;
    }

    /// The eyebrow over a guide screen (the Swift's bar title): "Step 1 of 3", "Set it up yourself", …
    public static string Eyebrow(OnboardingStep step) => step switch
    {
        OnboardingStep.Where => OnboardingCopy.Where.Eyebrow,
        OnboardingStep.Mac1 or OnboardingStep.Linux1 => OnboardingCopy.StepOfThree(1),
        OnboardingStep.Mac2 or OnboardingStep.Linux2 => OnboardingCopy.StepOfThree(2),
        OnboardingStep.Mac3 or OnboardingStep.Linux3 => OnboardingCopy.StepOfThree(3),
        OnboardingStep.Other1 => OnboardingCopy.Windows.Eyebrow1,
        OnboardingStep.Other2 => OnboardingCopy.Windows.Eyebrow2,
        OnboardingStep.Manual => OnboardingCopy.Manual.Eyebrow,
        _ => "",
    };
}
