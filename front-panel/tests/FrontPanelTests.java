package com.example.led;

import java.time.Instant;
import java.time.ZoneId;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/**
 * Host-side tests for the front-panel preference and scheduling logic. These
 * never load the stock JNI library and never touch the panel.
 *
 * <p>Run with {@code front-panel/run-tests.sh}.
 */
public final class FrontPanelTests {
    private static final String TZ = "/system/bin/getprop persist.sys.timezone";
    private static final String MODE = "/system/bin/settings get system time_12_24";
    private static final String LOCALE = "/system/bin/getprop persist.sys.locale";
    private static final String PRODUCT_LOCALE = "/system/bin/getprop ro.product.locale";

    private static int passed;

    public static void main(String[] args) throws Exception {
        run("explicit 12/24 values", FrontPanelTests::testExplicitMode);
        run("null mode falls back to locale", FrontPanelTests::testNullModeUsesLocale);
        run("failed reads preserve last good values independently",
                FrontPanelTests::testFailuresKeepLastGood);
        run("null mode is kept when locale reads fail",
                FrontPanelTests::testNullModeLocaleFailure);
        run("invalid or empty time zone keeps the last good zone",
                FrontPanelTests::testZoneFallback);
        run("digits use current wall time and both formats",
                FrontPanelTests::testDigits);
        run("startup forces a full redraw and a carrier poll",
                FrontPanelTests::testStartupPlan);
        run("carrier polling follows a monotonic cadence",
                FrontPanelTests::testCarrierCadence);
        run("an early redraw does not delay a scheduled carrier poll",
                FrontPanelTests::testEarlyCarrierPoll);
        run("minute rollover forces a redraw even with unchanged digits",
                FrontPanelTests::testMinuteRollover);
        run("resume and wall-clock jumps force a redraw",
                FrontPanelTests::testResumeAndJump);
        run("icons are written only when changed, except on a full redraw",
                FrontPanelTests::testIconWrites);
        run("command runner discards stderr, trims and times out",
                FrontPanelTests::testProcessRunner);
        run("preference worker does not overlap and starts once",
                FrontPanelTests::testSingleWorker);

        System.out.println();
        if (passed == 0) {
            throw new AssertionError("no tests ran");
        }
        System.out.println("PASS " + passed + " front-panel host checks");
    }

    private interface Test {
        void run() throws Exception;
    }

    private static void run(String name, Test test) throws Exception {
        try {
            test.run();
            passed++;
            System.out.println("PASS " + name);
        } catch (Throwable t) {
            System.out.println("FAIL " + name);
            t.printStackTrace(System.out);
            System.exit(1);
        }
    }

    private static void check(boolean condition, String message) {
        if (!condition) {
            throw new AssertionError(message);
        }
    }

    private static final class FakeRunner implements CommandRunner {
        final Map<String, CommandResult> results = new HashMap<>();
        final List<String> calls = new ArrayList<>();

        void set(CommandResult result, String... command) {
            results.put(String.join(" ", command), result);
        }

        @Override
        public CommandResult run(String... command) {
            String key = String.join(" ", command);
            calls.add(key);
            CommandResult result = results.get(key);
            return result == null ? CommandResult.failure() : result;
        }
    }

    private static void testExplicitMode() {
        FakeRunner runner = new FakeRunner();
        runner.set(CommandResult.success("Asia/Kolkata"), TZ);
        runner.set(CommandResult.success("24"), MODE);
        ClockPreferences prefs = new ClockPreferences(runner);

        ClockPreferences.Snapshot snapshot = prefs.refresh();
        check(snapshot.use24, "24 should select 24-hour format");
        check(snapshot.zone.equals(ZoneId.of("Asia/Kolkata")), "zone should be parsed");

        runner.set(CommandResult.success("12"), MODE);
        snapshot = prefs.refresh();
        check(!snapshot.use24, "12 should select 12-hour format");
        check(snapshot.zone.equals(ZoneId.of("Asia/Kolkata")), "zone should be unchanged");
        check(!runner.calls.contains(LOCALE), "explicit mode must not read locale properties");
    }

    private static void testNullModeUsesLocale() {
        FakeRunner runner = new FakeRunner();
        runner.set(CommandResult.success("UTC"), TZ);
        runner.set(CommandResult.success("null"), MODE);
        runner.set(CommandResult.success(""), LOCALE);
        runner.set(CommandResult.success("de-DE"), PRODUCT_LOCALE);
        ClockPreferences prefs = new ClockPreferences(runner);

        ClockPreferences.Snapshot snapshot = prefs.refresh();
        check(snapshot.use24, "German locale uses a 24-hour pattern");
        check(runner.calls.contains(LOCALE), "null mode should consult persist.sys.locale");

        runner.set(CommandResult.success("en-US"), PRODUCT_LOCALE);
        snapshot = prefs.refresh();
        check(!snapshot.use24, "en-US uses a 12-hour pattern");

        runner.set(CommandResult.success("en-GB"), LOCALE);
        snapshot = prefs.refresh();
        check(snapshot.use24, "en-GB uses a 24-hour pattern");
    }

