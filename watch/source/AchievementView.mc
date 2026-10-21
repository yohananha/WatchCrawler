import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.Timer;
import Toybox.WatchUi;

// The pixel-art popup: three scenes (Unlock / Record / Reward), each a
// vertical stack of pixel-font text that "waves in" character by character,
// plus a dot ring and particle bursts. Ported from the approved design spec
// with a few deliberate simplifications (see comments below and the plan
// file) made because this had to be built and verified without anyone able
// to look at the actual screen - noted so they're easy to revisit:
//   - No cross-fade/"wave out": each scene fully replaces the last on cut.
//   - Ring dots are binary lit/unlit, not alpha-faded.
//   - Text is fit to the circle's per-line chord (ChordFit) inside the fixed
//     bands below; anything that still doesn't fit is clipped.
//   - Tap/back dismiss the whole achievement rather than skipping scenes.
class AchievementView extends WatchUi.View {

    // The allowed text area: every text element is fit (ChordFit) to the
    // circle's chord inside one of these vertical bands, so nothing leaves the
    // round screen. The only place that defines where text may go.
    private const HERO_Y = 82;
    private const TITLE_TOP = 142;
    private const TITLE_BOTTOM = 198;
    private const STAT_Y = 204;
    private const COMMENT_TOP = 250;
    private const COMMENT_BOTTOM = 376;
    private const REWARD_TOP = 196;
    private const REWARD_MAIN_BOTTOM = 296;
    private const REWARD_BOTTOM = 376;
    private const TIER_WORD_Y = 258;

    private var _a as Dictionary;
    private var _tier as Symbol;
    private var _palette as Array<Number>;

    private var _scene as Number = 0;
    private var _cachedScene as Number = -1;
    private var _sceneStartMs as Number = 0;
    private var _timer as Timer.Timer?;

    private var _recordDuration as Float = 4.5;
    private var _rewardDuration as Float = 3.5;
    // Fitted lines are {"text", "top"} (ChordFit.fitBlock), drawn at their own top.
    private var _commentaryLines as Array<Dictionary> = [];
    private var _commentaryFont;
    private var _titleLines as Array<Dictionary> = [];
    private var _titleFont;
    private var _hero as String = "";
    private var _heroFont;
    private var _stat as String = "";
    private var _statFont;
    private var _tierWord as String = "";
    private var _tierFont;
    private var _rewardMainLines as Array<Dictionary> = [];
    private var _rewardMainFont;
    private var _rewardPunchLines as Array<Dictionary> = [];
    private var _rewardPunchFont;
    private var _rewardPunch as String?;

    private var _fPx16, _fPx24, _fPx30, _fPx38, _fPx46, _fPx56, _fSk26, _fSk22, _fSk18;

    function initialize(achievement as Dictionary) {
        View.initialize();
        _a = achievement;
        _tier = tierFromString(stringField("tier", "common"));
        _palette = Palette.forTier(_tier);
    }

    function onLayout(dc as Dc) as Void {
        _fPx16 = WatchUi.loadResource(Rez.Fonts.Px16);
        _fPx24 = WatchUi.loadResource(Rez.Fonts.Px24);
        _fPx30 = WatchUi.loadResource(Rez.Fonts.Px30);
        _fPx38 = WatchUi.loadResource(Rez.Fonts.Px38);
        _fPx46 = WatchUi.loadResource(Rez.Fonts.Px46);
        _fPx56 = WatchUi.loadResource(Rez.Fonts.Px56);
        _fSk26 = WatchUi.loadResource(Rez.Fonts.Sk26);
        _fSk22 = WatchUi.loadResource(Rez.Fonts.Sk22);
        _fSk18 = WatchUi.loadResource(Rez.Fonts.Sk18);
    }

    function onShow() as Void {
        System.println("[ACH] showing " + stringField("tier", "?") + ": " + stringField("title", "?") + " | " + stringField("stat", "?"));
        _scene = 0;
        _cachedScene = -1;
        _sceneStartMs = System.getTimer();
        Fanfare.play(stringField("sound", "chime"));
        Fanfare.vibrate(_tier);

        _timer = new Timer.Timer();
        _timer.start(method(:onTick), 40, true); // ~25fps
    }

