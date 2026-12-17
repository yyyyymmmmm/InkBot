"""Headless regression checks for InkBot's scoped iPhone menu localization."""

import json
from pathlib import Path
import unittest


ROOT = Path(__file__).resolve().parents[1]
CATALOG = json.loads((ROOT / "App/Resources/Localizable.xcstrings").read_text())["strings"]
PREFIX = "inkbot.iphone."


def text(path, start, end):
    return (ROOT / path).read_text().split(start, 1)[1].split(end, 1)[0]


def zh(key):
    return CATALOG[key]["localizations"]["zh-Hans"]["stringUnit"]["value"]


class IPhoneScopedMenuCopyTests(unittest.TestCase):
    def test_simplified_chinese_titles(self):
        expected = {
            "identity.details": "详情",
            "identity.new": "新建",
            "sessions.outside": "外部",
            "sessions.background": "后台",
            "sessions.archived": "归档对话",
            "sessions.new-replies": "新回复",
            "agents.manage": "管理",
            "agents.show-hidden-one": "显示隐藏项（%lld）",
            "agents.show-hidden-many": "显示隐藏项（%lld）",
            "tasks.dismiss-failure-notices": "忽略失败提醒",
            "tasks.create-copy": "创建副本",
            "library.add-to-draft": "加入会话草稿",
            "library.open-source-chat": "打开来源会话",
        }
        for key, title in expected.items():
            with self.subTest(key=key):
                self.assertEqual(zh(PREFIX + key), title)

    def test_shared_copy_is_unchanged(self):
        original = {
            "Bot Info": "智能体信息",
            "New Agent": "新建智能体",
            "Archived Chats": "已归档会话",
            "Outside Chats": "外部聊天",
            "Background Runs": "后台运行",
            "Manage Agents": "管理智能体",
            "New": "新",
        }
        for key, title in original.items():
            with self.subTest(key=key):
                self.assertEqual(zh(key), title)

    def test_short_identity_copy_keeps_context_for_voiceover(self):
        body = text("App/Root/InkBotHeader.swift", "private func identityChoices()", "private var canShowBot:")
        self.assertIn('phone ? String(localized: "inkbot.iphone.identity.details"', body)
        self.assertIn('phone ? String(localized: "inkbot.iphone.identity.new"', body)
        self.assertIn('info.accessibilityLabel = String(localized: "Bot Info")', body)
        self.assertIn('new.accessibilityLabel = String(localized: "New Agent")', body)

    def test_phone_source_switches_and_archive_destination_are_intact(self):
        body = text("App/Sessions/SessionsViewController.swift", "private func phoneMenu(", "private func filterElements(")
        self.assertIn(".outside, checked: state.showOutsideChats", body)
        self.assertIn(".runs, checked: state.showBackgroundRuns", body)
        self.assertIn("self?.pickArchivedSide(!archived)", body)

    def test_library_source_title_does_not_leak_to_generic_artifacts(self):
        body = text("App/Pages/Artifacts/ArtifactsViewController.swift", "private var librarySourceChatTitle:", "private func fileDetails(")
        self.assertIn("isInkBotLibrary && UIDevice.current.userInterfaceIdiom == .phone", body)
        self.assertIn('return String(localized: "Show in Chat")', body)


if __name__ == "__main__":
    unittest.main()
