## v1.0.6

## Added
- Fullscreen playlist sheet for the YouTube player theme (drag handle, works while maximized)
- Drag handle to reorder playlist items
- Long-press a playlist row for the same bottom sheet menu as the library
- Swipe left on a playlist row to remove it from the queue
- Add to current playlist from Up next and the playlist sheet

- Seven mini player styles in Theme: Classic card, Title card, Bottom dock, Pill dock, Tap overlay, Control card and Corner card, each with a live preview of the real controls
- Force always play toggle; prevent auto pause 
- Copy / move progress UI with file size, timer, speed, item count (1/9), cancel, keep screen on, and a Background button that hides the dialog without battery permission
- Transfer progress bar (for delete or copy/cut files)
- Bouncy effect
- Import AI model (untested)
- Shows exactly which build type you are using, for example GitHub or F-Droid
- Delete message

## Improvement
- Navigation bar slides down while the player opens and back up when it minimizes, with a new close and open animation
- Player rewrite, the code is stacked in one group instead of duplicating the UI
- Rewrote the hardcoded mini player safe zone and scale
- Round mini player buttons shrink while pressed
- Equalizer rewritten as one shared effect for the whole app, so it stays connected while paused and when you open or close the equalizer page
- Use `content://{path}` instead of save to cache; in the older build— when you share/open from another app, the app store your file inside cache sitting there without auto cleanup
- F-Droid build no longer asks for the app installer permission when you update, following their advice "MR"
- APKs are named Video_Player_[Version]_[Architecture]_b-[Channel]
- app no longer attempt to ask for `"MANAGE_EXTERNAL_STORAGE"` if you have android 10, mow it's instead check for android 11 or above. This permission only ask when you wanted to `write` your storage, like: rename, copy/cut, and delete
- Auto unhide mini player when u open same video
- Removed the built-in flutter leftover stackbar
- Da stackbar no longer stay behind mini player
- Notify you unsupprted format lol
- Deleted video is still be able to open by clicking mini player instead of fail, in da playlist it will mark as deleted onces you switches, the video automaticly removed from da playlist
## Fixed
- When you rotate your phone to horizontal reverse, the navigation bar had too much empty space.
- Sticky mini player safe zone including sticky arrow
- The parked arrow tab stopped at the safe zone while you dragged it, it now follows your finger anywhere and only springs back inside when you let go
- Mini player card was far bigger than YouTube's in landscape, it now has a maximum size based on the screen width and height
- Equalizer disconnected when you paused and opened the equalizer page, until you turned it on again or resumed the video
- Buttons on mini player cards maximized the player instead of doing their action
- When opened from another app, the video player doesn't exit but goes to the home screen instead
- Player crash when the playlist does not contain the opened video
- App crashes when you resize to the smallest horizontal
- Auto Resume in background bug: When you play a video then switch to another app after you paused a video from another app, this cause my app to play in the background even though you have background turn on
