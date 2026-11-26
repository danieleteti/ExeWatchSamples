// ExeWatch DLL SDK - MSVC (Microsoft Visual C++) Quickstart
//
// A realistic console sample that exercises every common feature of the
// ExeWatch DLL SDK from a pure-MSVC toolchain (no Embarcadero runtime).
//
// Dynamic loading:
//   We include `ExeWatchSDKv1.h` with `EW_DYNAMIC_LOAD` defined, so every
//   `ew_*` symbol becomes a function-pointer variable. The pointers are
//   defined + resolved by `ExeWatchSDKv1.dynload.c`, which is compiled
//   together with this source (see run_msvc.cmd). No import library is
//   involved -- the same code compiles under cl.exe, clang, MinGW, and
//   bcc64x without touching the linker.
//
// Build + run:
//   run_msvc.cmd       (picks up vcvars64 automatically)
//
// Or manually, from an "x64 Native Tools Command Prompt for VS 2022":
//   cl /EHsc /W4 /nologo /I..\DLLSDKCommons main.cpp ^
//      ..\DLLSDKCommons\ExeWatchSDKv1.dynload.c
//   main.exe
//
// Configure your API key below, then run. Data appears in the ExeWatch
// dashboard within a few seconds.

#define EW_DYNAMIC_LOAD
#include "ExeWatchSDKv1.h"

#include <windows.h>
#include <cstdio>

// ---------------------------------------------------------------------------
// CONFIGURE ME -- replace with your own API key from https://exewatch.com
// ---------------------------------------------------------------------------
#define EXEWATCH_API_KEY  L"ew_win_xxxxxx_USE_YOUR_OWN_KEY"
#define CUSTOMER_ID       L"MsvcSampleApp"
#define APP_VERSION       L"1.0.0"
// ---------------------------------------------------------------------------

// SDK may push internal errors (network, disk, queue) through this callback.
// It fires on the shipper thread -- keep it short and thread-safe.
static void __stdcall on_sdk_error(const wchar_t* msg)
{
    fwprintf(stderr, L"[ExeWatch] %ls\n", msg ? msg : L"(null)");
}

// ---------------------------------------------------------------------------
// EVENT FILTER (OnBeforeSend), OPTIONAL. Decide what each event becomes.
//
// The DLL calls this for every event just before it is queued: logs and
// timings. Set *accept = FALSE to discard the event; read and change it with
// the ew_Event_* functions, which work only inside this callback.
//
// It runs on the thread that logs, before the minimum level and sampling, so
// keep it quick and thread-safe: no UI, no I/O. A discarded event is not sent
// and does not count against the quota.
//
// Prefer discarding to rewriting. Every change moves the event away from what
// your code actually wrote, and that makes it harder for an AI agent, through
// ExeWatch MCP, to trace the event back to the line that produced it and to
// automate the fix. Here the only change is rule 3, and it has a reason.
// ---------------------------------------------------------------------------
static void __stdcall before_send(EW_EVENT evt, BOOL* accept, void* /*context*/)
{
    // 1. Timings pass through unchanged: the rules below are meant for logs.
    if (ew_Event_GetKind(evt) == EW_EVENT_KIND_TIMING)
        return;

    // 2. A tag whose events you do not want at all: discard them.
    wchar_t tag[64] = {};
    if (ew_Event_GetTag(evt, tag, 64) == EW_OK && wcscmp(tag, L"noise") == 0)
    {
        *accept = FALSE;
        return;
    }

    // 3. The only change: an input error the user already saw on screen is
    //    not a bug. Keep it, as a warning, so it stops counting as an error in
    //    alerts and health. This app marks those logs with error_kind=validation.
    wchar_t kind[32] = {};
    if (ew_Event_GetExtra(evt, L"error_kind", kind, 32) == EW_OK && wcscmp(kind, L"validation") == 0)
        ew_Event_SetLevel(evt, EW_LOG_WARNING);

    // 4. A value that must never leave the machine: remove the key.
    ew_Event_RemoveExtra(evt, L"card_number");
}

