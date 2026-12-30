#!/usr/bin/env python3
"""Guard against a consumer silently returning to local constants."""
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CAPSULE = 'Ring Face Limit MeterWidth MeterHeight Palette Gap'
CONSUMERS = {
    'App/Chat/Activity/WorkCapsule.swift': ('NativeDesign', CAPSULE),
    'windows/src/InkBot.Windows/Features/Transcript/WorkCapsule.cs': ('NativeDesign', CAPSULE),
    'HermesKit/Activity/TodoRules.swift': ('ActivityPolicy', 'isTodoTool finishedLinger'),
    'windows/src/Hermes.Core/Activity/TodoRules.cs': ('ActivityPolicy', 'IsTodoTool FinishedLinger'),
}


if __name__ == '__main__':
    errors = []
    for path, (owner, names) in CONSUMERS.items():
        source = re.sub(r'//[^\n]*|/\*.*?\*/', '', (ROOT / path).read_text(encoding='utf-8'), flags=re.S)
        for name in names.split():
            if not re.search(rf'\b{owner}\.{name}\b', source):
                errors.append(f'{path}: missing {owner}.{name}')
    if errors:
        raise SystemExit('\n'.join(errors))
    print('Native work capsule tokens match.')