    function onTick() as Void {
        WatchUi.requestUpdate();
    }

    function onUpdate(dc as Dc) as Void {
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.clear();

        if (_scene != _cachedScene) {
            recomputeSceneLayout(dc);
            _cachedScene = _scene;
        }

        var now = System.getTimer();
        var elapsed = (now - _sceneStartMs) / 1000.0;
        var duration = sceneDuration();

        if (elapsed > duration && _scene < 2) {
            _scene += 1;
            _sceneStartMs = now;
            elapsed = 0.0;
            recomputeSceneLayout(dc);
            _cachedScene = _scene;
            if (_scene == 2) {
                Fanfare.confirm();
            }
        }

        var cx = dc.getWidth() / 2;
        var cy = dc.getHeight() / 2;
        var ringColor = Palette.ringColor(_tier);
        var ringRadius = (dc.getWidth() / 2) - 22;

        if (_scene == 0) {
            Ring.draw(dc, cx, cy, ringRadius, 8, 40, ringColor, 0, elapsed);
            drawUnlock(dc, cx, elapsed);
        } else if (_scene == 1) {
            Ring.draw(dc, cx, cy, ringRadius, 8, 40, ringColor, 1, elapsed);
            drawRecord(dc, cx, elapsed);
        } else {
            Ring.draw(dc, cx, cy, ringRadius, 8, 40, ringColor, 2, elapsed);
            drawReward(dc, cx, elapsed);
        }
    }

    function onHide() as Void {
        if (_timer != null) {
            _timer.stop();
            _timer = null;
        }
    }

    private function sceneDuration() as Float {
        if (_scene == 0) { return 4.2; }
        if (_scene == 1) { return _recordDuration; }
        return _rewardDuration;
    }