    private static void testFailuresKeepLastGood() {
        FakeRunner runner = new FakeRunner();
        runner.set(CommandResult.success("UTC"), TZ);
        runner.set(CommandResult.success("24"), MODE);
        ClockPreferences prefs = new ClockPreferences(runner);
        ClockPreferences.Snapshot good = prefs.refresh();
        check(good.use24, "initial 24-hour mode");

        // Timezone read fails while 12/24 succeeds: only the mode changes.
        runner.set(CommandResult.failure(), TZ);
        runner.set(CommandResult.success("12"), MODE);
        ClockPreferences.Snapshot snapshot = prefs.refresh();
        check(!snapshot.use24, "mode updates despite timezone failure");
        check(snapshot.zone.equals(ZoneId.of("UTC")), "timezone keeps last good value");

        // Mode read fails while timezone succeeds: only the zone changes.
        runner.set(CommandResult.success("Asia/Tokyo"), TZ);
        runner.set(CommandResult.failure(), MODE);
        snapshot = prefs.refresh();
        check(snapshot.zone.equals(ZoneId.of("Asia/Tokyo")), "zone updates");
        check(!snapshot.use24, "mode keeps last good value");

        // Unrecognised mode output is a failed read, not a value.
        runner.set(CommandResult.success("sometimes"), MODE);
        ClockPreferences.Snapshot before = prefs.snapshot();
        snapshot = prefs.refresh();
        check(snapshot.equals(before), "unknown mode output leaves snapshot unchanged");

        // Both reads fail: nothing changes.
        runner.set(CommandResult.failure(), TZ);
        snapshot = prefs.refresh();
        check(snapshot.equals(before), "both failures leave snapshot unchanged");
    }

    private static void testNullModeLocaleFailure() {
        FakeRunner runner = new FakeRunner();
        runner.set(CommandResult.success("UTC"), TZ);
        runner.set(CommandResult.success("24"), MODE);
        ClockPreferences prefs = new ClockPreferences(runner);
        check(prefs.refresh().use24, "initial 24-hour mode");

        runner.set(CommandResult.success("null"), MODE);
        runner.set(CommandResult.failure(), LOCALE);
        check(prefs.refresh().use24, "failed persist.sys.locale keeps last good mode");

        runner.set(CommandResult.success(""), LOCALE);
        runner.set(CommandResult.failure(), PRODUCT_LOCALE);
        check(prefs.refresh().use24, "failed ro.product.locale keeps last good mode");
    }

    private static void testZoneFallback() {
        FakeRunner runner = new FakeRunner();
        runner.set(CommandResult.success("24"), MODE);
        ClockPreferences prefs = new ClockPreferences(runner);

        check(prefs.refresh().zone.equals(ZoneId.systemDefault()), "startup default");
        ZoneId good = ZoneId.of("Asia/Tokyo");
        runner.set(CommandResult.success(good.getId()), TZ);
        check(prefs.refresh().zone.equals(good), "valid zone is cached");
        runner.set(CommandResult.success("Not/AZone"), TZ);
        check(prefs.refresh().zone.equals(good), "invalid zone keeps last good value");
        runner.set(CommandResult.success(""), TZ);
        check(prefs.refresh().zone.equals(good), "empty zone keeps last good value");
    }

    private static void testDigits() {
        ClockPreferences.Snapshot utc24 = new ClockPreferences.Snapshot(ZoneId.of("UTC"), true);
        ClockPreferences.Snapshot utc12 = new ClockPreferences.Snapshot(ZoneId.of("UTC"), false);
        ClockPreferences.Snapshot kolkata24 =
                new ClockPreferences.Snapshot(ZoneId.of("Asia/Kolkata"), true);

        long wall = Instant.parse("2026-01-01T00:30:00Z").toEpochMilli();
        check("0030".equals(utc24.digits(wall)), "24-hour UTC digits: " + utc24.digits(wall));
        check("1230".equals(utc12.digits(wall)), "12-hour UTC digits: " + utc12.digits(wall));
        check("0600".equals(kolkata24.digits(wall)),
                "zone offset digits: " + kolkata24.digits(wall));

        long lastMs = Instant.parse("2026-01-01T23:59:59.999Z").toEpochMilli();
        check("2359".equals(utc24.digits(lastMs)), "last millisecond of the minute");
        check("0000".equals(utc24.digits(lastMs + 1)), "first millisecond of the next minute");
    }

