## v1.0.7

## New
- Warning before deleting a whole storage. Continue unlocks 5 seconds after ticking "I know what im doing"; video files only is the default
- "Skip mounted" leaves internal and mounted storage out, and deletes the other selected items
- "File already exists" dialog: replace, skip or keep both, with apply to all conflicts
- Confirmation before cancelling a copy or move
- Licenses include the app and native libraries
- Live Caption toggle in Accessibility, with a Download shortcut when no AI model is installed

## AI models
- Asks before downloading the speech engine or a model; the engine can be skipped with Later when picking a model
- The speech engine is native code from github.com, not built or reviewed by F-Droid, so it bypasses F-Droid's checks. Both speech engine dialogs say so. Only the engine file is verified with SHA-256, the voice detection model and Whisper models are not
- Import a folder (up to 3 subfolders deep), replace or rename duplicates
- Export, delete and rename imported models, or set one as default from the model list
- Model list is kept in app data
- "AI model needed" opens the Download screen

## Improved
- One window for videos from other apps
- PiP has previous, play/pause and next
- Floating mini player can be reversed mid-animation
- Skeleton loading in the mini player and Changelog
- Clickable links; Markdown in changelog and licenses
- The clipboard is also cleared after a cancelled paste
- Keep both names a duplicate with a number in brackets, like video (1).mp4
- Copy and paste in the same folder names the copy like video_copy(1).mp4, it was video_copy.mp4
- Snackbar when Caption preferences or folder access cannot be opened, and when resume history, the console log or the Caption cache is cleared
- Captions match your Android Caption preferences more closely: size, font family and a background behind each line
- File names limited to 255 bytes, with a counter in Rename
- Network description lists every host
- Version tag points at the released commit

## Removed
- list.json model import

## Fixed
- Crash when deleting a button mid-drag in the button editor
- Player hiding controls and system bars while the equalizer is open
- PiP showing the whole app screen
- Video starting while the mini player is hidden
- Imported default model shown as Whisper Base
- Freeze when importing large files
- Copy and replace could delete files. Folders are merged instead of deleted, a replaced file stays until the new copy is complete, and a folder can no longer replace the folder that holds it
- AVI and FLV marked as deleted, and a crash report window opening over the unsupported format message
- Second video from another app not replacing the first
- Unreadable status bar icons on About and Equalizer
- Same screen opening twice
- Tap effects replaying, or drawn over controls
- .tar.gz copies were named like a.tar_copy.gz