    private function recomputeSceneLayout(dc as Dc) as Void {
        var cy = dc.getHeight() / 2;
        var r = ChordFit.safeRadius(dc);

        if (_scene == 0) {
            _tierWord = stringField("tier", "common").toUpper();
            _tierFont = ChordFit.fitLine(dc, _tierWord, TIER_WORD_Y, [_fPx46, _fPx38, _fPx30, _fPx24], cy, r);
            _tierWord = ChordFit.clipLine(dc, _tierWord, _tierFont, TIER_WORD_Y, cy, r);
        } else if (_scene == 1) {
            _hero = stringField("hero", "ACTIVITY").toUpper();
            _heroFont = ChordFit.fitLine(dc, _hero, HERO_Y, [_fPx56, _fPx46, _fPx38, _fPx30, _fPx24], cy, r);
            _hero = ChordFit.clipLine(dc, _hero, _heroFont, HERO_Y, cy, r);

            var titleFit = ChordFit.fitBlock(dc, stringField("title", "").toUpper(), TITLE_TOP, TITLE_BOTTOM,
                [_fPx30, _fPx24, _fPx16], cy, r);
            _titleFont = titleFit["font"];
            _titleLines = titleFit["lines"] as Array<Dictionary>;

            _stat = stringField("stat", "").toUpper();
            _statFont = ChordFit.fitLine(dc, _stat, STAT_Y, [_fPx38, _fPx30, _fPx24, _fPx16], cy, r);
            _stat = ChordFit.clipLine(dc, _stat, _statFont, STAT_Y, cy, r);

            // Biggest font whose wrapped lines fit the band, down to Sk18.
            var text = stringField("text", "");
            var fit = ChordFit.fitBlock(dc, text, COMMENT_TOP, COMMENT_BOTTOM, [_fSk26, _fSk22, _fSk18], cy, r);
            _commentaryFont = fit["font"];
            _commentaryLines = fit["lines"] as Array<Dictionary>;

            var typingSec = TypeText.typingDuration(text, 26.0);
            var readBuffer = 1.2 + 0.02 * text.length();
            var d = 1.6 + typingSec + readBuffer + 0.3 * _commentaryLines.size();
            if (d < 4.5) { d = 4.5; }
            if (d > 11.0) { d = 11.0; }
            _recordDuration = d;
        } else if (_scene == 2) {
            var reward = stringField("reward", "");
            var splitIdx = reward.find(". ");
            var mainText = reward;
            _rewardPunch = null;
            if (splitIdx != null) {
                mainText = reward.substring(0, (splitIdx as Number) + 1);
                _rewardPunch = trimLeft(reward.substring((splitIdx as Number) + 1, reward.length())).toUpper();
            }
            var mainFit = ChordFit.fitBlock(dc, mainText.toUpper(), REWARD_TOP, REWARD_MAIN_BOTTOM,
                [_fPx30, _fPx24, _fPx16], cy, r);
            _rewardMainFont = mainFit["font"];
            _rewardMainLines = mainFit["lines"] as Array<Dictionary>;

            _rewardPunchLines = [] as Array<Dictionary>;
            if (_rewardPunch != null) {
                // Starts right under the main text and may use the rest of the band.
                var mainLast = _rewardMainLines[_rewardMainLines.size() - 1];
                var punchTop = (mainLast["top"] as Number) + dc.getFontHeight(_rewardMainFont) + 8;
                var punchFit = ChordFit.fitBlock(dc, _rewardPunch as String, punchTop, REWARD_BOTTOM,
                    [_fSk26, _fSk22, _fSk18], cy, r);
                _rewardPunchFont = punchFit["font"];
                _rewardPunchLines = punchFit["lines"] as Array<Dictionary>;

                var typingSec2 = TypeText.typingDuration(_rewardPunch as String, 20.0);
                var d2 = 1.6 + typingSec2 + 1.5 + 0.3 * _rewardMainLines.size();
                if (d2 < 4.5) { d2 = 4.5; }
                _rewardDuration = d2;
            } else {
                _rewardDuration = 3.5 + 0.3 * _rewardMainLines.size();
            }
        }
    }

    private function drawUnlock(dc as Dc, cx as Number, t as Float) as Void {
        var headline2 = _tier == :cursed ? "UNLOCKED?" : "UNLOCKED";
        Wave.draw(dc, "ACHIEVEMENT", _fPx24, cx, 118, _palette, t - 0.3, 0.04, 0.0);
        Wave.draw(dc, headline2, _fPx30, cx, 160, _palette, t - 0.6, 0.05, 0.0);

        var burstPalette = _tier == :cursed ? Palette.RED : Palette.GOLD;
        var burstCount = _tier == :cursed ? 10 : 18;
        var burstReach = _tier == :cursed ? 90 : 160;
        Burst.draw(dc, cx, 258, burstPalette, burstCount, burstReach, t - 1.6, 1.0);

        // Tier icon (star/diamond/skull) pops in between the headline and the tier word.
        var iconT = t - 1.4;
        if (iconT > 0.0 && TierIcon.hasIcon(_tier)) {
            var cell = iconT < 0.15 ? 3 : (iconT < 0.3 ? 4 : 5);
            TierIcon.draw(dc, _tier, cx, 206, cell, Palette.tierColorPair(_tier));
        }

        var shimmer = _tier == :legendary ? 8.0 : 0.0;
        Wave.draw(dc, _tierWord, _tierFont, cx, TIER_WORD_Y, Palette.tierWordColor(_tier), t - 1.8, 0.06, shimmer);
    }

