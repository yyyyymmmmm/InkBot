# 浏览器配置与兼容参考

在「智能体详情 → 电脑」查看智能体的浏览器。只有网关成功返回配置选项才显示「个人资料与窗口」。如果只想在客户端打开开发预览，参阅[浏览器工作区](browser-workspace.md)。

InkBot 1.0.8 优先使用 `inkbot-browser`，兼容 `hermes-hq-browser` 和 `dispatch-browser`。插件地址与数据格式分别判断，旧版协议字段不能直接改名。检查[入口显示条件](../App/Presence/ComputerInfoSection.swift)、[选项与授权](../App/Browser/BrowserChoiceController.swift)和[协议解析](../HermesKit/Browser/BrowserWire.swift)。

下文保留历史版本的设计决策。旧菜单名、云服务配置及插件版本只适用于对应环境。

## What you get

For each bot, open **Bot Info → Computer → Profile and Window** when available.

- **Profile**
  - **Its Own** (default, today's behaviour): the bot's own Chrome profile. It is signed in to whatever the bot signed
    in to. Nothing changes for bots you don't touch.
  - **Copy of My Chrome Profile** › pick one of your Chrome profiles (Personal, Work…). The bot's Chrome gets a copy of
    that profile: your sign-ins, cookies, history and settings, so sites open already signed in and the browser looks
    like a real person's. **Refresh Sign-ins from My Chrome** copies it again later (say, after you signed in to a new
    site on your Mac). Switching back to **Its Own** puts the bot's own profile back and deletes the copy.
- **Show as Normal Chrome** (off by default): the bot's Chrome runs as an ordinary Chrome window on the Mac instead of a
  hidden ("headless") one.

## Why a copy, not your real profile

- Chrome (since version 136) refuses to be remote-controlled on your everyday profile folder, and two Chromes can't
  open the same profile at once. So a bot can't drive your real profile while you use it. A copy can: your Chrome is
  never opened or changed.
- Desktop Hermes does the same thing ("Use My Real Browser Profile", `browser.use_real_profile`): it copies your
  default browser's profile. We use the same idea but keep the copy in the bot's own browser, because Hermes' version
  only works with your *default* browser, runs hidden, closes at the end of every reply (nothing to watch or take over
  between replies), and is overridden by the per-bot browser our plugin gives each bot.
- Two bots can use the same Chrome profile: each gets its own copy, so they never fight over it.

What to expect from a copy:

- **Carries over:** cookies (most sign-ins), history, bookmarks, site settings. On a Mac the copy stays readable
  because it's the same Chrome app run by the same Mac user (Chrome's "Safe Storage" key in your Keychain).
- **Never copied:** your saved passwords, payment cards and addresses (the bot's Chrome keeps its password manager
  off; bots sign in through Hermes' vault), and your extensions and their data (the copy runs with extensions off).
- **Doesn't carry over or may need redoing:** passkeys (they live in iCloud Keychain / your phone, not the profile),
  sites that tie a sign-in to one device may ask again, and Chrome Sync is off in the bot's copy (otherwise the bot's
  browsing would show up in your Google account's history and tabs).
- **If Chrome is busy:** Chrome keeps some of its files locked while it runs; the copy then falls back to a raw copy
  that SQLite repairs. If your sign-ins still can't be copied, nothing changes and the phone says to quit Chrome on
  the Mac and try again. A copy that fails never touches the bot's own profile.
- **It's a snapshot:** sign-ins you do later on the Mac reach the bot only after **Refresh Sign-ins**. Things the bot
  signs in to stay in the bot's copy; they never come back to your Chrome.
- **It's you:** a bot on a copy of your profile is signed in as you (email, shopping, banking if you're signed in
  there). Only pick a profile you're happy for that bot to act in.

## Fewer "are you human?" walls

The main cause is not the profile alone: it is the **hidden (headless) Chrome** plus a **brand-new, empty profile**.
Headless Chrome announces itself (its "HeadlessChrome" browser brand in what it sends sites, no real window, no
graphics card), which is exactly what Cloudflare-style checks look for.

- **Show as Normal Chrome** removes that: it's a plain Chrome window, nothing faked, no "automation" flags. It is
  the bot's own Chrome instance (links you click in other apps still open in your own Chrome) and keeps drawing while
  covered, so you can still watch it from the phone. The cost: each such bot has a Chrome window (and a Chrome icon in
  the Dock) on the Mac, and macOS may bring that window to the front once when it starts (not checked on your Mac
  yet).
- **Copy of My Chrome Profile** removes the empty-profile part (history, cookies, a signed-in Google account).
- We don't use stealth tricks, fake fingerprints or CAPTCHA solvers. When a check still appears, the bot asks you
  (the "needs you in its browser" card) and you solve it on the phone with Take Control.

