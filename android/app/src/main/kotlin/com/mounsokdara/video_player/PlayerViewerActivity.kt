package com.mounsokdara.video_player

/**
 * Standalone activity used when a video is opened from another app (VIEW / SEND).
 * Back / exit finishes this activity so the user
 * returns to the other app instead of landing on the library home screen.
 */
class PlayerViewerActivity : MainActivity() {
    override fun getInitialRoute(): String = "/viewer"

    override fun onUserLeaveHint() {
    }
}
