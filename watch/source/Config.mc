import Toybox.Application;
import Toybox.Lang;
import Toybox.Math;
import Toybox.System;
import Toybox.Time;

// serverUrl/sharedKey. A build with values baked in (build_personal.sh,
// store builds) always uses those: Properties and their Storage mirror
// survive a sideloaded update, so a key from an older install used to win
// over the new build's key and every request got 401 - silently, since the
// watch then writes its own lines. Without baked values (plain dev builds),
// Application.Properties is the source of truth, but it is not reliably
// readable from the background process: on a real watch the background job
// reported "no serverUrl set" while the foreground app (same install)
// reached the server fine. Storage does work in the background (BgStatus
// depends on it), so the foreground copies the values into Storage at launch
// (mirrorToStorage) and the background falls back to that copy.
//
// Notification toggles (notifyStepsReached and the rest) use the same
// mirror. The background reads only Storage: a Properties read there has
// come back empty on a real watch, and trusting that would ignore a toggle
// the user had turned off. A missing value means on, matching the property
// default, so an update does not change which announcements fire.
(:background)
class Config {
    static var lastBakedError as String? = null;
    private static const STORE_URL = "cfgServerUrl";
    private static const STORE_KEY = "cfgSharedKey";

    static function serverUrl() as String? {
        return read("serverUrl", STORE_URL);
    }

    static function sharedKey() as String? {
        return read("sharedKey", STORE_KEY);
    }

    // True unless this announcement has been stored as off. Unknown keys
    // (and a value that is not a boolean or a number) stay on.
    static function notifyOn(key as String) as Boolean {
        var v = Application.Storage.getValue(key);
        if (v instanceof Boolean) {
            return v as Boolean;
        }
        if (v instanceof Number) {
            return (v as Number) != 0;
        }
        return true;
    }

    // Activities have no eventType. Day events and system notices do.
    // An event type this build does not know stays allowed.
    static function allows(core as Dictionary) as Boolean {
        if (!core.hasKey("eventType")) {
            return notifyOn("notifyActivity");
        }
        var eventType = core["eventType"];
        if (!(eventType instanceof String)) {
            return true;
        }
        var key = notifyKey(eventType as String);
        if (key == null) {
            return true;
        }
        return notifyOn(key);
    }

    // Call from the FOREGROUND (AchievementApp.onStart / onSettingsChanged).
    static function mirrorToStorage() as Void {
        mirror("serverUrl", STORE_URL);
        mirror("sharedKey", STORE_KEY);
        mirrorBool("notifyActivity");
        mirrorBool("notifyStepsReached");
        mirrorBool("notifyStepsMissed");
        mirrorBool("notifyFloorsReached");
        mirrorBool("notifyRestingHr");
        mirrorBool("notifyBodyBattery");
        mirrorBool("notifySedentary");
        mirrorBool("notifyNothingToday");
        mirrorBool("notifySystem");
    }

    // Sent as X-Device-Id on every request. A hosted server (one server for
    // everyone) keys the trial/licence and the "do not repeat" history on it;
    // a personal server ignores it. The watch's own id when it has one, else a
    // random id made once and kept in Storage (older simulators return null).
    static function deviceId() as String {
        try {
            var id = System.getDeviceSettings().uniqueIdentifier;
            if (id instanceof String && (id as String).length() > 0) {
                return id as String;
            }
        } catch (ex) {
        }
        var saved = Application.Storage.getValue(STORE_DEVICE_ID);
        if (saved instanceof String) {
            return saved as String;
        }
        var made = "gen-" + Time.now().value().toString() + "-" + Math.rand().toString();
        Application.Storage.setValue(STORE_DEVICE_ID, made);
        return made;
    }
    private static const STORE_DEVICE_ID = "cfgDeviceId";

    // For diagnostics: which sources have a value, without revealing it.
    static function describe() as String {
        return "props:" + (fromProperties("serverUrl") == null ? "-" : "url")
            + " store:" + (fromStorage(STORE_URL) == null ? "-" : "url")
            + " baked:" + (fromBaked("serverUrl") == null ? "-" : "url")
            + (lastBakedError == null ? "" : " err:" + lastBakedError);
    }

    private static function read(propKey as String, storeKey as String) as String? {
        var b = fromBaked(propKey);
        if (b != null) {
            return b;
        }
        var v = fromProperties(propKey);
        if (v != null) {
            return v;
        }
        return fromStorage(storeKey);
    }

    // Compile-time value from resources/strings (bypasses persisted
    // Properties, which can hold an empty value from an older install).
    // The Rez lookup stays inside the try (the strings are background-scoped, see strings.xml).
    private static function fromBaked(propKey as String) as String? {
        try {
            return nonEmpty(Application.loadResource(propKey.equals("serverUrl") ? Rez.Strings.CfgServerUrl : Rez.Strings.CfgSharedKey));
        } catch (ex) {
            lastBakedError = ex.getErrorMessage();
            return null;
        }
    }

    private static function notifyKey(eventType as String) as String? {
        if (eventType.equals("steps_goal")) { return "notifyStepsReached"; }
        if (eventType.equals("goal_missed")) { return "notifyStepsMissed"; }
        if (eventType.equals("floors_goal")) { return "notifyFloorsReached"; }
        if (eventType.equals("resting_hr")) { return "notifyRestingHr"; }
        if (eventType.equals("body_battery_low")) { return "notifyBodyBattery"; }
        if (eventType.equals("sedentary")) { return "notifySedentary"; }
        if (eventType.equals("no_achievement_today")) { return "notifyNothingToday"; }
        if (eventType.equals("system_notice")) { return "notifySystem"; }
        return null;
    }

    private static function mirror(propKey as String, storeKey as String) as Void {
        var v = fromProperties(propKey);
        if (v != null) {
            Application.Storage.setValue(storeKey, v);
        }
    }

    // Only write a real boolean. A failed read must not store "off" and
    // silence announcements the user never turned off.
    private static function mirrorBool(key as String) as Void {
        var v = fromPropertiesBool(key);
        if (v != null) {
            Application.Storage.setValue(key, v);
        }
    }

    private static function fromProperties(key as String) as String? {
        try {
            if (!(Toybox.Application has :Properties)) {
                return null;
            }
            return nonEmpty(Application.Properties.getValue(key));
        } catch (ex) {
            return null;
        }
    }

    private static function fromPropertiesBool(key as String) as Boolean? {
        try {
            if (!(Toybox.Application has :Properties)) {
                return null;
            }
            var v = Application.Properties.getValue(key);
            if (v instanceof Boolean) {
                return v as Boolean;
            }
            if (v instanceof Number) {
                return (v as Number) != 0;
            }
            return null;
        } catch (ex) {
            return null;
        }
    }

    private static function fromStorage(key as String) as String? {
        return nonEmpty(Application.Storage.getValue(key));
    }

    private static function nonEmpty(v) as String? {
        if (v == null || !(v instanceof String) || (v as String).length() == 0) {
            return null;
        }
        return v as String;
    }
}