    private static void testStartupPlan() {
        DisplayScheduler scheduler = new DisplayScheduler();
        long minute = DisplayScheduler.minuteStart(1_000_000_000L);
        DisplayScheduler.Plan plan = scheduler.plan(minute + 30_000, 123_000);

        check(plan.fullRedraw, "startup must redraw");
        check(plan.pollCarriers, "startup must poll links");
        check(!plan.clockJumped, "startup is not a jump");
        check(plan.sleepMs == DisplayScheduler.CARRIER_POLL_MS,
                "startup sleep should be bounded by the first carrier poll: " + plan.sleepMs);
    }

    private static void testCarrierCadence() {
        DisplayScheduler scheduler = new DisplayScheduler();
        long minute = DisplayScheduler.minuteStart(2_000_000_000L);
        long wall = minute + 1000;
        long mono = 500_000;

        clock(scheduler.plan(wall, mono), true, true, "startup");

        // Wake 3 ms late: still poll at the same monotonic deadline, no drift.
        wall += 5003;
        mono += 5003;
        DisplayScheduler.Plan plan = scheduler.plan(wall, mono);
        check(plan.pollCarriers && !plan.fullRedraw, "poll at the first deadline");
        check(plan.sleepMs > 0 && plan.sleepMs <= DisplayScheduler.CARRIER_POLL_MS,
                "sleep bounded by the next poll: " + plan.sleepMs);

        // Deadline moved to 5003 + 5000; a wake 7 ms late still polls.
        wall += 5007;
        mono += 5007;
        plan = scheduler.plan(wall, mono);
        check(plan.pollCarriers, "poll at the second deadline");

        // Between deadlines: no poll.
        wall += 2990;
        mono += 2990;
        plan = scheduler.plan(wall, mono);
        check(!plan.pollCarriers, "no poll between deadlines");
        check(!plan.fullRedraw, "no redraw without a minute or jump");

        // A long stall does not produce a burst of catch-up polls.
        wall += 60_000;
        mono += 60_000;
        plan = scheduler.plan(wall, mono);
        check(plan.pollCarriers, "poll after a stall");
        check(plan.sleepMs > 0, "stall still schedules a bounded sleep");
    }

    private static void testMinuteRollover() {
        DisplayScheduler scheduler = new DisplayScheduler();
        long minute = DisplayScheduler.minuteStart(3_000_000_000L);
        long wall = minute + 58_000;
        long mono = 700_000;
        clock(scheduler.plan(wall, mono), true, true, "startup");

        DisplayScheduler.Plan plan = scheduler.plan(wall + 2000, mono + 2000);
        check(plan.fullRedraw, "crossing the minute boundary must redraw");
        check(plan.pollCarriers, "rollover must refresh both icons");
        check(!plan.clockJumped, "monotonic progress is not a jump");

        ClockPreferences.Snapshot snapshot = new ClockPreferences.Snapshot(ZoneId.of("UTC"), true);
        check(DisplayScheduler.redrawDigits(plan, "2359", "2359", snapshot, snapshot),
                "full redraw must re-send unchanged digits");
        check(DisplayScheduler.writeIcon(plan.fullRedraw, true, true),
                "full redraw must reapply an unchanged icon");
    }

    private static void testResumeAndJump() {
        DisplayScheduler scheduler = new DisplayScheduler();
        long minute = DisplayScheduler.minuteStart(4_000_000_000L);
        long wall = minute + 10_000;
        long mono = 900_000;
        clock(scheduler.plan(wall, mono), true, true, "startup");

        // Suspend in the same minute: wall advances 30 s, monotonic only 5 s.
        long nextWall = wall + 30_000;
        long nextMono = mono + 5000;
        DisplayScheduler.Plan plan = scheduler.plan(nextWall, nextMono);
        check(plan.clockJumped, "wall/monotonic skew means resume or clock step");
        check(plan.fullRedraw, "resume must redraw");
        check(plan.pollCarriers, "resume must re-read links");

        ClockPreferences.Snapshot snapshot = new ClockPreferences.Snapshot(ZoneId.of("UTC"), true);
        check(DisplayScheduler.redrawDigits(plan, "1234", "1234", snapshot, snapshot),
                "resume redraw must re-send unchanged digits");

        // Small NTP step is not treated as a resume.
        DisplayScheduler small = new DisplayScheduler();
        small.plan(minute + 20_000, 1000);
        check(!small.plan(minute + 25_000 + 500, 6000).clockJumped, "sub-threshold step ignored");

        // Backward wall-clock step.
        DisplayScheduler backward = new DisplayScheduler();
        backward.plan(minute + 40_000, 2000);
        check(backward.plan(minute + 40_000 - 60_000, 7000).clockJumped,
                "backward clock step is a jump");
    }

