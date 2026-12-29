-- InkBot 墨白 DMG: bind the background on the mounted writable volume.
-- Run after: open /Volumes/InkBot; sleep 2
-- Then close-run: open /Volumes/InkBot; sleep 2; capture window with screencapture -l<id>.
-- Do NOT add `update window id ... without registering applications`; Finder errors on it.
-- For a renamed volume, change the window name and background POSIX path consistently.
tell application "Finder"
	set w to first window whose name is "InkBot"
	set wID to id of w
	set current view of window id wID to icon view
	try
		set toolbar visible of window id wID to false
	end try
	try
		set statusbar visible of window id wID to false
	end try
	try
		set pathbar visible of window id wID to false
	end try
	set bounds of window id wID to {220, 160, 900, 538}
	set opts to icon view options of window id wID
	set arrangement of opts to not arranged
	set icon size of opts to 128
	set text size of opts to 14
	set background picture of opts to (POSIX file "/Volumes/InkBot/.background/background.tiff" as alias)
	set position of item "InkBot.app" of window id wID to {162, 131}
	set position of item "Applications" of window id wID to {517, 131}
	delay 1
	close window id wID
	return wID
end tell
