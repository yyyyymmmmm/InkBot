"""Import the companion app's public feedback destinations before running XcodeGen."""
import plistlib
import re
import sys
from pathlib import Path
from urllib.parse import urlsplit

root = Path(__file__).resolve().parents[1]
source = Path(sys.argv[1]) if len(sys.argv) > 1 else root.parent / "oneday-app" / "Project.swift"
config = dict(re.findall(r'"(OneDayFeedback(?:EndpointURL|Email))"\s*:\s*"([^"]+)"', source.read_text()))
endpoint = urlsplit(config.get("OneDayFeedbackEndpointURL", ""))
if endpoint.scheme != "https" or not endpoint.hostname or endpoint.username or endpoint.query or "@" not in config.get("OneDayFeedbackEmail", ""):
    raise SystemExit("Expected a public HTTPS endpoint and feedback mailbox")
(root / "App/Resources/InkBotFeedback.plist").write_bytes(plistlib.dumps(config))
