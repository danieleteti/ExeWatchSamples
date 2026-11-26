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
