package com.example.led;

import java.io.BufferedReader;
import java.io.File;
import java.io.IOException;
import java.io.InputStreamReader;
import java.util.concurrent.TimeUnit;

/**
 * Runs the stock getprop/settings queries with a hard timeout, stderr sent to
 * /dev/null and a non-zero exit reported as failure. Only the first output
 * line is used; these commands return a single short line.
 */
final class ProcessCommandRunner implements CommandRunner {
    static final long DEFAULT_TIMEOUT_MS = 3000;

    private final long timeoutMs;

    ProcessCommandRunner() {
        this(DEFAULT_TIMEOUT_MS);
    }

    ProcessCommandRunner(long timeoutMs) {
        this.timeoutMs = timeoutMs;
    }

    @Override
    public CommandResult run(String... command) {
        Process process = null;
        try {
            process = new ProcessBuilder(command)
                    .redirectError(ProcessBuilder.Redirect.to(new File("/dev/null")))
                    .start();
            if (!process.waitFor(timeoutMs, TimeUnit.MILLISECONDS)) {
                return CommandResult.failure();
            }
            if (process.exitValue() != 0) {
                return CommandResult.failure();
            }
            try (BufferedReader reader = new BufferedReader(
                    new InputStreamReader(process.getInputStream()))) {
                String line = reader.readLine();
                if (line == null) {
                    return CommandResult.failure();
                }
                return CommandResult.success(line.trim());
            }
        } catch (IOException e) {
            return CommandResult.failure();
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            return CommandResult.failure();
        } finally {
            if (process != null && process.isAlive()) {
                process.destroyForcibly();
            }
        }
    }
}
