//---------------------------------------------------------------------------
// ExeWatch VCL Sample Application - C++Builder, native SDK
//
// This demo shows how to use every feature of the ExeWatch Delphi SDK from
// C++Builder. The SDK is a set of Delphi units: the project compiles them
// itself (they are listed in the .cbproj) and the compiler generates their
// C++ headers (ExeWatchSDKv1.hpp). No DLL is involved.
// Each button maps to one SDK capability.
//
// Quick start:
//   1. Put your API key (from https://exewatch.com) in a file named .env next
//      to the executable (the bin folder): exewatch.api.key=ew_win_your_key_here
//   2. Build and run (F9)
//   3. Click the buttons and watch events appear in the ExeWatch dashboard
//
// Full docs: https://exewatch.com/ui/docs
//---------------------------------------------------------------------------

#include <vcl.h>
#pragma hdrstop

#include "MainFormU.h"

#include <System.SyncObjs.hpp>
#include <Winapi.PsAPI.hpp>

// The SDK. ExeWatchSDKv1.VCL.pas is in the project too: it captures the
// exceptions the VCL handles itself (the ones that never reach the program),
// and installs itself at startup, so nothing has to be written for it.
#include "ExeWatchSDKv1.hpp"

//---------------------------------------------------------------------------
#pragma package(smart_init)
#pragma resource "*.dfm"
TMainForm *MainForm;

// The key lives in a file named .env next to the executable, never in this
// source. This repository is public, and a key typed into a source file is a
// key that eventually gets committed; the output folder is gitignored, so a
// key put there cannot reach a commit.
static const wchar_t* const API_KEY_SETTING = L"exewatch.api.key";
// exewatch.disabled=true in the same file turns on Disabled (see FormCreate).
static const wchar_t* const DISABLED_SETTING = L"exewatch.disabled";

// Reads one setting from the .env file beside the executable. Deliberately
// tiny: key=value, blank lines and lines starting with # ignored.
static String EnvSetting(const String &AName)
{
	String EnvFile = ExtractFilePath(ParamStr(0)) + ".env";
	if (!FileExists(EnvFile))
		return "";
	TStringList *Lines = new TStringList();
	try
	{
		try
		{
			Lines->LoadFromFile(EnvFile);
		}
		catch (Exception &)
		{
			return "";
		}
		for (int I = 0; I < Lines->Count; I++)
		{
			String Line = Lines->Strings[I].Trim();
			if (Line.IsEmpty() || Line[1] == L'#')
				continue;
			int SepPos = Line.Pos("=");
			if (SepPos <= 1)
				continue;
			if (SameText(Line.SubString(1, SepPos - 1).Trim(), AName))
				return Line.SubString(SepPos + 1, Line.Length()).Trim();
		}
	}
	__finally
	{
		delete Lines;
	}
	return "";
}

// Returns the current process working set (physical memory) in megabytes.
// Used by the periodic gauge demo to monitor memory usage automatically.
static double GetWorkingSetMB()
{
	PROCESS_MEMORY_COUNTERS Counters;
	Counters.cb = sizeof(Counters);
	if (GetProcessMemoryInfo(GetCurrentProcess(), &Counters, sizeof(Counters)))
		return (double)Counters.WorkingSetSize / (1024.0 * 1024.0);
	return 0.0;
}

// Returns the free disk space on drive C: in gigabytes.
// DiskFree(3) returns free bytes for drive C: (1=A, 2=B, 3=C, ...).
static double GetDiskFreeGB()
{
	__int64 FreeBytes = DiskFree(3);
	if (FreeBytes >= 0)
		return (double)FreeBytes / (1024.0 * 1024.0 * 1024.0);
	return 0.0;
}

// A periodic gauge is an object the SDK calls back: in C++ it implements the
// TGaugeCallback interface. The SDK keeps its own reference, so it is released
// when the SDK lets go of it.
class TWorkingSetGauge : public TCppInterfacedObject<TGaugeCallback>
{
public:
	double __fastcall Invoke() { return GetWorkingSetMB(); }
};

class TDiskFreeGauge : public TCppInterfacedObject<TGaugeCallback>
{
public:
	double __fastcall Invoke() { return GetDiskFreeGB(); }
};

