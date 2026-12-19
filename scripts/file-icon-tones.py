"""Generate only non-default Windows file tones from the shared MediaKinds taxonomy."""
import argparse
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / 'HermesKit/Attachments/AttachmentModels.swift'
OUTPUT = ROOT / 'windows/src/Hermes.Core/Attachments/MediaKinds.cs'
TONES = {'pdf': 'Red', 'slides': 'Red', 'table': 'Green', 'archive': 'Orange'}


def rows(models: str) -> str:
    taxonomy = models.split('enum MediaKinds {', 1)[1]
    groups = dict(re.findall(r'static let (\w+)Extensions: Set<String> = \[([^\]]+)\]', taxonomy))
    # PDF is a single equality in kind(forExtension:), not an extension set.
    for extension, family in re.findall(r'if e == ("[a-z0-9]+") \{ return \.(\w+) \}', taxonomy):
        groups[family] = extension
    result = []
    for family, tone in TONES.items():
        names = [token.strip() for token in groups[family].split(',') if token.strip()]
        if not names or not all(re.fullmatch(r'"[a-z0-9]+"', token) for token in names):
            raise ValueError(f'Review MediaKinds.{family}')
        keys = ' or '.join(names)
        result.append(f'        {keys} => FileIconTone.{tone},')
    result.append('        _ => FileIconTone.Blue,')
    return '\n'.join(result) + '\n'


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--check', action='store_true', help='fail on stale output without writing')
    args = parser.parse_args()
    text = OUTPUT.read_text(encoding='utf-8')
    method = text.index('    private static FileIconTone IconTone(')
    start = text.index('    {\n', method) + len('    {\n')
    end = text.index('    };', start)
    updated = text[:start] + rows(SOURCE.read_text(encoding='utf-8')) + text[end:]
    if updated != text:
        if args.check:
            raise SystemExit(f'Stale Windows file tones; run {Path(__file__).name}')
        OUTPUT.write_text(updated, encoding='utf-8')


if __name__ == '__main__':
    main()
