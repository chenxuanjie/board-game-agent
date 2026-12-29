package com.example.boardgameagent

fun main() {
    check(!PublicReminderPolicy.groupCatalog(1,1))
    check(PublicReminderPolicy.groupCatalog(2,2))
    check(PublicReminderPolicy.groupCatalog(5,4))
    check(!PublicReminderPolicy.groupCatalog(6,5))
    check(!PublicReminderPolicy.groupCatalog(3,0))
    check(!PublicReminderPolicy.groupCatalog(2,3))
    check(PublicReminderPolicy.shouldAskPermission(true, false, false, false))
    check(!PublicReminderPolicy.shouldAskPermission(false, false, false, false))
    check(!PublicReminderPolicy.shouldAskPermission(true, true, false, false))
    check(!PublicReminderPolicy.shouldAskPermission(true, false, true, false))
    check(!PublicReminderPolicy.shouldAskPermission(true, false, false, true))
    for (mask in 0..15) {
        val allowed = PublicReminderPolicy.canPrefetch(
            wifi = mask and 1 != 0,
            internet = mask and 2 != 0,
            validated = mask and 4 != 0,
            unmetered = mask and 8 != 0
        )
        check(allowed == (mask == 15))
    }
    check(InteractionPolicy.decide(0,true,false,false) == InteractionPolicy.Action.CANCEL)
    check(InteractionPolicy.decide(1,false,true,true) == InteractionPolicy.Action.IGNORE)
    check(InteractionPolicy.decide(1,false,false,false) == InteractionPolicy.Action.IGNORE)
    check(InteractionPolicy.decide(2,false,false,true) == InteractionPolicy.Action.POST)
    check(InteractionPolicy.decide(1,true,true,false) == InteractionPolicy.Action.UPDATE)
    val ignore = PublicReminderPolicy.Decision.IGNORE
    val save = PublicReminderPolicy.Decision.SAVE
    val notify = PublicReminderPolicy.Decision.NOTIFY
    check(PublicReminderPolicy.catalog(null, 8) == save)
    check(PublicReminderPolicy.catalog(8, 9) == notify)
    check(PublicReminderPolicy.catalog(8, 8) == ignore)
    check(PublicReminderPolicy.catalog(8, 7) == ignore)
    check(PublicReminderPolicy.catalog(null, -1) == ignore)
    check(PublicReminderPolicy.release(null, 49, 50) == save)
    check(PublicReminderPolicy.release(null, 51, 50) == notify)
    check(PublicReminderPolicy.release(51, 51, 50) == ignore)
    check(PublicReminderPolicy.release(51, 52, 50) == notify)
    check(PublicReminderPolicy.release(null, 0, 50) == ignore)
    check(PublicReminderPolicy.matchesAndroidRelease("stable", "android", "any", setOf("arm64")))
    check(PublicReminderPolicy.matchesAndroidRelease("stable", "android", "arm64", setOf("arm64")))
    check(!PublicReminderPolicy.matchesAndroidRelease("beta", "android", "any", setOf("arm64")))
    check(!PublicReminderPolicy.matchesAndroidRelease("stable", "windows", "any", setOf("arm64")))
    check(!PublicReminderPolicy.matchesAndroidRelease("stable", "android", "x64", setOf("arm64")))
    println("Public reminder version decisions passed")
}