    private function drawRecord(dc as Dc, cx as Number, t as Float) as Void {
        Wave.draw(dc, _hero, _heroFont, cx, HERO_Y, _palette, t - 0.1, 0.08, 0.0);
        for (var i = 0; i < _titleLines.size(); i++) {
            var tl = _titleLines[i];
            Wave.draw(dc, tl["text"] as String, _titleFont, cx, tl["top"] as Number, _palette, t - (0.5 + i * 0.2), 0.03, 0.0);
        }
        Wave.draw(dc, _stat, _statFont, cx, STAT_Y, _palette, t - 0.9, 0.04, 0.0);
        Burst.draw(dc, cx, 226, _palette, 12, 110, t - 1.3, 0.8);

        var typeStart = 1.6;
        var rate = 26.0;
        var cursorColor = _palette[2 % _palette.size()];
        var cumulativeChars = 0;
        for (var i = 0; i < _commentaryLines.size(); i++) {
            var line = _commentaryLines[i]["text"] as String;
            var lineStart = typeStart + cumulativeChars / rate;
            TypeText.draw(dc, line, _commentaryFont, cx, _commentaryLines[i]["top"] as Number, cursorColor, t - lineStart, rate, null);
            cumulativeChars += line.length() + 1;
        }
    }

    private function drawReward(dc as Dc, cx as Number, t as Float) as Void {
        var heading = _tier == :cursed ? "REWARD?" : "REWARD";
        var headColor = _tier == :cursed ? Palette.RED : Palette.GOLD;
        Wave.draw(dc, heading, _fPx38, cx, 132, headColor, t - 0.1, 0.06, _tier == :legendary ? 8.0 : 0.0);
        Burst.draw(dc, cx, 156, headColor, 14, 140, t - 0.2, 0.9);

        var dividerT = Easing.clamp01((t - 0.6) / 0.3);
        var barW = (Easing.outCubic(dividerT) * 100).toNumber();
        if (barW > 0) {
            dc.setColor(_palette[0], Graphics.COLOR_TRANSPARENT);
            dc.fillRectangle(cx - barW / 2, 184, barW, 3);
        }

        for (var i = 0; i < _rewardMainLines.size(); i++) {
            var ml = _rewardMainLines[i];
            Wave.draw(dc, ml["text"] as String, _rewardMainFont, cx, ml["top"] as Number, _palette, t - (0.8 + i * 0.2), 0.03, 0.0);
        }

        if (_rewardPunch != null) {
            var hot = lastWord(_rewardPunch as String);
            var cursorColor = _palette[2 % _palette.size()];
            var cumulativeChars = 0;
            for (var i = 0; i < _rewardPunchLines.size(); i++) {
                var line = _rewardPunchLines[i]["text"] as String;
                var lineStart = 1.6 + cumulativeChars / 20.0;
                // The red word is the last one, so only the last line can hold it.
                var hotWord = i == _rewardPunchLines.size() - 1 ? hot : null;
                TypeText.draw(dc, line, _rewardPunchFont, cx, _rewardPunchLines[i]["top"] as Number, cursorColor, t - lineStart, 20.0, hotWord);
                cumulativeChars += line.length() + 1;
            }
        }
    }

    private function lastWord(s as String) as String {
        var lastSpace = -1;
        for (var i = s.length() - 1; i >= 0; i--) {
            if (s.substring(i, i + 1).equals(" ")) {
                lastSpace = i;
                break;
            }
        }
        if (lastSpace < 0) { return s; }
        return s.substring(lastSpace + 1, s.length());
    }

    // Defensive against a stale achievement dict from a Storage-persisted
    // queue built by an older version of this code (see PendingQueue's
    // QUEUE_KEY comment) - missing/wrong-type fields fall back instead of
    // throwing an "Unexpected Type Error" mid-render.
    private function stringField(key as String, fallback as String) as String {
        if (!_a.hasKey(key)) {
            return fallback;
        }
        var v = _a[key];
        return v instanceof String ? v : fallback;
    }

    private function trimLeft(s as String) as String {
        var start = 0;
        while (start < s.length() && s.substring(start, start + 1).equals(" ")) {
            start += 1;
        }
        return s.substring(start, s.length());
    }

    private function tierFromString(t as String) as Symbol {
        if (t.equals("cursed")) { return :cursed; }
        if (t.equals("rare")) { return :rare; }
        if (t.equals("epic")) { return :epic; }
        if (t.equals("legendary")) { return :legendary; }
        return :common;
    }
}
