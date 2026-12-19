"""Static Windows contracts, runnable without WinUI or MSBuild."""
import json
from pathlib import Path
import unittest
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / 'src/InkBot.Windows'


def source(path):
    return (APP / 'Features' / path).read_text(encoding='utf-8-sig')


class FileIcons(unittest.TestCase):
    def test_task_files_not_links(self):
        task = source('Tasks/TaskPane.cs')
        self.assertRegex(task, r'!item.IsLink && item.IsFile\s*\? FileIcon.Create\(item.Ref,')
        self.assertIn(r'item.IsLink ? "\uE71B"', task)
        self.assertIn('SafeUriPolicy.TryExternalHttp(linkUrl', task)
        self.assertIn('Copy(item.Ref)', task)

    def test_unpreviewable_only(self):
        body = source('Artifacts/ArtifactWindows.cs').split('UIElement FileBody(')[1].split('};')[0]
        self.assertLess(body.index('DelimitedFile.Read'), body.index('_ => Look.State(FileIcon.Create(name,'))
        self.assertIn('OpenInDefaultAppAsync(path, name, null)', body)

    def test_helper_status(self):
        helper = source('Transcript/HelperStatusRows.cs')
        self.assertIn('Glyph = StepGlyph(entry)', helper)
        self.assertNotIn('FileIcon', helper)

    def test_native_icon(self):
        icon = source('FileIcon.cs')
        for part in ('MediaKinds.FileIcon(', 'LinearGradientBrush', 'PathFigure', 'Colors.White', 'Text = extension'):
            self.assertIn(part, icon)
        self.assertNotIn('SvgImageSource', icon)
        for path in ('Attachments/AttachmentRenderers', 'Attachments/AttachmentTray', 'Artifacts/ArtifactsPage',
                     'Kanban/KanbanTaskPanel', 'Workspace/InspectorFiles', 'Workspace/WorkspaceListPage'):
            body = source(path + '.cs')
            self.assertIn('FileIcon.Create(', body)
            self.assertNotIn('"file.png"', body)

    def test_publish_license_catalog(self):
        items = ET.parse(APP / 'InkBot.Windows.csproj').findall('.//Content')
        self.assertFalse(any('MaterialFiles' in str(node.attrib) for node in items))
        catalog, = [node for node in items if node.get('Link') == r'Assets\Licenses\licenses.json']
        for key in ('CopyToOutputDirectory', 'CopyToPublishDirectory'):
            self.assertEqual(catalog.get(key), 'PreserveNewest')
        path = APP / catalog.attrib['Include'].replace('\\', '/')
        self.assertTrue(json.loads(path.read_text(encoding='utf-8')))


if __name__ == '__main__':
    unittest.main()
