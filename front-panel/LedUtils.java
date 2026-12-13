package com.example.led;

import java.io.BufferedReader;
import java.io.FileReader;
import java.io.IOException;

/**
 * Front-panel clock service.
 *
 * <p>The class name, native method names, the pinned stock libled.so and
 * x88-front-panel.rc are unchanged. The display loop below only talks to the
 * panel over JNI. Time-zone and 12/24-hour reads happen on one background
 * worker ({@link ClockPreferences}), so a slow or hung preference query cannot
 * stall the clock, and refreshes cannot overlap.
 *
 * <p>The panel digits follow the current wall time and are re-sent at every
 * minute boundary. The Wi-Fi and LAN icons are polled about every five seconds
 * and written only when their state changes, except on startup, minute rollover
 * and resume/clock-jump, where both icons are reapplied even if unchanged.
 * See {@link DisplayScheduler} for the suspend/resume detection mechanism and
 * its limits.
 */
public final class LedUtils {
    private native int device_open();
    private native int device_close();
    private native int LED_Enable();
    private native int LED_Colon_Display();
    private native int LedShowString(String value);
    private native int LED_Lan_Off();
    private native int LED_Lan_Display();
    private native int LED_Wifi_Off();
    private native int LED_Wifi_Fine_Display();

    private static boolean carrier(String iface) {
        try (BufferedReader r = new BufferedReader(new FileReader("/sys/class/net/" + iface + "/carrier"))) {
            return "1".equals(r.readLine());
        } catch (IOException e) {
            return false;
        }
    }

    private static void check(String call, int result) {
        if (result < 0) throw new IllegalStateException(call + " failed: " + result);
    }

    private void run() throws IOException, InterruptedException {
        check("device_open", device_open());
        try {
            ClockPreferences preferences = new ClockPreferences(new ProcessCommandRunner());
            preferences.start();
            DisplayScheduler scheduler = new DisplayScheduler();

            String shownDigits = "";
            boolean shownWifi = false;
            boolean shownLan = false;
            ClockPreferences.Snapshot shownPreferences = null;

            while (true) {
                long wallMs = System.currentTimeMillis();
                long monoMs = System.nanoTime() / 1000000L;
                ClockPreferences.Snapshot snapshot = preferences.snapshot();
                DisplayScheduler.Plan plan = scheduler.plan(wallMs, monoMs);

                boolean wifi = shownWifi;
                boolean lan = shownLan;
                if (plan.pollCarriers) {
                    wifi = carrier("wlan0");
                    lan = carrier("eth0");
                }

                String digits = snapshot.digits(wallMs);
                boolean redraw = DisplayScheduler.redrawDigits(plan, digits, shownDigits, snapshot, shownPreferences);
                if (redraw) {
                    check("LED_Enable", LED_Enable());
                    check("LED_Colon_Display", LED_Colon_Display());
                    check("LedShowString", LedShowString(digits));
                }
                if (DisplayScheduler.writeIcon(redraw, wifi, shownWifi)) {
                    check("Wi-Fi indicator", wifi ? LED_Wifi_Fine_Display() : LED_Wifi_Off());
                }
                if (DisplayScheduler.writeIcon(redraw, lan, shownLan)) {
                    check("LAN indicator", lan ? LED_Lan_Display() : LED_Lan_Off());
                }
                shownDigits = digits;
                shownWifi = wifi;
                shownLan = lan;
                shownPreferences = snapshot;

                if (plan.clockJumped) {
                    // Preferences may have changed while suspended or stepped.
                    preferences.refreshNow();
                }

                long busyMs = System.nanoTime() / 1000000L - monoMs;
                long sleepMs = plan.sleepMs - busyMs;
                if (!preferences.firstAttemptDone() && sleepMs > 250) {
                    // Converge on the first real preference read quickly, without
                    // blocking the first draw on it.
                    sleepMs = 250;
                }
                if (sleepMs < 1) sleepMs = 1;
                Thread.sleep(sleepMs);
            }
        } finally {
            device_close();
        }
    }

    public static void main(String[] args) throws Exception {
        if (args.length != 1) throw new IllegalArgumentException("Expected stock libled.so path");
        System.load(args[0]);
        new LedUtils().run();
    }
}
