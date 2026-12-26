"""Check Chinese feedback in the shipped catalogs without launching the app."""

import json
from pathlib import Path
import re
import unittest


ROOT = Path(__file__).resolve().parents[1]
TARGETS = ("App", "ShareExtension", "TalkActivityWidget", "NotificationService")


def unique_keys(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f"Duplicate catalog key: {key!r}")
        result[key] = value
    return result


def read_catalog(target):
    path = ROOT / target / "Resources/Localizable.xcstrings"
    entries = json.loads(path.read_text(encoding="utf-8"), object_pairs_hook=unique_keys)
    return {key: item["localizations"]["zh-Hans"]["stringUnit"]["value"]
            for key, item in entries["strings"].items() if key.strip()}


class FeedbackCopyTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.catalogs = {target: read_catalog(target) for target in TARGETS}
        cls.app = cls.catalogs["App"]

    def test_no_empty_translations(self):
        for target, catalog in self.catalogs.items():
            self.assertEqual([key for key, text in catalog.items() if not text.strip()], [], target)

    def test_frequent_feedback_fits_one_short_line(self):
        for key in (
            "Copied", "Reconnecting…", "Changes not saved",
            "Offline. InkBot will reconnect automatically.",
            "Reconnecting. Queued messages will send when connected.",
            "Use different addresses for LAN and remote access.",
            "Couldn’t verify delivery · Check again",
        ):
            with self.subTest(key=key):
                self.assertNotIn("\n", self.app[key])
                self.assertLessEqual(len(self.app[key]), 16)

    def test_inline_connection_copy_leaves_retry_to_the_control(self):
        for key in ("Can’t reach the gateway.", "Connection timed out.", "You’re offline.",
                    "Gateway temporarily unavailable.", "The gateway stopped responding.",
                    "Couldn’t Refresh", "Couldn’t load"):
            with self.subTest(key=key):
                text = self.app[key]
                self.assertLessEqual(len(text), 10)
                for guess in ("Tailscale", "开机", "重试", "重连", "\n"):
                    self.assertNotIn(guess, text)
        self.assertIn("Tailscale", self.app["Turn on Tailscale to reconnect."])
        self.assertEqual(self.app["Try Again"], "重试")

    def test_delivery_state_and_risks_remain_explicit(self):
        self.assertNotIn("自动发送", self.app["Offline. InkBot will reconnect automatically."])
        self.assertIn("自动发送", self.app["Offline. Queued messages will send when connected."])
        self.assertNotIn("失败", self.app["Couldn’t verify delivery · Check again"])
        self.assertIn("重复", self.app[
            "Delivery is unconfirmed. Sending again could run the same request twice."])
        trust = self.app["Use two trusted addresses for the same gateway. "
                         "Both can receive your session. HTTP is not encrypted."]
        for term in ("同一网关", "凭据", "HTTP", "不加密"):
            self.assertIn(term, trust)

    def test_uncertain_send_has_one_status_and_a_read_only_action(self):
        status = "发送待核对"
        self.assertEqual(self.app["Delivery unconfirmed"], status)
        self.assertEqual(self.app["Your message wasn’t delivered"], status)
        self.assertEqual(self.app["Not Delivered:"], status + "：")
        self.assertEqual(self.app["Delivery Unconfirmed · Check"], status + " · 查询")
        self.assertIn("不会重发", self.app["Checks whether %@ got this message"])
        self.assertIn("正在核对", self.app["Checking Delivery…"])
        for key in ("Not in recent messages · Check again", "Couldn’t verify delivery · Check again"):
            self.assertIn("再次核对", self.app[key])
            self.assertNotIn("重发", self.app[key])
        self.assertIn("重试", self.app["Not Delivered · Try Again"])

    def test_shared_delivery_warning(self):
        key = "InkBot couldn’t confirm the share arrived. Check the chat before sending again."
        self.assertEqual(self.app[key], self.catalogs["ShareExtension"][key])
        self.assertIn("未确认", self.app[key])

    def test_dynamic_arguments(self):
        for key in (
            "%lld more chats with %@", "%lld of %@ chats", "%lld of %lld chats",
            "%@ timed out. Retrying…", "%@ is busy. Retrying…",
            "Your answer to %@ hasn’t been sent yet. Open %@ to send it.",
        ):
            with self.subTest(key=key):
                pattern = r"%(?:lld|@)"
                self.assertEqual(re.findall(pattern, key), re.findall(pattern, self.app[key]))


if __name__ == "__main__":
    unittest.main()