// An input error the user already saw on screen ("Item code not found"):
// the application throws it to show a message, it is not a bug.
class EValidationError : public Exception
{
public:
	__fastcall EValidationError(const String AMessage) : Exception(AMessage) {}
};

//---------------------------------------------------------------------------
// EVENT FILTER (OnBeforeSend), OPTIONAL. Decide what each event becomes.
//
// The SDK calls Invoke for every event just before it is queued: logs
// written by hand, exceptions caught by the VCL hook, and timings. Set
// AAccept = false to discard the event; change Level, Message or Tag to send
// it differently; remove pairs from ExtraData. In C++ the callback is an
// object implementing the TEWBeforeSendCallback interface, like the gauges
// above; the SDK keeps its own reference.
//
// It runs on the thread that logs, before the minimum level and sampling, so
// it must be quick and thread-safe: no UI, no Synchronize, no I/O. A
// discarded event is not sent and does not count against the quota. If it
// throws, the event is sent as it came in.
//
// Prefer discarding to rewriting. Every change (level, message, tag, data)
// moves the event away from what your code actually wrote, and that makes it
// harder for an AI agent, through ExeWatch MCP, to trace the event back to
// the line that produced it and to automate the fix. Change an event only
// when you have a clear reason, as the validation rule does.
//
// The three buttons of the "Event filter" box exercise the rules.
//---------------------------------------------------------------------------
class TBeforeSend : public TCppInterfacedObject<TEWBeforeSendCallback>
{
public:
	void __fastcall Invoke(TEWEvent *AEvent, bool &AAccept)
	{
		// Timings pass through unchanged: the rules below are meant for logs.
		if (AEvent->Kind == ekTiming)
			return;

		// A tag whose events you do not want at all: discard them.
		if (AEvent->Tag == "noise")
		{
			AAccept = false;
			return;
		}

		// The only change: validation errors the user already saw on screen.
		// Keep them, as warnings, so they stop counting as errors in alerts
		// and health. ExceptionObject is NULL for logs written by hand, and
		// dynamic_cast of NULL is NULL.
		if (dynamic_cast<EValidationError*>(AEvent->ExceptionObject) != NULL)
			AEvent->Level = llWarning;

		// A value the application should never have sent: remove the pair.
		delete AEvent->ExtraData->RemovePair("card_number");
	}
};

//---------------------------------------------------------------------------
__fastcall TMainForm::TMainForm(TComponent* Owner) : TForm(Owner)
{
}

