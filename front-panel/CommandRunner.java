package com.example.led;

/**
 * Runs one bounded Android preference query and reports success separately
 * from its output, so a timeout can never be mistaken for an empty value.
 */
interface CommandRunner {
    CommandResult run(String... command);
}
