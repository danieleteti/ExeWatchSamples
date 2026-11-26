# ExeWatch Python Console Sample

A console script that sends a few logs and a timing to ExeWatch, with an event filter (`on_before_send`) that decides what each event becomes before it is queued.

## Requirements

- Python 3.7 or later
- The SDK from PyPI: `pip install exewatch-sdk`
- An ExeWatch account (the Hobby plan is free) and the API key of an application, from its *API Keys* page

## Run it

```
pip install exewatch-sdk
set EXEWATCH_API_KEY=ew_win_your_key_here        (Windows)
export EXEWATCH_API_KEY=ew_lin_your_key_here     (Linux)
python console_sample.py
```

The key comes from the environment, never from the source: this repository is public.

## Event filter (on_before_send)

`before_send` in `console_sample.py` is called for every event just before it is queued, logs and timings:

```python
def before_send(event):
    if event.kind == "timing":
        return True                                   # timings pass through unchanged
    if event.tag == "noise":
        return False                                  # a tag you do not want at all
    if isinstance(event.exception, (BrokenPipeError, ConnectionResetError)):
        return False                                  # a client that went away is not a bug
    if isinstance(event.exception, ValidationError):
        event.level = LogLevel.WARNING                # the only change: an input error the user saw
    event.extra_data.pop("card_number", None)         # a value that must not leave the machine
    return True

initialize_exewatch(api_key, "SampleCustomer", app_version="1.0.0", on_before_send=before_send)
```

The script then writes one event per rule. In the dashboard you find:

- `Item code not found` (a `ValidationError`) as a **Warning**;
- no event with tag `noise` and no `ConnectionResetError`;
- `Payment accepted` with `order_id` but without `card_number`.

Use the filter mainly to **not send** what you do not need: a discarded event costs nothing and does not count against the quota. Change an event only with a clear reason: every change moves it away from what your code wrote, which makes it harder for an AI agent working through ExeWatch MCP to trace it back to the source and automate the fix. The callback runs on the thread that logs, before the minimum level and sampling: keep it quick, with no UI and no I/O. If it raises, the event is sent as it came in.

The full SDK reference is on the [PyPI page](https://pypi.org/project/exewatch-sdk/).
