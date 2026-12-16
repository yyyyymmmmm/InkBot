# Using Browser beside a Hermes chat

Click the globe in the chat header to open Browser. On Mac the shortcut is **⌥⌘B**. On Windows use **Ctrl+Alt+B**. The chat menu also has a **Browser** action. **Watch Browser** opens the separate Chromium session running on the bot’s computer.

## 适用范围

下文介绍 Mac 与 Windows 的聊天旁网页预览。iPhone 和 iPad 可从智能体详情的「电脑」分组进入[远端浏览器](browser-choice-decision.md)。网页预览、远端浏览器和[共享桌面](design/computer-targets.md)分别管理会话，登录状态与控制权限不能相互推断。

排查地址重复、标签恢复或远程端口转发时，先检查 [PreviewWorkspace](../App/Browser/PreviewWorkspace.swift) 和 [PreviewReach](../App/Browser/PreviewReach.swift)。还原后重新确认页面地址与共享状态，再提交内容。

## Try a project

1. Open the project’s chat and ask Hermes to start the development server and print the full URL.
2. Click the suggested address above the composer. InkBot offers up to four recent previews. Dismiss one with its ×. You can also right-click a web link in chat and choose **Open in in-app browser**.
3. Use **+ → Browser** to open another page. Try two different views of the same app, such as `http://localhost:5173/?view=one#top` and `http://localhost:5173/?view=two#top`. A different port, query, or fragment identifies a different page.
4. Choose **+ → Files**, **Terminal**, or **Review** to inspect the workspace, work in a shell, or review changes. Availability depends on the connection. Select a browser tab to return. The pop-out button moves the browser into a separate window.

Each chat has room for eight browser tabs. The browser’s **⋯** menu can pin an address across the same bot’s chats. Returning to an open tab preserves its live page. Restoring a saved tab after a restart opens its address again. Save unsent form entries or other unfinished work before quitting.

## Work on the same page

On Mac, the active in-app browser page is shared with the bot in that chat. The bot can read, click, type, and highlight elements when the gateway supports preview tools. Web sign-ins are saved for the InkBot account. Keep unrelated personal browsing in your own browser.

On Windows, tabs you open start private. Click **Share** to let Hermes work on the active page and **Shared** to stop. Tabs opened by Hermes start shared. Restored tabs start private.

For visual feedback, open the browser’s **⋯** menu and choose **Annotate Page** on Mac or **Mark Up Screenshot** on Windows. Draw or label the change, then review the attachment in your chat draft before sending it.

## Where the server runs

- On the same computer, use the development server’s HTTP or HTTPS address.
- With a saved Mac SSH gateway, InkBot can forward an HTTP server on remote loopback through that connection. Use an explicit port from 1024 through 65535, excluding the SSH and gateway ports. Relative assets and same-origin WebSockets work through the forward. Use relative URLs for API calls. InkBot does not rewrite absolute URLs inside JavaScript or tunnel HTTPS this way. Reload after the forward has been idle for 15 minutes.
- For a remote Windows gateway or a Mac gateway without SSH, use a URL reachable from your computer or open **Watch Browser** on the bot’s computer.
