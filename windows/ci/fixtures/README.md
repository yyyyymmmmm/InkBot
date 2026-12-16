# Local gateway fixtures

Use this directory for development tests only. Check the selected script’s port and data paths before launching. The job definitions mentioned below live in `windows/ci/windows.yml`. See the [Windows guide](../../README.md) for the release build and its separate test scope.

These loopback servers use invented credentials. Keep the Windows adaptations when syncing with `scripts/fixtures/`. Some Apple test drivers also load the base gateways from this directory.

- Jobs uses ports 9800–9809. Keep the local imports and the fallback for machines without `lsof`.
- `workspace-gateway.py` serves synthetic files, changes and a Python shell on port 9850.
- `pages-fixture-gateway.py` uses the local action-voice gateway and fixture-support modules for Kanban and Tasks. `artifacts-gateway.py` adds linked notes and repeated files on ports 9820–9829.
- `morepages-gateway.py` supports 10050–10059 and 9870–9879. The Insights tests use 9860–9863 with `HQN_MOREPAGES_ANY_PORT=1`.

capabilities-gateway.py, connectors-gateway.py and mcp-catalog.json are copied from this repo's
scripts/fixtures/ unchanged (they already load their siblings from their own folder).

[kanban boards] pages-fixture-gateway.py has one Windows-only addition the reference copy lacks: `--many-boards N` (and
`POST /__fixture/many-boards {"count": N}`) serves N invented boards with totals after Release 2.4 and Home, for the
board picker past eight boards. Off by default, so every other use is unchanged; keep it when refreshing the copy.
e2e.sh starts it with 9 and 13 boards on HQW_E2E_BOARDS_PORT (default 9816) and the next port; windows.yml uses 9812 (9), 9813 (13) and, for the
screenshots, 9814 (8).

[groups] settings-gateway.py here also takes --group-rooms (Windows only, off by default): two invented group chats
(Launch Room, Weekend Plans) in the default profile's ui_meta["hermes-bots-groups"] mirror, their members naming them in
hermes-bots.groups, for the sidebar's group chat rows (GroupSidebarEndToEndTests, the "groups" screenshot extra on port
9831, e2e.sh's HQW_E2E_GROUPS_PORT). With it, a session.create with room_plumbing makes a member's hidden
session for a room thread (never listed), and prompt.submit on one streams "<Name> here: noted." when the prompt carries
a line of yours, else "(pass)", so a round to the two members settles (GroupRoomEndToEndTests). Startup is unchanged.

[WIN-ROWS-STEP-WALK] settings-gateway.py here also holds turns and slows one bot's open (Windows only, off until asked):
POST /__settings/hold {"steps": [{name, args}, ...]} makes each later reply's turn take the next step (message.start, its
tool.start, then running on it) until POST /__settings/release (120 s at most), when the step completes and the reply
writes; GET /__settings/state's `held` counts the turns holding. /__settings/fail's slow mode also takes "seconds" (0-60,
default 35) and "profile" (only that bot's calls take it). RowStepsEndToEndTests (e2e.sh's HQW_E2E_ROWSTEPS_PORT, default
9837; windows.yml's e2e step on 9837) and the row-steps walk (the "row-steps" screenshot extra on 9838) use them.

[WIN-36] composer-gateway.py has one Windows-only addition the reference copy lacks: the unlisted "Release review" chat
(`EXTRAS`, with a link, a wide table, a model-change note, a job delivery and two edited files in its history), its sends
(one taken and failed with a usage limit, `EXTRAS_REFUSED` refused), `GET /__extras/state`, and a synthetic link page and
icon under `GET /__extras/link/...`, answered on loopback only. It changes nothing the other walks and tests see; keep it
when refreshing the copy. e2e.sh and windows.yml already start the composer stand-in; the walk is `transcript-extras`.

[WIN-42] pages-fixture-gateway.py is unchanged for Tasks › Goals: its own --task-goals (with --task-lists) seeds the five
made-up goals of the reference copy. e2e.sh starts it so on HQW_E2E_GOALS_PORT (default 9818) for GoalsEndToEndTests,
windows.yml's e2e step on 9818, and its "tasks-goals" screenshot extra on 9818 for the tasks-goals walk.

[WIN-SCREEN-WALK] screen-gateway.py is written for Windows (Bot Screen over the real wire): the build 47 acceptance gateway
plus a synthetic display side for the demo bot otto. display.status / start / observe / lease.acquire / lease.release
answer as Hermes does (an unknown param is error 4000); `/api/display/ws?display_ticket=…` speaks RFB 3.8 in binary
WebSocket messages with one raw picture generated here (no desktop is read); `/api/plugins/hermes-hq-screen/health` is the
Mac plugin's health. The socket only decodes and records the client's KeyEvent and PointerEvent messages; nothing is ever
executed. `POST /__fixture/screen {"phase": "setup"|"mac"|"ready"}` moves it between no live screen (the setup card), a Mac
screen without control (Enable Control) and control set up (Take Control); `GET /__fixture/screen` is the record. Ports
9880-9889: e2e.sh's HQW_E2E_SCREEN_PORT (default 9880) for ScreenWireEndToEndTests, windows.yml's "screen" screenshot
extra on 9880 for the bot-screen-wire walk.
[WIN-SCREEN-SETUP-SEND-WALK] It also puts otto (Otto) in the roster with a bot chat of its own, and answers and records
`file.attach` (the data URL's decoded size and SHA-256 only, never its bytes; nothing is unpacked or run) and
`prompt.submit` in the record's "chat" list, so Set Up with Hermes can be pressed: ScreenSetupWireEndToEndTests and the
"screen" extra's bot-screen-setup-send walk.