//---------------------------------------------------------------------------
// INITIALIZATION - REQUIRED
// InitializeExeWatch() is the only call you MUST make. Everything else
// (user identity, tags, custom device info, etc.) is optional.
//
// Parameters:
//   - the API key     : your application API key (starts with "ew_win_")
//   - the customer id : identifies the customer/tenant using your app.
//                       Can be empty and set later via EW()->SetCustomerId().
//   - app version     : OPTIONAL user-defined version/release tag (e.g.
//                       "2024-Q1", "v2.0-beta") to group events by release.
//
// Versioning - there are two distinct version fields:
//   - AppBinaryVersion : AUTOMATIC. The SDK reads the FileVersion from the
//                        executable's version info resource.
//   - AppVersion       : MANUAL. A label you define yourself.
//
// After this call the global shortcut EW() is available (alias for ExeWatch()).
// The SDK immediately starts:
//   - capturing unhandled exceptions
//   - collecting hardware/OS info and sending it to ExeWatch
//   - buffering logs to disk and shipping them in the background
//---------------------------------------------------------------------------
void __fastcall TMainForm::FormCreate(TObject *Sender)
{
	Randomize();
	Constraints->MaxWidth = Width;
	Memo1->Clear();
	Caption = Caption + " - ExeWatch SDK " + EXEWATCH_SDK_VERSION;

	// -----------------------------------------------------------------
	// REQUIRED - your API key from https://exewatch.com, in bin\.env
	// -----------------------------------------------------------------
	String ApiKey = EnvSetting(API_KEY_SETTING);
	// OPTIONAL - Disabled: every EW() call works and does nothing; no thread
	// starts, no file is written, nothing is sent, and no API key is needed.
	// Meant for builds that must not report, e.g. Config.Disabled = true under
	// _DEBUG. Here it comes from exewatch.disabled=true in bin\.env.
	bool Disabled = SameText(EnvSetting(DISABLED_SETTING), "true");
	if (ApiKey.IsEmpty() && !Disabled)
	{
		ShowMessage(
			String("API Key Not Configured") + sLineBreak + sLineBreak +
			"Create a file named .env next to this executable, containing:" + sLineBreak + sLineBreak +
			"    " + API_KEY_SETTING + "=ew_win_your_key_here" + sLineBreak + sLineBreak +
			"That folder is gitignored, so the key stays out of the repository." + sLineBreak +
			"Get your API key from: https://exewatch.com");
		Application->Terminate();
		return;
	}

	// InitializeExeWatch(ApiKey, "SampleCustomer") is enough; the config record
	// is used here for the OPTIONAL event filter (TBeforeSend above) and Disabled.
	TExeWatchConfig Config = TExeWatchConfig::Create(ApiKey, "SampleCustomer");
	Config.Disabled = Disabled;
	_di_TEWBeforeSendCallback Filter = new TBeforeSend();
	Config.OnBeforeSend = Filter;
	InitializeExeWatch(Config);

	// OPTIONAL - Get notified when the SDK encounters an error (e.g. network failure).
	// Useful for debugging integration issues. You can safely omit this in production.
	EW()->OnError = OnEWError;

	EW()->OnLogsSent = OnEWLogSent;

	// OPTIONAL - Attach custom key-value pairs to the device info sent to ExeWatch.
	// Use this to tag the environment, build variant, feature flags, etc.
	// Call SetCustomDeviceInfo() as many times as needed, then SendCustomDeviceInfo()
	// once to transmit them all.
	EW()->SetCustomDeviceInfo("env", "staging");
	EW()->SetCustomDeviceInfo("sample", "CPPBuilderVCL");
	EW()->SendCustomDeviceInfo();

	// OPTIONAL - Register periodic gauges. The SDK calls these objects
	// automatically every 30 seconds (configurable via GaugeSamplingIntervalSec
	// in the configuration) and sends the returned values as gauge metrics.
	// The callbacks run on a background thread - keep them fast and thread-safe.
	// You can register up to 20 periodic gauges.
	_di_TGaugeCallback MemoryGauge = new TWorkingSetGauge();
	EW()->RegisterPeriodicGauge("memory_mb", MemoryGauge, "system");
	_di_TGaugeCallback DiskGauge = new TDiskFreeGauge();
	EW()->RegisterPeriodicGauge("disk_free_gb", DiskGauge, "system");

	Log(String("ExeWatch initialized - SDK v") + EXEWATCH_SDK_VERSION);
}

//---------------------------------------------------------------------------
// Helper - writes a timestamped line to the local activity log (Memo).
void TMainForm::Log(const String &AMessage)
{
	Memo1->Lines->Add(FormatDateTime("hh:nn:ss", Now()) + "  " + AMessage);
}

// Called by the SDK when something goes wrong internally (network errors, etc.).
// It runs on the SDK's thread: the sample writes to the Memo directly to keep
// the code short; in an application use TThread::Queue to reach the UI.
void __fastcall TMainForm::OnEWError(const String AErrorMessage)
{
	Log("SDK ERROR: " + AErrorMessage);
}

void __fastcall TMainForm::OnEWLogSent(int AAcceptedCount, int ARejectedCount)
{
	Log("Events sent --> Accepted: " + IntToStr(AAcceptedCount) +
		" - Rejected: " + IntToStr(ARejectedCount));
}

//---------------------------------------------------------------------------
// LOGGING - The core feature.
//
// Five severity levels, from least to most critical:
//   Debug   - fine-grained diagnostic info (hidden in dashboard by default)
//   Info    - normal operational events
//   Warning - unexpected situations that are not errors
//   Error   - failures that affect functionality
//   Fatal   - critical failures, app cannot continue
//
// All methods accept:
//   - the message
//   - a tag: OPTIONAL grouping label (default "main"). Use tags to filter
//     logs in the dashboard (e.g. "auth", "billing", "db").
//
// Format-style overloads are also available:
//   EW()->Info("User %s logged in from %s", ARRAYOFCONST((UserName, IP)), "auth");
//   (a floating-point argument needs a cast: (Extended)3.5)
//
// Logs are buffered to disk first (crash-safe), then shipped to ExeWatch
// in the background every 5 seconds.
//---------------------------------------------------------------------------
void __fastcall TMainForm::btnDebugClick(TObject *Sender)
{
	EW()->Debug("This is a DEBUG message", "sample");
	Log("[DEBUG] Sent debug log");
}

