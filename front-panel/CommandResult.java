package com.example.led;

/** The outcome of one external preference query. */
final class CommandResult {
    final boolean ok;
    final String output;

    private CommandResult(boolean ok, String output) {
        this.ok = ok;
        this.output = output;
    }

    static CommandResult success(String output) {
        return new CommandResult(true, output);
    }

    static CommandResult failure() {
        return new CommandResult(false, "");
    }
}
