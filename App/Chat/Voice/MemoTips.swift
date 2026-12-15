// The two memo tips (spec 1x-voice §3.7, V8), never TipKit (no extra framework at launch). "Now Hold to Record" after
// the permission prompt answered Allow; "Hold to Record" once after the first tap-locked memo. They never time out;
// closing one (or learning the gesture) retires it for good. Drawn as a card in the chat
// (TalkTipBubble.swift), not a popover: a popover took the next tap anywhere on the screen.

import UIKit

enum MemoTips {
    static func key(_ tip: MemoTip) -> String {
        switch tip {
        case .nowHold: "hq.voice.tip.nowHold"
        case .holdToRecord: "hq.voice.tip.holdToRecord"
        }
    }

    /// Done, or tips are off (Settings › Chat › In-App Tips).
    static func isDone(_ tip: MemoTip) -> Bool { !InAppTips.isOn || UserDefaults.standard.bool(forKey: key(tip)) }
    static func finish(_ tip: MemoTip) { UserDefaults.standard.set(true, forKey: key(tip)) }

    static func title(_ tip: MemoTip) -> String {
        switch tip {
        // [mac] Stress test 2026-10-28 #27: the titles name the mouse's way too, as the messages under them do.
        case .nowHold: DeviceWord.isMac ? String(localized: "Now Click and Hold to Record") : String(localized: "Now Hold to Record")
        case .holdToRecord: DeviceWord.isMac ? String(localized: "Click and Hold to Record") : String(localized: "Hold to Record")
        }
    }

    static func message(_ tip: MemoTip) -> String {
        switch tip {
        // [mac] A mouse holds the button down: "click and hold", as the screen viewers' hints say.
        case .nowHold: DeviceWord.isMac ? String(localized: "Click and hold the mic and talk, then let go to send.") : String(localized: "Hold the mic and talk, then let go to send.")
        case .holdToRecord: DeviceWord.isMac ? String(localized: "Next time, click and hold the mic and let go to send.") : String(localized: "Next time, hold the mic and let go to send.")
        }
    }
}
