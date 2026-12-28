<!--
DEV NOTE:
Edit test in the dev repo FIRST: https://github.com/mounsokdara/video-player.Dev .
Only publish to this public repo after it works in dev.
Every push to main here runs "Build APK" publishes a new "latest" release.
For docs-only changes, put [skip ci] in the commit message.
-->

# Video Player

Local-only Material 3 Android player. Playback uses its own engine (Android MediaCodec, plus a decode-only FFmpeg software decoder for streams the phone cannot decode). Files stay on the device.

[Download APK][download]

[download]: https://github.com/mounsokdara/video-player/releases/latest/download/com.mounsokdara.video_player-universal.apk

## Library

- Scans internal storage, SD cards, USB / OTG drives
- Optional hidden files
- Auto-refresh when videos are added, changed, or deleted
- Scan on start (optional)
- Videos tab: list or grid, search, filters, All, Bookmarked, Pinned
- Sort by name, date, size, duration, or folder (ascending or descending)
- Tap anywhere on a video row to open; checkbox is on the right while selecting
- Hold a clip for actions
- Folders tab: browse volumes folders, hold for play queue / copy / cut / share / bookmark / pin / delete / properties
- Rename only when a single item is selected
- Copy cut, paste is a bottom-right button clears after one paste
- Confirm before delete
- Resume bar on thumbnails
- Bookmarks pins
- Pull to refresh
- Hide Videos, Folders, or Settings from the bottom bar

## Open from other apps

- Open a video with Video Player `VIEW` / `SEND`
- USB device attached is recognized
- Other apps’ Open-from / Get content / Pick launches the in-app video picker
- One video at a time

## Player

- Own playback engine (MediaCodec, FFmpeg software fallback), one video at a time
- Hardware, software, or auto decoder
- Player style:
  - Bottom dialog sheet: fullscreen player, playlist as a Material sheet
  - YouTube watch page: video, details under the frame, list on the right in landscape; scroll to resize the frame; animated maximize / minimize
- Play modes: Order, Loop all, Repeat current, Shuffle all, No autoplay
- Auto play next
- Resume from last position
- Speed with optional pitch shift
- Long press 2×
- Double-tap seek
- Exclusive gestures: pinch zoom, or one-finger seek / brightness / volume, not at the same time
- Pinch zoom; zoom resets when minimizing
- Screen modes: Fit, Zoomed full screen, Original size, Stretch, 16:9, 4:3, 21:9, 2.35:1, 1:1, 9:16
- Rotation: none, sensor auto, auto to video, lock landscape / portrait each direction
- HUD only with the player controls
- Customizable title-bar buttons, quick actions, floating action buttons
- Screenshot
- Share, bookmark, delete, properties
- A-B repeat
- Sleep timer
- Lock controls
- Mirror, invert, night mode, extra dim
- Color correction: contrast, saturation, gamma, hue
- Always-hide navigation bar, or bars follow the controller
- Material 3 ripples on double-tap seek

## Mini player background

- Mini player and full player are one card with one video frame: tap to grow it to full screen, minimize to shrink it back, both with a spring scale animation
- In-app mini player scales to the screen and follows the video's shape, limited to 9 by 19 at the narrowest and 18 by 9 at the widest. The card size is limited too. The width goes from 120 up to the screen width minus the edge padding, or 45% of a wide screen, and the whole card never takes more than half of the screen height, so in landscape it stays about the size of YouTube's mini player
- Pill dock is a floating rounded pill with side margins above the navigation bar. The video fills it (cropped) under a dark gradient with title / channel and round play / pause and close buttons. It does not follow the finger, so slide up to open, slide down to dismiss, or tap to open. The player can be dragged, opened or closed again while the animation is still running. The bottom dock thumbnail has a locked size and the video is zoomed to fill it
- Mini card can be dragged anywhere; it passes behind the bottom navigation bar and the side rail
- Seven styles are Classic card (the original, title with previous / play / next), Title card (title, channel, play, close), Bottom dock, Pill dock, Tap overlay (tap shows expand, close, rewind, play, forward), Control card (rewind / play / forward strip) and Corner card (play and close on the corners). A narrow card keeps only evenly spaced buttons
- Round buttons shrink while pressed
- Playback progress line uses the theme (Material 3) colour
- Settings preview draws the real card widgets
- Pinch to resize, park to an edge, swipe down to close
- Quick gestures disabled while minimized
- Picture-in-picture
- Background play with a music-style notification
- Pause stays paused when you leave come back
- Optional remember background play for every video

## Audio

- Ten-band equalizer
- Presets: Flat, Bass, Treble, Vocal, Rock, Pop, Jazz, Classical, Dance, Electronic
- Bass boost surround
- Left / right balance
- Volume brightness overlays while gesturing
- Audio focus ducking

## Theme accessibility

- Light, dark, or system
- Dynamic color from the wallpaper; seed color picker greys out while that is on
- High contrast, grayscale, invert, night mode, extra dim
- Deuteranopia, protanopia, tritanopia filters
- Reduce motion, large controls, bold text, focus highlight
- Interface scale
- Haptic feedback
- Live Caption (Settings > Accessibility): AI captions of the spoken words while a video plays, fully offline, extracted phrase by phrase as spoken with progress shown, and cached per video so replays are instant. Caption text size, color, background and edge follow the system caption preferences. Captions can be edited in the app (text and timing, add or delete) from the Captions file sheet. Quick toggle and shortcut in the player's More sheet. The speech engine and Whisper models (Base or Small) are downloaded from Manage AI model, with default model and language settings

## System

- All-files access for deletes, renames, hidden-folder scans
- Crash report
- Developer options: debug log console
- Open-source licenses
- Created by Moun Sokdara
