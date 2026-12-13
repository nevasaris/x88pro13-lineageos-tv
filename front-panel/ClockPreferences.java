package com.example.led;

import java.time.DateTimeException;
import java.time.Instant;
import java.time.ZoneId;
import java.time.ZonedDateTime;
import java.time.chrono.IsoChronology;
import java.time.format.DateTimeFormatter;
import java.time.format.DateTimeFormatterBuilder;
import java.time.format.FormatStyle;
import java.util.Locale;
import java.util.concurrent.TimeUnit;

/**
 * Cached clock preferences (time zone and 12/24-hour mode), refreshed by one
 * background worker.
 *
 * <p>The display loop never runs a subprocess. The worker reads the
 * preferences immediately at startup and then about once a minute; a slow or
 * hung query only delays the next refresh and never stalls the display.
 *
 * <p>The time zone and the 12/24-hour decision are cached independently. A
 * failed query (timeout, non-zero exit, interrupted process) preserves the
 * last good value for that setting, while a successful query that returns
 * "null" for {@code time_12_24} is a real answer meaning "use the locale
 * default". Any other value is treated as a failed read.
 */
final class ClockPreferences {
    static final long REFRESH_INTERVAL_MS = 60000;

    private static final String GETPROP = "/system/bin/getprop";
    private static final String SETTINGS = "/system/bin/settings";
    private static final DateTimeFormatter CLOCK_24 =
            DateTimeFormatter.ofPattern("HHmm", Locale.ROOT);
    private static final DateTimeFormatter CLOCK_12 =
            DateTimeFormatter.ofPattern("hhmm", Locale.ROOT);

    /** Immutable published preferences. Formatting uses the current wall time. */
    static final class Snapshot {
        final ZoneId zone;
        final boolean use24;

        Snapshot(ZoneId zone, boolean use24) {
            this.zone = zone;
            this.use24 = use24;
        }

        String digits(long wallMs) {
            ZonedDateTime now = Instant.ofEpochMilli(wallMs).atZone(zone);
            return now.format(use24 ? CLOCK_24 : CLOCK_12);
        }

        @Override
        public boolean equals(Object other) {
            if (this == other) {
                return true;
            }
            if (!(other instanceof Snapshot)) {
                return false;
            }
            Snapshot that = (Snapshot) other;
            return use24 == that.use24 && zone.equals(that.zone);
        }

        @Override
        public int hashCode() {
            return 31 * zone.hashCode() + (use24 ? 1 : 0);
        }
    }

    private final CommandRunner runner;
    private final Object lock = new Object();
    private volatile Snapshot snapshot;
    private ZoneId zone;
    private boolean use24;
    private boolean refreshRequested;
    private volatile boolean firstAttemptDone;
    private Thread worker;

    ClockPreferences(CommandRunner runner) {
        this.runner = runner;
        this.zone = ZoneId.systemDefault();
        this.use24 = use24FromLocale(Locale.getDefault());
        this.snapshot = new Snapshot(zone, use24);
    }

    Snapshot snapshot() {
        return snapshot;
    }

    /** False until the worker has finished its first read attempt. */
    boolean firstAttemptDone() {
        return firstAttemptDone;
    }

    /** Starts the single preference worker. Safe to call more than once. */
    void start() {
        synchronized (lock) {
            if (worker != null) {
                return;
            }
            worker = new Thread(this::refreshLoop, "x88-front-panel-prefs");
            worker.setDaemon(true);
            worker.start();
        }
    }

    /** Asks the worker for an early refresh, e.g. after a resume or clock jump. */
    void refreshNow() {
        synchronized (lock) {
            refreshRequested = true;
            lock.notifyAll();
        }
    }

    /**
     * Performs one blocking read and publishes a new snapshot. Only the worker
     * calls this in production; tests call it directly to exercise failures.
     */
    Snapshot refresh() {
        ZoneId nextZone = zone;
        CommandResult timezone = runner.run(GETPROP, "persist.sys.timezone");
        if (timezone.ok && !timezone.output.isEmpty()) {
            try {
                nextZone = ZoneId.of(timezone.output);
            } catch (DateTimeException ignored) {
                // Keep the last good zone (or the startup default).
            }
        }

        boolean nextUse24 = use24;
        CommandResult mode = runner.run(SETTINGS, "get", "system", "time_12_24");
        if (mode.ok) {
            if ("24".equals(mode.output)) {
                nextUse24 = true;
            } else if ("12".equals(mode.output)) {
                nextUse24 = false;
            } else if ("null".equals(mode.output)) {
                Boolean localeDefault = use24FromLocaleProperties();
                if (localeDefault != null) {
                    nextUse24 = localeDefault;
                }
            }
            // Unknown output: treat as a failed read and keep the last good value.
        }

        Snapshot next;
        synchronized (lock) {
            zone = nextZone;
            use24 = nextUse24;
            next = new Snapshot(nextZone, nextUse24);
            snapshot = next;
        }
        return next;
    }

    private void refreshLoop() {
        long intervalNanos = TimeUnit.MILLISECONDS.toNanos(REFRESH_INTERVAL_MS);
        long nextRefresh = System.nanoTime();
        while (true) {
            boolean kick;
            synchronized (lock) {
                kick = refreshRequested;
                refreshRequested = false;
            }
            long now = System.nanoTime();
            if (kick || now - nextRefresh >= 0) {
                nextRefresh = now + intervalNanos;
                try {
                    refresh();
                } catch (RuntimeException ignored) {
                    // Keep the previous snapshot; the display stays on last good values.
                } finally {
                    firstAttemptDone = true;
                }
                if (System.nanoTime() - nextRefresh >= 0) {
                    // A refresh that ran longer than the interval must not queue up
                    // back-to-back refreshes.
                    nextRefresh = System.nanoTime() + intervalNanos;
                }
            }
            long waitMs = TimeUnit.NANOSECONDS.toMillis(nextRefresh - System.nanoTime());
            if (waitMs <= 0) {
                continue;
            }
            synchronized (lock) {
                if (refreshRequested) {
                    continue;
                }
                try {
                    lock.wait(waitMs);
                } catch (InterruptedException e) {
                    return;
                }
            }
        }
    }

    /** @return the locale default, or null when a required property read failed. */
    private Boolean use24FromLocaleProperties() {
        CommandResult locale = runner.run(GETPROP, "persist.sys.locale");
        if (!locale.ok) {
            return null;
        }
        if (locale.output.isEmpty()) {
            locale = runner.run(GETPROP, "ro.product.locale");
            if (!locale.ok) {
                return null;
            }
        }
        Locale parsed = locale.output.isEmpty()
                ? Locale.getDefault()
                : Locale.forLanguageTag(locale.output.replace('_', '-'));
        return use24FromLocale(parsed);
    }

    private static boolean use24FromLocale(Locale locale) {
        try {
            String pattern = DateTimeFormatterBuilder.getLocalizedDateTimePattern(
                    null, FormatStyle.SHORT, IsoChronology.INSTANCE, locale);
            return pattern.contains("H") || pattern.contains("k");
        } catch (IllegalArgumentException e) {
            return false;
        }
    }
}