void __fastcall TMainForm::btnInfoClick(TObject *Sender)
{
	EW()->Info("This is an INFO message", "sample");
	Log("[INFO] Sent info log");
}

void __fastcall TMainForm::btnWarningClick(TObject *Sender)
{
	EW()->Warning("This is a WARNING message", "sample");
	Log("[WARNING] Sent warning log");
}

void __fastcall TMainForm::btnErrorClick(TObject *Sender)
{
	EW()->Error("This is an ERROR message", "sample");
	Log("[ERROR] Sent error log");
}

void __fastcall TMainForm::btnFatalClick(TObject *Sender)
{
	EW()->Fatal("This is a FATAL message", "sample");
	Log("[FATAL] Sent fatal log");
}

//---------------------------------------------------------------------------
// TIMING - Measure how long operations take.
//
// Wrap any operation between StartTiming / EndTiming:
//   EW()->StartTiming("operation_id", "optional_tag");
//   // ... your code ...
//   double Elapsed = EW()->EndTiming("operation_id");
//
// - The operation id links the start/end pair. Use descriptive names like
//   "db_query", "generate_report", "api_call".
// - EndTiming returns the elapsed time in milliseconds (-1 if id not found).
// - The SDK sends a timing event to ExeWatch with Avg/Min/Max/P95 stats.
// - Timings are LIFO (stack-based), so nested timings are supported.
// - You can also call EW()->EndTiming() without an id to end the last started timing.
// - Use EW()->CancelTiming("id") to discard a timing without sending it.
//---------------------------------------------------------------------------
void __fastcall TMainForm::btnTimingClick(TObject *Sender)
{
	static const wchar_t* const Operations[] = {
		L"Customers Query", L"Invoices Aggregate", L"Create Reports"
	};

	int Count = 4 + Random(4);
	for (int I = 0; I < Count; I++)
	{
		int Duration = 100 + Random(1500);
		String TimingID = Operations[Random(3)];

		Log("Timing started: Executing " + TimingID + " - simulating " +
			IntToStr(Duration) + " ms operation...");

		EW()->StartTiming(TimingID, "sample");
		try
		{
			Sleep(Duration);  // Simulates a real operation (e.g. DB query, API call)
			if (Random(10) > 7)  // Simulates an error
				throw Exception("Some Error Occurred");
			EW()->EndTiming(TimingID);
			Log("Success");
		}
		catch (Exception &E)
		{
			EW()->EndTiming(TimingID, NULL, false);  // the timing is reported as failed
			Log("Failed");
			throw;
		}
	}
}

void __fastcall TMainForm::btnSingleTimingClick(TObject *Sender)
{
	int Duration = 100 + Random(1500);
	Log("Timing started: Operation [Billing] simulating " +
		IntToStr(Duration) + " ms operation...");

	EW()->StartTiming("Billing", "billing");
	try
	{
		Sleep(Duration);  // Simulates a real operation (e.g. DB query, API call)
		EW()->EndTiming("Billing");
		Log("Success");
	}
	catch (Exception &E)
	{
		EW()->EndTiming("Billing", NULL, false);
		Log("Failed");
		throw;
	}
}