// Run as "main.exe --disabled" to see Config.Disabled: every ew_* call works
// and does nothing, nothing is written or sent, and no API key is needed.
// Meant for debug builds that must not report.
int wmain(int argc, wchar_t* argv[])
{
    const bool disabled = (argc > 1 && wcscmp(argv[1], L"--disabled") == 0);

    if (!disabled && wcscmp(EXEWATCH_API_KEY, L"ew_win_xxxxxx_USE_YOUR_OWN_KEY") == 0)
    {
        fwprintf(stderr,
            L"API key not configured.\n"
            L"Open main.cpp and replace EXEWATCH_API_KEY with your real key\n"
            L"from https://exewatch.com, then rebuild.\n");
        return 1;
    }

    // 1. Load the DLL at runtime (LoadLibrary + GetProcAddress under the hood).
    //    ew_LoadSDK() uses the Windows DLL search path (exe dir, System32, PATH).
    //    In this repo the DLL lives in ..\DLLSDKCommons\, so we fall back to
    //    ew_LoadSDKFromPath() if the default lookup misses.
    int rc = ew_LoadSDK();
    if (rc != EW_OK)
        rc = ew_LoadSDKFromPath(L"..\\DLLSDKCommons\\ExeWatchSDKv1DLL_x64.dll");
    if (rc != EW_OK)
    {
        fwprintf(stderr,
            L"Cannot load ExeWatchSDKv1DLL_x64.dll (rc=%d).\n"
            L"Copy it next to main.exe or run from a folder where\n"
            L"..\\DLLSDKCommons\\ExeWatchSDKv1DLL_x64.dll exists.\n", rc);
        return 1;
    }

    ew_SetOnError(on_sdk_error);

    // 2. Initialize with your API key + customer id + app version.
    //    ew_Initialize(EXEWATCH_API_KEY, CUSTOMER_ID, APP_VERSION) is enough;
    //    the config record is used here for the OPTIONAL event filter and for
    //    Disabled.
    TEWDLLConfig config;
    EWConfigInit(&config);
    config.ApiKey       = disabled ? NULL : EXEWATCH_API_KEY;
    config.CustomerId   = CUSTOMER_ID;
    config.AppVersion   = APP_VERSION;
    config.Disabled     = disabled ? TRUE : FALSE;
    config.OnBeforeSend = before_send;
    rc = ew_InitializeEx(&config);
    if (rc != EW_OK)
    {
        wchar_t err[1024] = {};
        ew_GetLastError(err, 1024);
        fwprintf(stderr, L"Init failed: %ls (rc=%d)\n", err, rc);
        ew_UnloadSDK();
        return 1;
    }

    wchar_t ver[64] = {};
    if (ew_GetVersion(ver, 64) == EW_OK)
        wprintf(L"ExeWatch SDK %ls initialised.\n", ver);

    // 3. User identity + global tags (attached to every subsequent event).
    ew_SetUser(L"alice@example.com", L"alice@example.com", L"Alice Example");
    ew_SetTag(L"environment", L"dev");
    ew_SetTag(L"build",       L"msvc-x64");

    // 4. Breadcrumbs + informational log.
    //    Breadcrumbs are a FIFO of up to 20 per thread and are auto-attached
    //    to any Error/Fatal log emitted afterwards (see step 7).
    ew_AddBreadcrumb(EW_BT_NAVIGATION, L"nav", L"Opened main screen",   NULL);
    ew_Info(L"Sample app started", L"startup");

    // 5. Timing around a simulated operation (shows up as Avg/Min/Max/P95
    //    in the dashboard's Timings tab).
    ew_AddBreadcrumb(EW_BT_CLICK, L"ui", L"Clicked 'Run report'", NULL);
    ew_StartTiming(L"generate_report", L"reports");
    Sleep(150); // pretend work
    double elapsed_ms = 0.0;
    ew_EndTiming(L"generate_report", &elapsed_ms);
    wprintf(L"Report generated in %.1f ms\n", elapsed_ms);

    // 5b. Nested timing trace -- a profiler-style tree of nested timings.
    //     ew_StartTrace opens a named root and fills a caller buffer with the
    //     16-hex trace id; every StartTiming/EndTiming until ew_EndTrace nests
    //     as a child span. The 'render_row' loop reuses one id, so the
    //     dashboard merges those siblings into one node (count + avg/min/max),
    //     just like a real profiler call tree. Old flat ew_StartTiming usage
    //     above is unaffected -- the trace API is purely additive.
    wchar_t trace_id[64] = {0};
    ew_StartTrace(L"GenerateInvoiceReport", trace_id, 64);
    wprintf(L"Trace started: GenerateInvoiceReport (%ls)\n", trace_id);
    ew_StartTiming(L"load_customers", L"db"); Sleep(40); ew_EndTiming(L"load_customers", &elapsed_ms);
    ew_StartTiming(L"transform", L"cpu");
    for (int i = 0; i < 5; i++) {
        ew_StartTiming(L"render_row", L"cpu"); Sleep(12); ew_EndTiming(L"render_row", &elapsed_ms);
    }
    ew_EndTiming(L"transform", &elapsed_ms);
    ew_StartTiming(L"write_file", L"io"); Sleep(20);
    ew_StartTiming(L"flush", L"io"); Sleep(15); ew_EndTiming(L"flush", &elapsed_ms);
    ew_EndTiming(L"write_file", &elapsed_ms);
    double trace_total = 0.0;
    ew_EndTrace(&trace_total);
    wprintf(L"Trace finished in %.1f ms\n", trace_total);

    // 6. Metrics: counter (monotonic) + gauge (point-in-time).
    ew_IncrementCounter(L"reports.generated", 1.0, L"reports");
    ew_RecordGauge     (L"queue.depth",       3.0, L"reports");

    // 7. A handled error. The three breadcrumbs above are automatically
    //    attached to this log event and shown next to it in the dashboard.
    ew_AddBreadcrumb(EW_BT_CLICK, L"ui", L"Clicked 'Save'", NULL);
    ew_Error(L"Validation failed: missing customer field", L"reports");

    // 8. Event filter: one event per rule of before_send above.
    //    An input error the user already saw: sent as a Warning (rule 3).
    ew_Log(EW_LOG_ERROR, L"Item code not found", L"input", L"{\"error_kind\":\"validation\"}");
    //    A tag the app does not want at all: discarded, nothing is sent (rule 2).
    ew_Warning(L"Cache miss on a cold start", L"noise");
    //    A value that must not leave the machine: sent without card_number (rule 4).
    ew_Log(EW_LOG_INFO, L"Payment accepted", L"payments",
           L"{\"order_id\":\"1042\",\"card_number\":\"0000 0000 0000 0000\"}");
    wprintf(L"Event filter: validation error sent as warning, 'noise' discarded, card_number removed.\n");

    // 9. Make sure everything is shipped before we exit.
    //    ew_WaitForSending(sec) flushes the in-memory buffer to disk and
    //    then blocks until the shipper thread has drained the queue (or the
    //    timeout elapses). Returns the number of events still pending on
    //    return -- 0 means everything made it to the server.
    int remaining = ew_WaitForSending(15);
    if (remaining > 0)
        fwprintf(stderr,
                 L"Warning: %d event(s) still queued after 15 s -- they will\n"
                 L"be retried on next run (ExeWatch queues persist to disk).\n",
                 remaining);
    else
        wprintf(L"All events shipped.\n");

    ew_Shutdown();
    ew_UnloadSDK();

    if (disabled)
        wprintf(L"Done. Disabled: nothing was written or sent.\n");
    else
        wprintf(L"Done. Check your dashboard at https://exewatch.com\n");
    return 0;
}
