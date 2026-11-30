import Toybox.Application;
import Toybox.Background;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;

// Runs on Garmin's background timer (registered in AchievementApp.onStart).
// Order matters: real activity detection runs FIRST, before any network call.
// It used to wait for the server poll's answer, and with the phone link down
// (HTTP -104) a whole strength workout went by with no achievement, not even
// the watch's own lines - the runs stopped at "start". The
// poll (remote test trigger / day settings) now only runs when nothing was
// detected. An event is also saved as "stranded" before its network call and
// cleared once it is shown; if the run dies mid-request, the next run shows
// it with local text instead of losing it - once: if that run dies too, the
// event is gone and detection carries on. Either path resolves the
// achievement text via AchievementResolver (LLM server, falling back to the
// local TextBank), queues it for the foreground view, and notifies. Those
// are async network calls, so Background.exit() is only called from
// onResolved / when there's nothing to do - Garmin's background model
// waits for it, within its time budget.
//
// Every stage is recorded via BgStatus so a real watch (no console) can
// show how far the last run got.
(:background)
class BackgroundService extends System.ServiceDelegate {

    // True when this run was started by the server's test trigger (short queue expiry).
    private var _isTest as Boolean = false;

    // An event whose run died before it was shown (see header).
    private static const STRANDED = "strandedEvent";

    // An event the server couldn't be reached for (battery saver, phone away):
    // held and retried every run for DEFER_SECONDS to get a real AI line,
    // then shown with the watch's own text. {"core": ..., "since": epoch}.
    private static const DEFERRED = "deferredEvent";
    private static const DEFER_SECONDS = 6 * 3600;

    function initialize() {
        ServiceDelegate.initialize();
    }

    function onTemporalEvent() as Void {
        BgStatus.mark("start");
        // Mid-workout: remember which profile is recording, then stay completely
        // silent (no notifications, no network) until it is saved/discarded.
        if (ProfileCapture.captureIfRecording()) {
            BgStatus.mark("done: recording in progress (profile captured)");
            Background.exit(false);
            return;
        }
        // A held event whose kind was turned off must not be retried: the
        // retry would queue it, notify, or call the server. Drop it and keep
        // detecting. Developer test triggers do not come through here.
        dropMutedHold(STRANDED, "stranded");
        var stranded = Application.Storage.getValue(STRANDED);
        if (stranded instanceof Dictionary) {
            // One try only: cleared BEFORE showing it. An event whose showing itself kills the
            // run used to stay saved and kill every later run too, so no new activity was ever
            // detected again (diagnostics stuck on "stranded event -> local text" for a day).
            Application.Storage.deleteValue(STRANDED);
            Application.Storage.deleteValue(DEFERRED);
            BgStatus.mark("stranded event -> local text");
            try {
                AchievementResolver.get().resolveLocal(stranded as Dictionary, method(:onResolved));
                return;
            } catch (ex) {
                BgStatus.mark("stranded event dropped: " + ex.getErrorMessage());
                WatchErr.record("stranded", -1);
            }
        }

        dropMutedHold(DEFERRED, "deferred");
        var deferred = Application.Storage.getValue(DEFERRED);
        if (deferred instanceof Dictionary && deferred["core"] instanceof Dictionary) {
            var age = Time.now().value() - (deferred["since"] as Number);
            if (age > DEFER_SECONDS) {
                Application.Storage.deleteValue(DEFERRED);
                BgStatus.mark("deferred event expired -> local text");
                AchievementResolver.get().resolveLocal(deferred["core"] as Dictionary, method(:onResolved));
            } else {
                BgStatus.mark("deferred event -> retrying server");
                resolveSaved(deferred["core"] as Dictionary, true);
            }
            return;
        }

        BgStatus.mark("detecting");
        var core = ActivityDetector.detectCoreEvent();
        if (core != null) {
            BgStatus.mark("new activity -> resolving");
            resolveSaved(core, true);
            return;
        }
        BgStatus.mark("no new activity -> polling");
        TriggerChecker.get().checkAndConsume(method(:onTriggerChecked));
    }