//---------------------------------------------------------------------------
// BREADCRUMBS + ERROR - Capture a trail of events leading up to an error.
//
// Breadcrumbs are short messages that record what the user/app was doing
// before an error occurred. They give you context to understand the error
// without needing to reproduce it.
//
//   EW()->AddBreadcrumb("message", "category");
//
// - The SDK keeps the last 20 breadcrumbs (older ones are dropped).
// - Breadcrumbs are automatically attached to the NEXT error/fatal event, and
//   taken with it: the trail starts empty again afterwards.
// - Categories are free-form strings. Common ones: "navigation", "ui",
//   "user", "http", "db", "system".
//
// ErrorWithException is a convenience method that logs an exception at
// Error level, including the exception class name and message as extra data.
//---------------------------------------------------------------------------
void __fastcall TMainForm::btnBreadcrumbsErrorClick(TObject *Sender)
{
	// Add breadcrumbs to record what happened before the error
	EW()->AddBreadcrumb("User opened customer details", "navigation");
	Log("Breadcrumb: User opened customer details");

	EW()->AddBreadcrumb("Edited billing address", "user");
	Log("Breadcrumb: Edited billing address");

	EW()->AddBreadcrumb("Clicked Save", "ui");
	Log("Breadcrumb: Clicked Save");

	// Simulate an exception - the breadcrumbs above will be attached to this error
	throw Exception("Save failed: invalid postal code");
}

//---------------------------------------------------------------------------
// USER IDENTITY - OPTIONAL. Track which user triggered events.
//
// Call EW()->SetUser once (e.g. after login). All subsequent logs, errors,
// and timings will include this user's info, so you can search by user
// in the ExeWatch dashboard.
//
//   EW()->SetUser("user-id", "email", "display-name");
//
// - Only the id is required; email and name are optional.
// - Call EW()->ClearUser on logout.
// - User info is included in all events until cleared.
//---------------------------------------------------------------------------
void __fastcall TMainForm::btnSetUserClick(TObject *Sender)
{
	EW()->SetUser("user-42", "jane@example.com", "Jane Doe");
	// Send a log so you can immediately verify in the dashboard that
	// this event carries the user identity we just set.
	EW()->Info("User identity configured", "sample");
	Log("User set - id: user-42, email: jane@example.com, name: Jane Doe");
	Log("Sent a log - open the dashboard and check that this event includes the user");
}

void __fastcall TMainForm::btnClearUserClick(TObject *Sender)
{
	EW()->ClearUser();
	EW()->Info("User identity cleared", "sample");
	Log("User cleared");
	Log("Sent a log - open the dashboard and verify this event has no user");
}

//---------------------------------------------------------------------------
// TAGS - OPTIONAL. Attach key-value metadata to all subsequent events.
//
// Tags are global - once set, they are included in every log, error, and
// timing until removed. Use them for cross-cutting context like environment,
// feature flags, A/B test groups, etc.
//
//   EW()->SetTag("key", "value");   - set one tag
//   EW()->RemoveTag("key");         - remove one tag
//   EW()->ClearTags();              - remove all tags
//---------------------------------------------------------------------------
void __fastcall TMainForm::btnSetTagsClick(TObject *Sender)
{
	EW()->SetTag("environment", "staging");
	EW()->SetTag("feature_flag", "new_checkout");
	// Send a log so you can immediately verify in the dashboard that
	// this event carries the tags we just set.
	EW()->Info("Tags configured - this event carries the additional tags", "sample");
	Log("Tags set - environment=staging, feature_flag=new_checkout");
	Log("Sent a log - open the dashboard and check that this event includes the tags");
}

void __fastcall TMainForm::btnClearTagsClick(TObject *Sender)
{
	EW()->ClearTags();
	EW()->Info("Tags cleared - this event has no tags", "sample");
	Log("Tags cleared");
	Log("Sent a log - open the dashboard and verify this event has no tags");
}

//---------------------------------------------------------------------------
// METRICS - OPTIONAL. Track counters and gauges.
//
// COUNTERS - cumulative values that only go up.
//   EW()->IncrementCounter("name", value, "tag");
//   value defaults to 1.0, tag defaults to "".
//
// GAUGES - point-in-time values that go up and down.
//   EW()->RecordGauge("name", value, "tag");
//
// PERIODIC GAUGES - auto-sampled on a background timer (see FormCreate).
//
// - Metrics are pre-aggregated in memory and flushed to ExeWatch every
//   60 seconds (counters as sum, gauges as min/max/avg/last).
// - In the dashboard you get charts with trends, min, max, avg, and last value.
//---------------------------------------------------------------------------
void __fastcall TMainForm::btnIncrementCounter1Click(TObject *Sender)
{
	// IncrementCounter adds to the running total for this metric name.
	// The value parameter (default 1) is the amount to add.
	EW()->IncrementCounter("orders.new", 1.0, "warehouse");
	Log("Counter incremented");
}

