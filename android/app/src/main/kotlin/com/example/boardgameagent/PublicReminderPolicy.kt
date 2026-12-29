package com.example.boardgameagent

/** Decisions are local to one service origin; no account identifier is involved. */
internal object PublicReminderPolicy {
    enum class Decision { IGNORE, SAVE, NOTIFY }

    fun shouldAskPermission(foreground: Boolean, granted: Boolean, asked: Boolean, pending: Boolean) =
        foreground && !granted && !asked && !pending

    fun canPrefetch(wifi: Boolean, internet: Boolean, validated: Boolean, unmetered: Boolean) =
        wifi && internet && validated && unmetered

    fun matchesAndroidRelease(channel: Any?, platform: Any?, architecture: Any?,
        supported: Set<String>): Boolean = channel == "stable" && platform == "android" &&
        architecture is String && (architecture == "any" || architecture in supported)

    fun groupCatalog(total: Int, children: Int) = total in 2..5 && children in 1..total

    fun catalog(previous: Long?, current: Long): Decision = when {
        current < 0 -> Decision.IGNORE
        previous == null -> Decision.SAVE
        current <= previous -> Decision.IGNORE
        else -> Decision.NOTIFY
    }

    fun release(previous: Long?, current: Long, installed: Long): Decision = when {
        current <= 0 || current <= (previous ?: 0) -> Decision.IGNORE
        current <= installed -> Decision.SAVE
        else -> Decision.NOTIFY
    }
}


internal object InteractionPolicy {
    enum class Action { CANCEL, IGNORE, UPDATE, POST }

    fun decide(count: Int, visible: Boolean, foreground: Boolean, newArrival: Boolean): Action =
        when {
            count == 0 -> Action.CANCEL
            visible -> Action.UPDATE
            foreground || !newArrival -> Action.IGNORE
            else -> Action.POST
        }
}
