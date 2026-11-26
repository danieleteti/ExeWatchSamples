# ExeWatch — C++Builder VCL Sample

A Windows desktop application, written in C++Builder, that demonstrates logging, timing, and exception capture using the **native** ExeWatch SDK. It is the C++ twin of the [Delphi VCL sample](../DelphiVCL/): same form, same buttons, same features.

The SDK is a set of Delphi units. A C++Builder project compiles them itself and the compiler generates their C++ headers (`ExeWatchSDKv1.hpp`), so there is no DLL to ship. (If you prefer the DLL, see [CPPBuilderWithDLLSDK](../CPPBuilderWithDLLSDK/).)

## Requirements

- Embarcadero C++Builder 12 or 13 (RAD Studio)

## Step-by-step

**Step 1** — Open `EWCppBuilderVCL.cbproj` in C++Builder.

**Step 2** — Copy `.env.example` to `bin\.env` and put your own API key in it (from [exewatch.com](https://exewatch.com)):

```
exewatch.api.key=ew_win_your_key_here
```

The key deliberately does not live in the source. `bin\` is gitignored, so a key put there cannot reach a commit, and this repository is public.

**Step 3** — Build and run (F9). Win32 and Win64 are set up. Win32 builds with the clang compiler by default; the classic (bcc32) compiler builds it too. Win64 links the runtime statically.

**Step 4** — Click the buttons to try each feature:

- **Logging** — sends one log at each severity level (Debug, Info, Warning, Error, Fatal)
- **Timing** — measures a simulated operation (100 – 1600 ms) and reports its duration
- **Breadcrumbs + Error** — adds a trail of breadcrumbs, then triggers an exception so you can see the context in the dashboard
- **User Identity** — associates a user (id, email, name) with all subsequent events
- **Tags** — attaches key-value metadata to events
- **Metrics** — increments counters and records a gauge value; two periodic gauges (memory, free disk) report on their own every 30 seconds
- **Thread safety** — eight threads time the same operation at once
- **Nested trace** — a profiler-style tree of nested timings
- **Event filter (OnBeforeSend)**: an input error thrown as `EValidationError` reaches the dashboard as a Warning (the message box still appears), a warning tagged `noise` is discarded, and a `card_number` pair is removed from the extra data before sending

**Step 5** — Open the ExeWatch dashboard to see your logs, timings, and exceptions appear in real time.

## How it works

The project uses three SDK files, taken from `..\DelphiCommons` (the folder every Delphi sample shares):

| File | Role |
|------|------|
| `ExeWatchSDKv1.pas` | Core SDK — logging, buffering, disk persistence, background shipping to ExeWatch |
| `ExeWatchSDKv1.VCL.pas` | VCL hook — captures the GUI exceptions the standard handler misses; it installs itself, you write nothing |
| `MainFormU.cpp` | Sample form — demonstrates the SDK API |

They are listed in the `.cbproj` as Delphi units, and `..\DelphiCommons` is in the include path for the generated headers. After `InitializeExeWatch`, `EW()` is the shortcut for every operation:

```cpp
#include "ExeWatchSDKv1.hpp"

InitializeExeWatch(ApiKey, "SampleCustomer");

// Logging
EW()->Debug("Loading configuration");
EW()->Info("User logged in", "auth");
EW()->Error("Payment failed", "billing");

// Breadcrumbs (context trail before errors)
EW()->AddBreadcrumb("User clicked Save");

// Timing, with a failure reported as such
EW()->StartTiming("load_report");
try
{
	LoadReport();
	EW()->EndTiming("load_report");
}
catch (Exception &E)
{
	EW()->EndTiming("load_report", NULL, false);
	throw;
}

// User identity, tags, metrics
EW()->SetUser("user-123", "john@example.com", "John Doe");
EW()->SetTag("environment", "production");
EW()->IncrementCounter("page_views");
EW()->RecordGauge("active_sessions", 42);
```

## C++ notes

- A floating-point argument to the format overloads needs a cast: `EW()->Info("%d / %.2f", ARRAYOFCONST((n, (Extended)x)))`.
- Pass `L"..."` or a `String` for text that is not ASCII; a narrow `"..."` goes through the ANSI code page.
- A `TJSONObject` handed to the SDK as extra data belongs to the SDK from then on; do not delete it.
- A periodic gauge is an object implementing the `TGaugeCallback` interface (`TCppInterfacedObject<TGaugeCallback>`), and `OnError` / `OnLogsSent` are `__closure` members — see `MainFormU.cpp`.
- An exception raised with a C++ `throw` reaches ExeWatch with its message, class, breadcrumbs, user and tags, but **without a stack trace** yet. Exceptions raised by the Delphi/RTL code have one.

Logs are persisted to disk before being sent, so nothing is lost even if the app crashes.

## Event filter (OnBeforeSend) and Disabled

`TExeWatchConfig::OnBeforeSend` is called for every event just before it is queued: logs written by hand, exceptions caught by the VCL hook, and timings. In C++ it is an object implementing the `TEWBeforeSendCallback` interface, like the periodic gauges: a `TCppInterfacedObject<TEWBeforeSendCallback>` with an `Invoke` method. The sample implements it in `TBeforeSend` (`MainFormU.cpp`) and sets it in `FormCreate`:

```cpp
class TBeforeSend : public TCppInterfacedObject<TEWBeforeSendCallback>
{
public:
	void __fastcall Invoke(TEWEvent *AEvent, bool &AAccept)
	{
		if (AEvent->Kind == ekTiming)
			return;
		if (AEvent->Tag == "noise")
		{
			AAccept = false;
			return;
		}
		if (dynamic_cast<EValidationError*>(AEvent->ExceptionObject) != NULL)
			AEvent->Level = llWarning;
		delete AEvent->ExtraData->RemovePair("card_number");
	}
};

TExeWatchConfig Config = TExeWatchConfig::Create(ApiKey, "SampleCustomer");
Config.Disabled = Disabled;
_di_TEWBeforeSendCallback Filter = new TBeforeSend();
Config.OnBeforeSend = Filter;
InitializeExeWatch(Config);
```

Use the filter mainly to **not send** what you do not need: a discarded event costs nothing and does not count against the quota. Change an event only with a clear reason: every change moves it away from what your code wrote, which makes it harder for an AI agent working through ExeWatch MCP to trace it back to the source and automate the fix. The callback runs on the thread that logs, before the minimum level and sampling: keep it quick, with no UI and no I/O.

**Disabled.** Put `exewatch.disabled=true` in `bin\.env` (the key can then be left out) and run the sample: every `EW()` call works and does nothing, no thread starts, no file is written and nothing is sent. In your own application set `Config.Disabled = true` in the builds that must not report, for example under `_DEBUG`.