void __fastcall TMainForm::btnIncrementCounter2Click(TObject *Sender)
{
	EW()->IncrementCounter("orders.shipped", 1.0, "sample");
	Log("Counter incremented");
}

void __fastcall TMainForm::btnCounter3Click(TObject *Sender)
{
	EW()->IncrementCounter("orders.billed", 1.0, "warehouse");
	Log("Counter incremented");
}

void __fastcall TMainForm::btnRecordGaugeClick(TObject *Sender)
{
	int Items = 1 + Random(10);
	// RecordGauge records a snapshot value. The SDK tracks min/max/avg/last
	// across all recordings within the 60-second flush window.
	EW()->RecordGauge("cart_items", Items, "sample");
	Log("Gauge recorded - cart_items = " + IntToStr(Items));
}

//---------------------------------------------------------------------------
// THREAD SAFETY - Concurrent timings with the same id.
//
// Realistic scenario: a VCL app hosts a TCP server; every incoming request
// is processed on its own TThread; each worker measures the same logical
// operation via EW()->StartTiming("process_request"). Each worker gets its own
// slot and measures its own duration. The timing id stays the same across
// threads, so the dashboard keeps aggregating (Avg / Min / Max / P95) under
// a single name.
//
// The button below spawns 8 threads that all call StartTiming with the
// SAME id, released simultaneously via a TEvent gate. Every thread should
// report a positive duration.
//---------------------------------------------------------------------------
namespace {

class TConcurrentTimingWorker : public TThread
{
public:
	__fastcall TConcurrentTimingWorker(const String &ATimingId, int AWorkMs, TEvent *AGate)
		: TThread(true), FTimingId(ATimingId), FWorkMs(AWorkMs), FGate(AGate),
		  FDuration(-1), FEndedOk(false)
	{
		FreeOnTerminate = false;
	}

	double Duration() const { return FDuration; }
	bool EndedOk() const { return FEndedOk; }

protected:
	virtual void __fastcall Execute()
	{
		// All workers wait on the gate so they start timing as close together as
		// possible; without it the first thread could finish before the second
		// even begins.
		FGate->WaitFor(INFINITE);
		EW()->StartTiming(FTimingId, "concurrent-demo");
		Sleep(FWorkMs);
		FDuration = EW()->EndTiming(FTimingId);
		FEndedOk = FDuration > 0;
	}

private:
	String FTimingId;
	int FWorkMs;
	TEvent *FGate;
	double FDuration;
	bool FEndedOk;
};

} // anonymous namespace

void __fastcall TMainForm::btnConcurrentTimingsClick(TObject *Sender)
{
	const int ThreadCount = 8;
	const String TimingId = "process_request";

	Log("-- Concurrent Timings demo --");
	Log("Spawning " + IntToStr(ThreadCount) + " threads that all call EW()->StartTiming(" +
		QuotedStr(TimingId) + ")");

	TEvent *Gate = new TEvent(NULL, true, false, "", false);
	int OkCount = 0;
	try
	{
		TConcurrentTimingWorker *Workers[ThreadCount];
		for (int I = 0; I < ThreadCount; I++)
		{
			Workers[I] = new TConcurrentTimingWorker(TimingId, 50 + I * 10, Gate);
			Workers[I]->Start();
		}

		// Release all workers simultaneously to maximise the race window
		Gate->SetEvent();

		for (int I = 0; I < ThreadCount; I++)
		{
			Workers[I]->WaitFor();
			if (Workers[I]->EndedOk())
			{
				OkCount++;
				Log("  thread #" + IntToStr(I) + ": " + FormatFloat("0.0", Workers[I]->Duration()) + " ms");
			}
			else
				Log("  thread #" + IntToStr(I) + ": LOST");
			delete Workers[I];
		}
	}
	__finally
	{
		delete Gate;
	}
	Log(IntToStr(OkCount) + "/" + IntToStr(ThreadCount) + " threads measured their own timing.");
	Log("Dashboard aggregates them all under a single '" + TimingId + "' operation.");
}

