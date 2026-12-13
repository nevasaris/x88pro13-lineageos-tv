package com.example.led;

/**
 * Pure decision logic for the front-panel display loop: when to redraw,
 * when to poll link state, and how long the loop may sleep.
 *
 * <p>A full redraw re-sends enable, colon, digits and both link icons. It is
 * forced on startup, at every wall-clock minute boundary, and when wall time
 * and the monotonic clock disagree by more than {@link #RESUME_JUMP_MS}.
 *
 * <p>Suspend detection: {@link System#nanoTime()} on Android is CLOCK_MONOTONIC,
 * which stops while the system is suspended, while
 * {@link System#currentTimeMillis()} keeps advancing. A wall-clock delta that is
 * much larger than the monotonic delta therefore means suspend/resume (or a
 * manual/NTP clock step forward); a much smaller one means a backward clock step.
 * Both cases are treated identically because both invalidate what the panel
 * currently shows. Limits: a jump smaller than the threshold is missed (the
 * minute-boundary redraw still corrects the digits), the mechanism cannot tell
 * a suspend from a clock step, and it needs no Android-only API, so it stays
 * inside the Java 8 / D8 toolchain and is testable on the host.
 *
 * <p>Minute boundaries are computed from the UTC epoch. Every time-zone offset
 * in current use is a whole number of minutes, so a UTC minute start is also a
 * local minute start; no preference read is needed here. The next boundary is
 * always derived from the current wall time, never by replaying a counter.
 */
final class DisplayScheduler {
    static final long CARRIER_POLL_MS = 5000;
    static final long RESUME_JUMP_MS = 2000;
    static final long MINUTE_MS = 60000;

    static final class Plan {
        final boolean fullRedraw;
        final boolean pollCarriers;
        final boolean clockJumped;
        final long sleepMs;

        Plan(boolean fullRedraw, boolean pollCarriers, boolean clockJumped, long sleepMs) {
            this.fullRedraw = fullRedraw;
            this.pollCarriers = pollCarriers;
            this.clockJumped = clockJumped;
            this.sleepMs = sleepMs;
        }
    }

    private boolean started;
    private long lastWallMs;
    private long lastMonoMs;
    private long lastMinuteStartMs;
    private long nextCarrierPollMonoMs;

    static long minuteStart(long wallMs) {
        return Math.floorDiv(wallMs, MINUTE_MS) * MINUTE_MS;
    }

    /** True when the panel digits must be re-sent, even if the text is unchanged. */
    static boolean redrawDigits(Plan plan, String digits, String shownDigits,
            ClockPreferences.Snapshot snapshot, ClockPreferences.Snapshot shownSnapshot) {
        return plan.fullRedraw
                || !digits.equals(shownDigits)
                || !snapshot.equals(shownSnapshot);
    }

    /** Reapply both icons on every digit write: stock JNI may clear them. */
    static boolean writeIcon(boolean redrawDigits, boolean state, boolean shown) {
        return redrawDigits || state != shown;
    }

    /**
     * Advances the schedule. Both clocks are milliseconds; the carrier cadence
     * uses the monotonic value and does not drift with wall-clock adjustments.
     */
    Plan plan(long wallMs, long monoMs) {
        boolean fullRedraw = false;
        boolean pollCarriers = false;
        boolean clockJumped = false;

        if (!started) {
            started = true;
            fullRedraw = true;
            pollCarriers = true;
        } else {
            long wallDelta = wallMs - lastWallMs;
            long monoDelta = monoMs - lastMonoMs;
            long skew = wallDelta - monoDelta;
            if (skew > RESUME_JUMP_MS || skew < -RESUME_JUMP_MS) {
                clockJumped = true;
                fullRedraw = true;
                pollCarriers = true;
            }
        }

        long minuteStart = minuteStart(wallMs);
        if (minuteStart != lastMinuteStartMs) {
            lastMinuteStartMs = minuteStart;
            fullRedraw = true;
            // Re-read carrier files so both icons are reapplied from current state.
            pollCarriers = true;
        }

        if (nextCarrierPollMonoMs == 0 || monoMs - nextCarrierPollMonoMs >= 0) {
            pollCarriers = true;
            if (nextCarrierPollMonoMs == 0) {
                nextCarrierPollMonoMs = monoMs + CARRIER_POLL_MS;
            } else {
                nextCarrierPollMonoMs += CARRIER_POLL_MS;
                if (nextCarrierPollMonoMs - monoMs <= 0) {
                    // Fell behind by a whole interval: restart the cadence instead
                    // of polling repeatedly to catch up.
                    nextCarrierPollMonoMs = monoMs + CARRIER_POLL_MS;
                }
            }
        }

        long toMinute = minuteStart + MINUTE_MS - wallMs;
        long toCarrier = nextCarrierPollMonoMs - monoMs;
        long sleepMs = Math.min(toMinute, toCarrier);
        if (sleepMs <= 0) {
            // Defensive: a stalled clock must not turn into a hot spin.
            sleepMs = 1;
        }

        lastWallMs = wallMs;
        lastMonoMs = monoMs;
        return new Plan(fullRedraw, pollCarriers, clockJumped, sleepMs);
    }
}