    function onTriggerChecked(armed as Boolean, kind as String?) as Void {
        if (armed && fireTestTrigger(kind)) {
            return;
        }

        var core = DayEvents.checkForDayEvent();
        if (core != null) {
            BgStatus.mark("day event " + core["eventType"] + " -> resolving");
            resolveSaved(core, true);
            return;
        }
        // Nothing happened: a good moment for a pending system message (API credit, refused key).
        // takeDue marks it shown, so do not call it when this announcement is off.
        if (Config.notifyOn("notifySystem")) {
            var notice = SystemNotice.takeDue();
            if (notice != null) {
                BgStatus.mark("system notice -> notifying");
                onResolved(notice as Dictionary);
                return;
            }
        }
        BgStatus.mark("done: no new activity");
        Background.exit(false);
    }

    // Saved first, so a run that dies waiting on the server doesn't lose the event.
    private function resolveSaved(core as Dictionary, canDefer as Boolean) as Void {
        if (!Config.allows(core)) {
            BgStatus.mark("done: notification off for this event");
            Background.exit(false);
            return;
        }
        Application.Storage.setValue(STRANDED, core);
        AchievementResolver.get().resolve(core, method(:onResolved), canDefer ? method(:onDeferred) : null);
    }

    // Server unreachable: keep the event (first time only stamps "since") and try again next run.
    function onDeferred(core as Dictionary) as Void {
        var held = Application.Storage.getValue(DEFERRED);
        if (!(held instanceof Dictionary)) {
            Application.Storage.setValue(DEFERRED, { "core" => core, "since" => Time.now().value() });
        }
        Application.Storage.deleteValue(STRANDED);
        BgStatus.mark("done: server unreachable -> will retry for AI text");
        Background.exit(false);
    }

    // Remote test trigger: developer builds only. Returns true when it took over this run.
    (:dev)
    private function fireTestTrigger(kind as String?) as Boolean {
        _isTest = true;
        BgStatus.mark("trigger armed (" + kind + ") -> resolving");
        // See ActivityDetector.buildFakeCore: fixed values, tier forced
        // to :legendary. Its baselineMean/Std are null, so the server
        // computes its own tier for the TEXT (probably :common) - a
        // cosmetic mismatch with our local :legendary styling/sound,
        // fine for a "does the round trip work" test.
        var test = ActivityDetector.fakeCoreForKind(kind);
        AchievementResolver.get().resolve(test, method(:onResolved), null);
        return true;
    }

    // User builds have no fake achievements at all: even if a server claimed a
    // test was armed, it is ignored and the run continues with real detection.
    (:user)
    private function fireTestTrigger(kind as String?) as Boolean {
        return false;
    }

    function onResolved(achievement as Dictionary) as Void {
        Application.Storage.deleteValue(STRANDED);
        Application.Storage.deleteValue(DEFERRED);
        // Test triggers are an explicit developer action and ignore the toggles.
        if (!_isTest && !Config.allows(achievement)) {
            BgStatus.mark("done: notification off for this event");
            Background.exit(false);
            return;
        }
        if (!achievement.hasKey("eventType")) {
            DayEvents.noteAchievement(); // the idle roast itself doesn't count as an achievement
        }
        DayEvents.noteSent();
        // Marked step by step: a crash here leaves the last stage on the diagnostics screen.
        BgStatus.mark("showing: queueing");
        try {
            PendingQueue.push(achievement, _isTest);
        } catch (ex) {
            // Still notify: a lost "Claim reward" view beats a lost achievement.
            BgStatus.mark("queue failed: " + ex.getErrorMessage());
            WatchErr.record("queue", -1);
        }
        // Do Not Disturb / alerts off: stay silent. The achievement is already
        // queued, so it is waiting the next time the app is opened.
        if (System.getDeviceSettings().doNotDisturb) {
            BgStatus.mark("done: alerts off -> queued silently");
            Background.exit(true);
            return;
        }
        BgStatus.mark("showing: notifying");
        var result = Notifier.notifyAchievement(achievement);
        BgStatus.mark("done: notified (" + result + ")");
        Background.exit(true);
    }

    // STRANDED is the core itself. DEFERRED is {"core": ..., "since": ...}.
    private function dropMutedHold(key as String, label as String) as Void {
        var saved = Application.Storage.getValue(key);
        if (!(saved instanceof Dictionary)) {
            return;
        }
        var core = saved as Dictionary;
        if (key.equals(DEFERRED)) {
            var inner = core["core"];
            if (!(inner instanceof Dictionary)) {
                return;
            }
            core = inner as Dictionary;
        }
        if (Config.allows(core)) {
            return;
        }
        Application.Storage.deleteValue(key);
        BgStatus.mark(label + " event dropped (notification off)");
    }
}