    private static void testEarlyCarrierPoll() {
        DisplayScheduler scheduler = new DisplayScheduler();
        long minute = DisplayScheduler.minuteStart(2_000_000_000L);
        scheduler.plan(minute + 59_000, 1_000);
        check(scheduler.plan(minute + 60_000, 2_000).pollCarriers,
                "minute redraw polls links early");
        check(scheduler.plan(minute + 64_000, 6_000).pollCarriers,
                "early redraw must not move next scheduled poll");
    }

    private static void testIconWrites() {
        DisplayScheduler.Plan idle = new DisplayScheduler.Plan(false, false, false, 1000);
        ClockPreferences.Snapshot oldPrefs = new ClockPreferences.Snapshot(ZoneId.of("UTC"), true);
        ClockPreferences.Snapshot newPrefs = new ClockPreferences.Snapshot(ZoneId.of("UTC"), false);
        boolean preferenceRedraw = DisplayScheduler.redrawDigits(idle, "0100", "0100", newPrefs, oldPrefs);
        check(!DisplayScheduler.writeIcon(false, false, false), "unchanged icon is skipped");
        check(DisplayScheduler.writeIcon(false, true, false), "changed icon is written");
        check(DisplayScheduler.writeIcon(preferenceRedraw, false, false), "preference redraw reapplies off icon");
        check(DisplayScheduler.writeIcon(preferenceRedraw, true, true), "preference redraw reapplies on icon");
    }

    private static void testProcessRunner() {
        ProcessCommandRunner runner = new ProcessCommandRunner(300);

        long started = System.nanoTime();
        CommandResult result = runner.run("/bin/sh", "-c", "sleep 30");
        long elapsedMs = (System.nanoTime() - started) / 1_000_000L;
        check(!result.ok, "timeout must be a failed read");
        check(elapsedMs < 5000, "timeout must return promptly: " + elapsedMs + " ms");

        result = runner.run("/bin/sh", "-c", "echo noise >&2; echo 24");
        check(result.ok, "stderr output must not fail the query");
        check("24".equals(result.output), "stdout should survive: " + result.output);

        result = runner.run("/bin/sh", "-c", "exit 3");
        check(!result.ok, "non-zero exit must be a failed read");

        result = runner.run("/bin/sh", "-c", "printf '  spaced  \\n'");
        check(result.ok && "spaced".equals(result.output), "output should be trimmed");
    }

    private static void testSingleWorker() throws Exception {
        final int[] active = {0};
        final int[] maxActive = {0};
        final int[] runs = {0};
        CommandRunner slow = command -> {
            synchronized (active) {
                active[0]++;
                maxActive[0] = Math.max(maxActive[0], active[0]);
            }
            try {
                Thread.sleep(10);
            } catch (InterruptedException e) {
                Thread.currentThread().interrupt();
            } finally {
                synchronized (active) {
                    active[0]--;
                    runs[0]++;
                }
            }
            return CommandResult.failure();
        };

        ClockPreferences prefs = new ClockPreferences(slow);
        prefs.start();
        prefs.start();

        long deadline = System.nanoTime() + 2_000_000_000L;
        while (runs[0] == 0 && System.nanoTime() < deadline) {
            Thread.sleep(5);
        }
        for (int i = 0; i < 5; i++) {
            prefs.refreshNow();
            Thread.sleep(20);
        }
        deadline = System.nanoTime() + 2_000_000_000L;
        while (runs[0] < 2 && System.nanoTime() < deadline) {
            Thread.sleep(5);
        }

        check(runs[0] >= 2, "worker should refresh after a request: " + runs[0]);
        check(prefs.firstAttemptDone(), "worker must mark its first read attempt");
        check(maxActive[0] == 1, "refreshes must not overlap: max " + maxActive[0]);
        check(prefs.snapshot() != null, "a snapshot is always available");
        check(countPreferenceThreads() == 1,
                "start() twice must leave one worker: " + countPreferenceThreads());
    }

    private static int countPreferenceThreads() {
        int count = 0;
        for (Thread thread : Thread.getAllStackTraces().keySet()) {
            if ("x88-front-panel-prefs".equals(thread.getName()) && thread.isAlive()) {
                count++;
            }
        }
        return count;
    }

    private static void clock(DisplayScheduler.Plan plan, boolean fullRedraw,
            boolean pollCarriers, String what) {
        check(plan.fullRedraw == fullRedraw, what + ": full redraw");
        check(plan.pollCarriers == pollCarriers, what + ": poll carriers");
    }
}
