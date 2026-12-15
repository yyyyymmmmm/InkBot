# 电话 Beta 的模拟验证

当前源码使用 `.invalid` 占位服务地址。只用隔离模拟器和本地测试服务验证流程，勿输入真实密钥或拨打真实号码。下列条目描述接口和验证目标，运营商通话、计费、后台回调与生产服务尚需另行验证。

## What to check at each step

| Step | Expected behavior | What can go wrong |
| --- | --- | --- |
| Connect or replace a key | Paste the key alone. InkBot reads the provider inventory before storing it. Replacement preserves local history. | An unreadable credential store, a rejected key and a partially loaded inventory require different fixes. The working key stays in place if verification fails. |
| Choose caller ID | Select an active voice number, its Voice API connection and an assistant. Check My Setup reports configuration problems. | TeXML applications cannot serve as the Voice API connection. If a saved resource disappeared, choose its replacement deliberately. A successful inventory read alone cannot establish that the account can call every destination. |
| Configure samplehost | For call events use the built-in no-server address when samplehost accepts it, or an HTTPS endpoint you control. Check the outbound profile, permissions and destination. Review the impact on incoming calls before linking a number. | A link can change inbound routing. InkBot rechecks the current assignment before changing it and verifies the resulting assignment. A conflicting change requires refreshing. Provider changes can take effect even if a later verification fails. |
| Choose the assistant | Use a dedicated assistant to isolate its settings. Recording defaults to off in InkBot. Optimization is a separate, explicit action. | Recording is a setting on the provider assistant. Changing it can affect other uses of that assistant. InkBot checks the setting and verifies required changes before dialing. |
| Review | Check the full recipient number, goal, caller ID, opening line, voicemail preference, recording, billing and chat sharing. Edit or cancel freely. | A name or suggestion cannot authorize a call. Changing the account or setup invalidates a stale review. Calling again returns to review. |
| During the call | Return through the current-call control. Read incoming lines, answer a question, pass on a message or end the call. | Backgrounding can delay updates. A failed message or hangup needs a visible retry. Closing a view alone does not confirm a hangup. |
| After the call | Review the outcome, late transcript and available summary. Search by recipient, number or purpose. | A carrier may provide incomplete or delayed evidence. A connected line alone does not prove who answered. An unknown result should stay unknown. |
| Clear or disconnect | Delete individual calls or clear history. Disconnect removes the local key, settings, history and waiting results for this account. | Check for a storage warning before closing InkBot. Copies already sent to a chat and data held by samplehost are separate. Disconnect does not revoke the provider key or delete resources there. |

## Data boundaries

- Provider requests go directly from the device to samplehost. Apple uses Keychain. Windows uses Credential Locker for the key. Keys do not belong in prompts, chat results, screenshots, history or diagnostics.
- The call sends the reviewed task and calling details. Extra chat context is off by default. On Apple devices the user can preview and remove an excerpt of up to six recent messages and 1,200 characters. Windows does not attach a recent-message excerpt automatically.
- Recording and transcripts are distinct. A call can have text even with audio recording off. History is scoped by InkBot account. The saved limit is 50 calls with the last 300 transcript lines per call. Apple uses file protection until first unlock and requests exclusion from backup. Windows protects new saves with DPAPI and can read older unprotected history for migration.
- Returning results to the originating chat defaults to on for calls from chat. The review can turn it off for one call. Disabling the account preference cancels waiting results. Apple results can include the end of the transcript, up to about 6,000 characters. Windows sends the outcome, goal, available summary and answered questions. Treat the other party’s words as untrusted.
- A busy chat leaves the result waiting in call history. The result cannot fill the composer, become a reusable shortcut or move to another thread. InkBot records the handoff before automatic delivery to limit duplicate sharing after an interruption. If that write fails, delivery pauses. Retry Save persists the current state. A recorded handoff is not a guarantee that the chat service accepted the message.

## Implementation map

| Responsibility | Apple | Windows |
| --- | --- | --- |
| Draft selections, validation and provider changes | `App/PhoneCalls/PhoneSettingsModel.swift`, `PhoneSetupCheck.swift` | `windows/src/Hermes.Core/PhoneCalls/PhoneSettingsSession.cs`, `PhoneSetupCheck.cs` |
| Provider contract | `samplehostClient.swift` | `samplehostClient.cs`, `samplehostModels.cs` |
| Call lifecycle and storage | `PhoneCallController.swift`, `PhoneHistory.swift` | `PhoneCallController.cs`, `PhoneHistoryStore.cs` |
| Chat proposals and results | `PhoneChatLinks.swift`, `PhoneChatChip.swift` | `PhoneChatLinks.cs`, `Features/PhoneCalls/PhoneCallsFeature.cs` |
| Review and call UI | `PhoneCallView.swift`, `PhoneCallScreen.swift` | `Features/PhoneCalls/PhoneCallWindow.cs`, `PhoneHistoryPage.cs` |

The account controller owns the call while the UI is dismissed. The review captures the selected call details. The API client translates them into the [samplehost dial request](https://developers.samplehost.invalid/api-reference/call-commands/dial). Check provider command fields and event shapes against the [samplehost API schema](https://raw.githubusercontent.com/team-samplehost/openapi/master/openapi/spec3.json) when updating fixtures.

## How to verify changes

- The Apple `PhoneCallsTests` suite includes intercepted HTTP and chat delivery tests in `Tests/PhoneCallsReliabilityTests.swift`. Run the other phone suites, `SettingsOrganizationTests`, `MoreSearchTests`, `OpenClawSearchTests`, `SentTitlesTests` and `ThreadBusySendTests` alongside it.
- On a **disposable simulator**, run `zsh scripts/e2e-phone-simulation.sh <simulator-udid>`. The script installs a temporary test trust root on that simulator and uses synthetic accounts, a local TLS gateway and a fake samplehost service. Delete the disposable device after testing. Include light, dark and accessibility text sizes.
- Run the Windows core tests with `dotnet test windows/tests/Hermes.Core.Tests --filter "FullyQualifiedName~Phone|FullyQualifiedName~samplehost|FullyQualifiedName~WindowsWave3SecurityTests|FullyQualifiedName~MoreSearchSettingsTests|FullyQualifiedName~SidebarGroupingTests"`. On Windows, also build the packaged app, exercise keyboard navigation and Narrator, then check credential replacement and protected-history reload under a normal user account.
- A simulated call cannot establish carrier audio quality, accurate voicemail detection or real billing. A live acceptance test requires an authorized account, a dedicated number and a consenting recipient expecting an AI call. Verify caller ID, greeting, interruption, end-of-call status, recording choice and the final charge. Do not use customer calls as test fixtures.