//---------------------------------------------------------------------------
// NESTED TRACE - profiler-style tree of nested timings.
//
// StartTrace opens a NAMED ROOT. Every EW()->StartTiming/EndTiming you call before
// EW()->EndTrace nests UNDER it (on the same thread), so the dashboard can show the
// whole operation as a waterfall: which sub-step took the time, and how often a
// step ran.
//
//   EW()->StartTrace("GenerateInvoiceReport");
//     EW()->StartTiming("LoadCustomers"); ... EW()->EndTiming("LoadCustomers");
//     // a loop: the same id repeated is merged into one node with a count
//     for (...) { EW()->StartTiming("RenderRow"); ... EW()->EndTiming("RenderRow"); }
//   EW()->EndTrace();
//
// - Single-thread / synchronous: a timing started on another thread is NOT part
//   of the trace (measuring across threads would just capture scheduling noise).
// - In the dashboard log list the root shows a trace badge - click it to open
//   the waterfall. Child steps do not clutter the list.
//---------------------------------------------------------------------------
void __fastcall TMainForm::btnNestedTraceClick(TObject *Sender)
{
	Log("-- Nested Trace demo (profiler-style tree) --");

	// Open the named root. Returns the trace id (handy for correlation/logging).
	String TraceId = EW()->StartTrace("GenerateInvoiceReport");
	Log("Trace started: GenerateInvoiceReport (" + TraceId + ")");
	try
	{
		// Step 1 - a child span.
		EW()->StartTiming("LoadCustomers", "db");
		Sleep(40);
		EW()->EndTiming("LoadCustomers");

		// Step 2 - a loop. The same "RenderRow" id runs many times; the dashboard
		// merges these siblings into ONE node showing the count + avg/min/max,
		// exactly like a real profiler call tree.
		EW()->StartTiming("Transform", "cpu");
		for (int I = 1; I <= 5; I++)
		{
			EW()->StartTiming("RenderRow", "cpu");
			Sleep(10 + Random(15));
			EW()->EndTiming("RenderRow");
		}
		EW()->EndTiming("Transform");

		// Step 3 - a grandchild (Flush nested inside WriteFile) to show real depth.
		EW()->StartTiming("WriteFile", "io");
		Sleep(20);
		EW()->StartTiming("Flush", "io");
		Sleep(15);
		EW()->EndTiming("Flush");
		EW()->EndTiming("WriteFile");

		double Total = EW()->EndTrace();  // closes the root and ships the whole tree
		Log("Trace finished in " + FormatFloat("0", Total) + " ms.");
		Log("Open the dashboard log list and click the \"GenerateInvoiceReport\" trace");
		Log("badge to see the waterfall (RenderRow appears once, with x5).");
	}
	catch (Exception &E)
	{
		EW()->EndTrace();  // always close the trace, even on failure
		Log("Trace failed: " + E.Message);
	}
}

//---------------------------------------------------------------------------
// EVENT FILTER: the rules of TBeforeSend, one button each.
//---------------------------------------------------------------------------
void __fastcall TMainForm::btnValidationErrorClick(TObject *Sender)
{
	// Thrown like any input check in a real form. The VCL hook records it as an
	// Error and shows the usual message box; TBeforeSend turns it into a Warning.
	Log("Throwing EValidationError: the dashboard shows it as a Warning");
	throw EValidationError("Item code not found");
}

void __fastcall TMainForm::btnNoisyTagClick(TObject *Sender)
{
	EW()->Warning("Cache miss on a cold start", "noise");
	Log("Warning with tag \"noise\" written: TBeforeSend discards it, nothing is sent");
}

void __fastcall TMainForm::btnSensitiveDataClick(TObject *Sender)
{
	TJSONObject *Extra = new TJSONObject();
	Extra->AddPair("order_id", "1042");
	Extra->AddPair("card_number", "0000 0000 0000 0000");
	// Log takes ownership of Extra and frees it.
	EW()->Log(llInfo, "Payment accepted", "payments", Extra);
	Log("Info \"Payment accepted\" sent with order_id only: TBeforeSend removed card_number");
}

//---------------------------------------------------------------------------
// Clear Log
void __fastcall TMainForm::btnClearLogClick(TObject *Sender)
{
	Memo1->Clear();
}
//---------------------------------------------------------------------------
