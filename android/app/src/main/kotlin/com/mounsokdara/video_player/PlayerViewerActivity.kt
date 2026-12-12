package com.mounsokdara.video_player

/**
 * Standalone activity used when a video is opened from another app (VIEW / SEND).
 * Launch state is "external". Back / exit finishes this activity so the user
 * returns to the other app instead of landing on the library home screen.
 */
class PlayerViewerActivity : MainActivity() {
    override fun getInitialRoute(): String = "/viewer"

    /** Exposed via MethodChannel as launchState = "external". */
    override fun launchState(): String = "external"

    override fun onUserLeaveHint() {
    }
}
