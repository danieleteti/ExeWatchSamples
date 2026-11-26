# ExeWatch Samples

Official sample projects that show how to integrate [ExeWatch](https://exewatch.com) into your applications.

## What is ExeWatch?

ExeWatch is an application monitoring service for software that runs on your users' machines and on your servers: **Delphi**, **C++Builder**, **.NET / C#**, **JavaScript**, **Python**, and any language that can call a Windows DLL. Your application sends its logs, errors with their stack trace, performance timings and metrics, and you read them in the dashboard without having to reproduce problems on your own machine.

Key capabilities:

- **Logging** with five severity levels (Debug, Info, Warning, Error, Fatal)
- **Automatic exception capture**: unhandled errors are caught and reported
- **Breadcrumb trails**: see what happened before an error
- **Performance timings** with Avg/Min/Max/P95 statistics, and nested traces
- **Hardware information**: CPU, RAM, disks, OS, monitors
- **Multi-customer tracking**: filter logs by customer ID
- **Email and timing alerts** when something goes wrong
- **Event filter** (`OnBeforeSend`): decide, event by event, what is sent and how

For the full documentation, visit **https://exewatch.com/ui/docs**.

## Prerequisites

You need an ExeWatch account to run these samples. **The free Hobby plan requires no credit card** and includes:

- 1 application
- 5,000 events per month
- 7 days of data retention
- 1 alert (email + timing)

Sign up at **https://exewatch.com/ui/register**, create an application in the dashboard and copy its **API key** from the application's *API Keys* page. Each sample says where the key goes (a constant, a `.env` file next to the executable, or a text box). Most samples stop with a message that explains what to do when the key is missing.

## Samples

### Delphi

| Sample | Description | Details |
|--------|-------------|---------|
| [Delphi VCL](DelphiVCL/) | Windows desktop app with buttons for every SDK feature: logging, timing, breadcrumbs, user identity, tags, metrics and automatic VCL exception capture. | [README](DelphiVCL/README.md) |
| [Delphi FMX](DelphiFMX/) | FireMonkey app with the same coverage as the VCL sample. Uses `ExeWatchSDKv1.FMX` for GUI exception capture. Can target Windows, macOS, Linux, iOS and Android. | |
| [Delphi Android](DelphiAndroid/) | FMX app built for **Android**. A narrow scrollable UI that exercises every SDK entry point (logs, exceptions, breadcrumbs, timings, identity, tags, customer id, device info, metrics, background threads, flush) on a phone or emulator. | [README](DelphiAndroid/README.md) |
| [Delphi VCL with runtime packages](DelphiVCLWithPackages/) | A host application that loads its modules with `LoadPackage`. The SDK lives in a shared runtime package, so every module logs through the same session. | [README](DelphiVCLWithPackages/README.md) |
| [Delphi WebBroker](DelphiWebBroker/) | REST API server that wraps every HTTP request with ExeWatch timing, error tracking and request counters. Six demo endpoints. | [README](DelphiWebBroker/README.md) |
| [Delphi DMVCFramework](DelphiDMVCFramework/) | Full web app with TemplatePro and HTMX: people CRUD, reports with nested timings, simulated external services that fail realistically, batch imports with structured extra data, breadcrumbs, counters and periodic gauges. The most complete server-side sample. | [README](DelphiDMVCFramework/README.md) |
| [Delphi Multi-Tenant Server](DelphiSDKSingleProcessMultiTenant/) | DMVCFramework API that serves three tenants from one process with one API key: one `TExeWatch` per tenant, a middleware that resolves the tenant per request, one queue folder per instance and tenant. | [README](DelphiSDKSingleProcessMultiTenant/README.md) |
| [Delphi Webhook Receiver](DelphiWebHookSample/) | DMVCFramework server that receives ExeWatch alert webhooks on `POST /api/webhook`, checks the `X-ExeWatch-Token` header and handles each alert type. `GET /api/trace-demo` sends a nested timing trace when `bin\.env` holds `exewatch.api.key`. | |
| [Delphi Read API Client](DelphiPublicApiClient/) | Reads your data back through the read-only API with an account key: applications, latest errors, a metric series, and an incremental log export that resumes from a saved cursor. Reusable client unit with `Retry-After` handling, plus a self-check that runs without a server. | [README](DelphiPublicApiClient/README.md) |

**Requirements:** Embarcadero Delphi 11+. The DMVCFramework, multi-tenant and webhook samples also need [DMVCFramework](https://github.com/danieleteti/delphimvcframework) (set the `DMVC` environment variable to its `sources` folder).

### C++Builder

| Sample | Description | Details |
|--------|-------------|---------|
| [C++Builder VCL](CPPBuilderVCL/) | The Delphi VCL sample in C++Builder, on the native SDK (the Delphi units compiled by your C++ project, no DLL): the same buttons for logging, timing, breadcrumbs, user identity, tags, metrics, periodic gauges and automatic VCL exception capture. Win32, Win64. | [README](CPPBuilderVCL/README.md) |
| [C++Builder VCL with the DLL SDK](CPPBuilderWithDLLSDK/) | The same features through `ExeWatchSDKv1DLL.dll`, loaded at runtime with `LoadLibrary`: no import library to match against a toolchain. | [README](CPPBuilderWithDLLSDK/README.md) |

**Requirements:** Embarcadero C++Builder 12+ (RAD Studio 12 or 13)

### DLL SDK (any language)

| Sample | Description | Details |
|--------|-------------|---------|
| [Delphi VCL with the DLL SDK](DelphiWithDLLSDK/) | The Delphi VCL sample on the DLL instead of the native units, through `ExeWatchSDKv1Imports.pas`. | |
| [MSVC (Visual C++)](MSVCWithDLLSDK/) | Console app built with `cl.exe` that loads the DLL at runtime and walks through the common API: identity, tags, breadcrumbs, logs, timings, a nested trace, metrics. | [README](MSVCWithDLLSDK/README.md) |
| [Python ctypes](SpecificScenarios/DllFromOtherLanguages/) | Calls the DLL from CPython with `ctypes` only and checks the five Windows ABI points one by one (calling convention, names, strings, struct layout, callbacks). | [README](SpecificScenarios/DllFromOtherLanguages/README.md) |

The DLL, its C header, the dynamic loader and the Delphi import unit are in [DLLSDKCommons](DLLSDKCommons/).

### .NET / C#

| Sample | Description | Details |
|--------|-------------|---------|
| [.NET Console](DotNetConsole/) | Console app that runs through every SDK feature in order, including 20 timed iterations with random failures to produce meaningful Avg/Min/Max/P95 statistics. | [README](DotNetConsole/README.md) |
| [.NET Windows Forms](DotNetWindowsForms/) | Desktop app with a tabbed GUI. You type the API key at runtime, no code to edit. Covers logging, nested timings, metrics, device info and version upgrades. | [README](DotNetWindowsForms/README.md) |
| [.NET Windows Service](DotNetWindowsService/) | Worker Service with a 10-second processing cycle: nested timings, try/catch error handling, counters, gauges and a clean shutdown. Runs as a console app or as a real Windows Service. | [README](DotNetWindowsService/README.md) |

**Requirements:** .NET 8.0+, Visual Studio 2022 (17.8+) or JetBrains Rider 2024.1+

### JavaScript

| Sample | Description | Details |
|--------|-------------|---------|
| [JavaScript Browser](JS/) | A single HTML page, with no build tools and no npm. Loads the SDK from exewatch.com and has a button for every feature. | [README](JS/README.md) |

**Requirements:** any modern browser (Chrome, Firefox, Edge, Safari)

### Python

| Sample | Description | Details |
|--------|-------------|---------|
| [Python Console](Python/) | A console script that sends logs and a timing, with an event filter (`on_before_send`). The key comes from the `EXEWATCH_API_KEY` environment variable. | [README](Python/README.md) |

**Requirements:** Python 3.7+ and `pip install exewatch-sdk`; the [PyPI page](https://pypi.org/project/exewatch-sdk/) has the full reference.

## API Comparison

The API is intentionally similar across the SDKs:

| Feature | Delphi | C# / .NET | JavaScript | Python |
|---------|--------|-----------|------------|--------|
| Initialize | `InitializeExeWatch(key, id)` | `ExeWatchSdk.Initialize(config)` | `window.ewConfig = { apiKey, customerId }` | `initialize_exewatch(key, id)` |
| Log | `EW.Info(...)` | `EW.Info(...)` | `ew.info(...)` | `ew.info(...)` |
| Breadcrumbs | `EW.AddBreadcrumb(...)` | `EW.AddBreadcrumb(...)` | `ew.addBreadcrumb(...)` | `ew.add_breadcrumb(...)` |
| Timing | `EW.StartTiming` / `EW.EndTiming` | `EW.StartTiming` / `EW.EndTiming` | `ew.startTiming` / `ew.endTiming` | `ew.start_timing` / `ew.end_timing` |
| User identity | `EW.SetUser(id, email, name)` | `EW.SetUser(id, email, name)` | `ew.setUser({ id, email, name })` | `ew.set_user(id, email, name)` |
| Tags | `EW.SetTag(key, value)` | `EW.SetTag(key, value)` | `ew.setTag(key, value)` | `ew.set_tag(key, value)` |
| Metrics | `EW.IncrementCounter` / `EW.RecordGauge` | `EW.IncrementCounter` / `EW.RecordGauge` | `ew.incrementCounter` / `ew.recordGauge` | `ew.increment_counter` / `ew.record_gauge` |
| Exceptions | Automatic | Automatic | Automatic | Automatic |
| Event filter | `Config.OnBeforeSend` | `ExeWatchConfig.OnBeforeSend` | `ewConfig.beforeSend` | `on_before_send=` |

C++Builder uses the Delphi API. The DLL exposes the same calls as `ew_*` functions, with `OnBeforeSend` in `TEWDLLConfig`.

**Event filter.** The callback sees every event before it is queued and can discard it, change its level, message or tag, or remove keys from its extra data. Use it mainly to **not send** what you do not need: every change moves an event away from what your code wrote, which makes it harder for an AI agent working through ExeWatch MCP to trace it back to the source and automate the fix. Delphi and the DLL also have `Disabled`, which keeps the API working while nothing is collected or sent, for debug builds. The [documentation](https://exewatch.com/ui/docs) explains the rules.

These samples show the filter with the same rules (timings pass through, a tag is discarded, the platform's typical noise is discarded, an input error is sent as a warning as the only change, a sensitive key is removed): [Delphi VCL](DelphiVCL/), [C++Builder VCL](CPPBuilderVCL/) (also `Disabled`), [MSVC with the DLL](MSVCWithDLLSDK/) (also `Disabled`), [.NET Console](DotNetConsole/), [JavaScript Browser](JS/), [Python Console](Python/).

### Specific Scenarios (HowTo)

| Scenario | Question |
|----------|----------|
| [BreadcrumbsUsage](SpecificScenarios/BreadcrumbsUsage/) | How do breadcrumbs work? Do I add them in batches, and does an error carry them automatically? |
| [InitialCustomDeviceInfo](SpecificScenarios/InitialCustomDeviceInfo/) | How do I attach tags and environment info (RDP, Terminal Server, desktop mode) to the first log event and to the device info at startup? |
| [madExceptIntegration](SpecificScenarios/madExceptIntegration/) | I already use madExcept. How do I forward its exceptions to ExeWatch with the stack it has already resolved? |
| [DllFromOtherLanguages](SpecificScenarios/DllFromOtherLanguages/) | Can the DLL SDK really be called from languages that are not Delphi or C++Builder? |
| [Single Process, Multi-Tenant](DelphiSDKSingleProcessMultiTenant/) | My server serves several customers from one process, on pooled threads. How do I log each request against the right one, and how do I keep ten copies of the server from fighting over the same queue? |

See the [SpecificScenarios README](SpecificScenarios/README.md) for details.

## Learn More

- **Documentation**: https://exewatch.com/ui/docs
- **Pricing**: https://exewatch.com/ui/pricing
- **Changelog**: https://exewatch.com/ui/changelog
- **Contact**: exewatch@bittime.it