**Recommendation:** turn on **Show as Normal Chrome** for the bots that browse a lot, and use a profile copy only for
bots that need your sign-ins. If it works well for you we can make Normal Chrome the default for new bots later.

## Browser plugin 3.6.0

When the gateway provides `hermes-hq-browser` 3.6.0, it can support these features.

- adds three routes to the plugin (list your Chrome profiles, read and change a bot's choice);
- lets the plugin copy a Chrome profile into a bot's own browser folder when you pick one (`<bot>/chrome-debug`; the
  bot's own profile is moved to `<bot>/chrome-debug-own` until you switch back);
- can start a bot's Chrome as a normal window when you turn that on.

## Browser Use Cloud (2026-11-14, add-on 3.9.0)

The owner asked for Browser Use's cloud browsers as a choice, mainly for gateways where a bot's browser can't be
watched. Bot Info › Browser has an **In the Cloud** section when the add-on is 3.9.0 or newer:

- **Browser Use Cloud** puts this bot on a cloud browser on the person's own Browser Use account
  (`browser.cloud_provider: hq-browser-use`, served by the add-on's own provider, `cloud.py`). No key saved: choosing
  it asks for the key first, and a key that works also switches the bot.
- **API Key** adds or changes the key (the add-on asks Browser Use that it works before saving it, owner-only, on
  the computer running Hermes). **Remove API Key** forgets it.
- Each bot gets a Browser Use profile of its own, so its sign-ins stay between browsers. Sign in once with Take
  Control.
- Watch Browser and Take Control are the same stream as for a bot's own Chrome: the add-on connects to the cloud
  browser's own address.
- Choosing Its Own Profile (or a profile copy) brings the bot's Chrome on the computer back.

### Use for All Bots (2026-11-14, add-on 3.10.0)

The owner found the choice was per bot only and asked for one switch. **Settings › Browser Use Cloud** (Accounts &
Keys) has the API key and **Use for All Bots** (`App/Browser/BrowserCloudSettings.swift`):

- On (`POST /cloud {"all": true}`): every bot on the computer goes to Browser Use Cloud, and the add-on's supervisor
  moves a new bot there within one pass. No key saved: the switch asks for it first. A bot whose browser tools or
  add-on are off is left alone and named under the switch.
- A bot put back on Its Own Profile (or a profile copy) in Bot Info › Browser while the switch is on is remembered as
  an exception and stays there; choosing Browser Use Cloud for it again clears that.
- Off asks first, then gives every bot in the cloud its own browser back (also one that was chosen by hand before).
- Removing the key from this page turns the switch off first, so no bot is left without a browser.
- An add-on older than 3.10 (`features.cloud_all` missing): the page keeps the key and says to update for the switch.

Guards: `BrowserCloudTests`, `test3c_BrowserUseCloudForAllBots`, the add-on's `CloudForAllTests`.

Not in it: 1Password's approve-in-the-app flow (a partner preview that needs a 1Password Business account on our
side; the owner chose to start without it). Not tested yet: a Hermes Cloud gateway, where the add-on is not installed
and the bot's browser setting may be managed. Guards: `BrowserCloudTests`, `test3b_BrowserUseCloud`
(`scripts/e2e-browser.sh`, also with `TEST_RUNNER_HQN_UI_DESKTOPLOOK=1`), the add-on's `test_cloud.py`.

## Hermes Cloud (a gateway Nous hosts)

The owner asked for Browser Use Cloud on a Hermes Cloud gateway, where the browser add-on had never been installed: a
bot there browses in a cloud browser Hermes sets up, and the add-on as it was would have pointed every bot at a Chrome
on that small machine.

- **Add-on 3.11.** On a hosted Hermes it starts no Chrome and writes no `cdp_url`. A bot is reported as
  `blocked: "hosted"` (with `hosted: true`) and keeps Hermes Cloud's browser until Browser Use Cloud is chosen for it;
  switching back removes `browser.cloud_provider`. It knows it is hosted from its address, or from the app
  (`POST /cloud {"hosted": true}`, sent once by `BrowserService` when the gateway's address is a Hermes Cloud one).
- **The pages.** Bot Info › Browser offers "Hermes Cloud's Browser" and "Browser Use Cloud", with no Chrome profile or
  window choices. Settings › Browser Use Cloud speaks of the browser Hermes Cloud gives a bot.
- **Not yet checked on a real Hermes Cloud agent:** the install through Hermes's plugin manager there, the restart, and
  a bot opening a Browser Use Cloud browser from that machine.
