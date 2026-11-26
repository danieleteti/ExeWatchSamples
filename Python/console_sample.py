"""ExeWatch Python SDK: console sample with the event filter (on_before_send).

Run:
    pip install exewatch-sdk
    set EXEWATCH_API_KEY=ew_win_your_key_here        (Windows)
    export EXEWATCH_API_KEY=ew_lin_your_key_here     (Linux)
    python console_sample.py

The key comes from the environment, never from this source: this repository is
public, and a key typed into a source file is a key that eventually gets committed.
"""
import os
import sys
import time

from exewatch import LogLevel, ew, finalize_exewatch, initialize_exewatch


class ValidationError(Exception):
    """An input error the user already saw on screen ("Item code not found"):
    the application raises it to show a message, it is not a bug."""


# ---------------------------------------------------------------------------
# EVENT FILTER (on_before_send), OPTIONAL. Decide what each event becomes.
#
# The SDK calls it for every event just before it is queued: logs and timings.
# Return False to discard the event; change event.level, event.message or
# event.tag to send it differently; remove keys from event.extra_data. Any
# other return value, None included, keeps the event.
#
# It runs on the thread that logs, before the minimum level and sampling, so
# keep it quick and thread-safe: no UI, no I/O. A discarded event is not sent
# and does not count against the quota. If it raises, the event is sent as it
# came in.
#
# Prefer discarding to rewriting. Every change (level, message, tag, data)
# moves the event away from what your code actually wrote, and that makes it
# harder for an AI agent, through ExeWatch MCP, to trace the event back to the
# line that produced it and to automate the fix. Change an event only when you
# have a clear reason, as rule 4 does.
# ---------------------------------------------------------------------------
def before_send(event):
    # 1. Timings pass through unchanged: the rules below are meant for logs.
    if event.kind == "timing":
        return True

    # 2. A tag whose events you do not want at all: discard them.
    if event.tag == "noise":
        return False

    # 3. Platform noise: a client that closed the connection is not a bug.
    if isinstance(event.exception, (BrokenPipeError, ConnectionResetError)):
        return False

    # 4. The only change: an input error the user already saw on screen is not
    #    a bug. Keep it, as a warning, so it stops counting as an error in
    #    alerts and health.
    if isinstance(event.exception, ValidationError):
        event.level = LogLevel.WARNING

    # 5. A value that must never leave the machine: remove the key.
    event.extra_data.pop("card_number", None)
    return True


def main():
    api_key = os.environ.get("EXEWATCH_API_KEY", "")
    if not api_key:
        print("Set the EXEWATCH_API_KEY environment variable to your API key")
        print("(from the API Keys page of your application on https://exewatch.com).")
        return 1

    initialize_exewatch(
        api_key,
        "SampleCustomer",
        app_version="1.0.0",
        on_before_send=before_send,
    )
    print("ExeWatch initialized.")

    ew.info("Console sample started", "startup")

    # A timing: before_send lets it through unchanged (rule 1).
    ew.start_timing("load_config", "startup")
    time.sleep(0.05)
    ew.end_timing("load_config")

    # One event for each rule of before_send.
    # An input error the user already saw: sent as a Warning (rule 4).
    try:
        raise ValidationError("Item code not found")
    except ValidationError as e:
        ew.error_with_exception(e, "input")

    # A tag the app does not want at all: discarded, nothing is sent (rule 2).
    ew.warning("Cache miss on a cold start", "noise")

    # A client that went away mid-response: discarded, it is not a bug (rule 3).
    try:
        raise ConnectionResetError("Client closed the connection")
    except ConnectionResetError as e:
        ew.error_with_exception(e, "http")

    # A value that must not leave the machine: sent without card_number (rule 5).
    ew.info("Payment accepted", "payments", order_id="1042", card_number="0000 0000 0000 0000")

    print("Event filter: validation error sent as warning, 'noise' and the closed "
          "connection discarded, card_number removed.")

    # Send everything before the process ends (it is also done at exit).
    left = ew.wait_for_sending(15)
    finalize_exewatch()
    print("Done." if left == 0 else "Done, {} event(s) will be sent at the next start.".format(left))
    return 0


if __name__ == "__main__":
    sys.exit(main())
