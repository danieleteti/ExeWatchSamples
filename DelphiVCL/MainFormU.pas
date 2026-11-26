{ *******************************************************************************
  ExeWatch VCL Sample Application

  This demo shows how to use every feature of the ExeWatch Delphi SDK.
  Each button maps to one SDK capability. Read the comments below to
  understand what is REQUIRED vs OPTIONAL in your own application.

  Quick start:
    1. Put your API key (from https://exewatch.com) in a file named .env next
       to the executable: exewatch.api.key=ew_win_your_key_here
    2. Build and run (F9)
    3. Click the buttons and watch events appear in the ExeWatch dashboard

  Full docs: https://exewatch.com/ui/docs
******************************************************************************* }

unit MainFormU;

interface

uses
  Winapi.Windows, Winapi.Messages, System.SysUtils, System.Variants,
  System.Classes, System.SyncObjs, Vcl.Graphics, Vcl.Controls, Vcl.Forms,
  Vcl.Dialogs, Vcl.StdCtrls, Winapi.PsAPI, Vcl.ExtCtrls;

type
  TMainForm = class(TForm)
    grpLogging: TGroupBox;
    btnDebug: TButton;
    btnInfo: TButton;
    btnWarning: TButton;
    btnError: TButton;
    btnFatal: TButton;
    grpTiming: TGroupBox;
    btnTiming: TButton;
    grpBreadcrumbs: TGroupBox;
    btnBreadcrumbsError: TButton;
    grpUser: TGroupBox;
    btnSetUser: TButton;
    btnClearUser: TButton;
    grpTags: TGroupBox;
    btnSetTags: TButton;
    btnClearTags: TButton;
    grpMetrics: TGroupBox;
    btnIncrementCounter1: TButton;
    btnRecordGauge: TButton;
    lblLog: TLabel;
    btnClearLog: TButton;
    Memo1: TMemo;
    btnSingleTiming: TButton;
    Panel1: TPanel;
    Shape1: TShape;
    Label1: TLabel;
    btnIncrementCounter2: TButton;
    btnCounter3: TButton;
    grpThreadSafety: TGroupBox;
    btnConcurrentTimings: TButton;
    btnNestedTrace: TButton;
    grpEventFilter: TGroupBox;
    btnValidationError: TButton;
    btnNoisyTag: TButton;
    btnSensitiveData: TButton;
    procedure FormCreate(Sender: TObject);
    procedure btnDebugClick(Sender: TObject);
    procedure btnInfoClick(Sender: TObject);
    procedure btnWarningClick(Sender: TObject);
    procedure btnErrorClick(Sender: TObject);
    procedure btnFatalClick(Sender: TObject);
    procedure btnTimingClick(Sender: TObject);
    procedure btnBreadcrumbsErrorClick(Sender: TObject);
    procedure btnSetUserClick(Sender: TObject);
    procedure btnClearUserClick(Sender: TObject);
    procedure btnSetTagsClick(Sender: TObject);
    procedure btnClearTagsClick(Sender: TObject);
    procedure btnIncrementCounter1Click(Sender: TObject);
    procedure btnRecordGaugeClick(Sender: TObject);
    procedure btnClearLogClick(Sender: TObject);
    procedure btnSingleTimingClick(Sender: TObject);
    procedure btnIncrementCounter2Click(Sender: TObject);
    procedure btnCounter3Click(Sender: TObject);
    procedure btnConcurrentTimingsClick(Sender: TObject);
    procedure btnNestedTraceClick(Sender: TObject);
    procedure btnValidationErrorClick(Sender: TObject);
    procedure btnNoisyTagClick(Sender: TObject);
    procedure btnSensitiveDataClick(Sender: TObject);
  private
    procedure Log(const AMessage: string);
    procedure OnEWError(const ErrorMessage: string);
    procedure OnEWLogSent(AAcceptedCount, ARejectedCount: Integer);
  end;

var
  MainForm: TMainForm;

implementation

uses
  System.JSON, ExeWatchSDKv1;

type
  /// <summary>
  ///   An input error the user already saw on screen ("Item code not found"):
  ///   the application raises it to show a message, it is not a bug.
  /// </summary>
  EValidationError = class(Exception);

const
  // The key lives in a file named .env next to the executable, never in this
  // source. This repository is public, and a key typed into a source file is a
  // key that eventually gets committed; the output folder is gitignored, so a
  // key put there cannot reach a commit.
  API_KEY_SETTING = 'exewatch.api.key';

/// <summary>
///   Reads one setting from the .env file beside the executable. Deliberately
///   tiny: key=value, blank lines and lines starting with # ignored.
/// </summary>
function EnvSetting(const AName: string): string;
var
  Lines: TStringList;
  I, SepPos: Integer;
  Line, Key: string;
  EnvFile: string;
begin
  Result := '';
  EnvFile := ExtractFilePath(ParamStr(0)) + '.env';
  if not FileExists(EnvFile) then
    Exit;
  Lines := TStringList.Create;
  try
    try
      Lines.LoadFromFile(EnvFile);
    except
      Exit;
    end;
    for I := 0 to Lines.Count - 1 do
    begin
      Line := Trim(Lines[I]);
      if (Line = '') or (Line[1] = '#') then
        Continue;
      SepPos := Pos('=', Line);
      if SepPos <= 1 then
        Continue;
      Key := Trim(Copy(Line, 1, SepPos - 1));
      if SameText(Key, AName) then
      begin
        Result := Trim(Copy(Line, SepPos + 1, Length(Line)));
        Exit;
      end;
    end;
  finally
    Lines.Free;
  end;
end;

{$R *.dfm}

{ Returns the current process working set (physical memory) in megabytes.
  Used by the periodic gauge demo to monitor memory usage automatically. }
function GetWorkingSetMB: Double;
var
  Counters: TProcessMemoryCounters;
begin
  Counters.cb := SizeOf(Counters);
  if GetProcessMemoryInfo(GetCurrentProcess, @Counters, SizeOf(Counters)) then
    Result := Counters.WorkingSetSize / (1024 * 1024)
  else
    Result := 0;
end;

{ Returns the free disk space on drive C: in gigabytes.
  Used by the periodic gauge demo to monitor available storage.
  DiskFree(3) returns free bytes for drive C: (1=A, 2=B, 3=C, ...). }
function GetDiskFreeGB: Double;
var
  FreeBytes: Int64;
begin
  FreeBytes := DiskFree(3);  // 3 = drive C:
  if FreeBytes >= 0 then
    Result := FreeBytes / (1024 * 1024 * 1024)
  else
    Result := 0;
end;

{ ============================================================================
  EVENT FILTER (OnBeforeSend), OPTIONAL. Decide what each event becomes.

  The SDK calls this procedure for every event just before it is queued:
  logs written by hand, exceptions caught by the VCL hook, and timings.
  Set AAccept := False to discard the event; change Level, Message or Tag
  to send it differently; remove pairs from ExtraData.

  It runs on the thread that logs, before the minimum level and sampling,
  so it must be quick and thread-safe: no UI, no Synchronize, no I/O.
  A discarded event is not sent and does not count against the quota.
  If it raises, the event is sent as it came in.

  Prefer discarding to rewriting. Every change (level, message, tag, data)
  moves the event away from what your code actually wrote, and that makes it
  harder for an AI agent, through ExeWatch MCP, to trace the event back to
  the line that produced it and to automate the fix. Change an event only
  when you have a clear reason, as rule 1 does; never rewrite messages.

  The three buttons of the "Event filter" box exercise the three rules.
  ============================================================================ }
procedure BeforeSend(AEvent: TEWEvent; var AAccept: Boolean);
begin
  // Timings pass through unchanged: the rules below are meant for logs.
  if AEvent.Kind = ekTiming then
    Exit;

  // 1. Validation errors the user already saw on screen: keep them, as
  //    warnings, so they stop counting as errors in alerts and health.
  //    "is" is safe here: ExceptionObject is nil for logs written by hand.
  if AEvent.ExceptionObject is EValidationError then
    AEvent.Level := llWarning;

  // 2. A tag whose events you do not want at all: discard them.
  if AEvent.Tag = 'noise' then
    AAccept := False;

  // 3. A value the application should never have sent: remove the pair.
  AEvent.ExtraData.RemovePair('card_number').Free;
end;

{ ============================================================================
  INITIALIZATION — REQUIRED
  InitializeExeWatch() is the only call you MUST make. Everything else
  (user identity, tags, custom device info, etc.) is optional.

  Parameters:
    - AApiKey      : your application API key (starts with "ew_win_")
    - ACustomerId  : identifies the customer/tenant using your app.
                     Can be empty and set later via EW.SetCustomerId().
    - AAppVersion  : OPTIONAL user-defined version/release tag (e.g. "2024-Q1",
                     "v2.0-beta"). This is a free-form label you choose to group
                     events by release in the dashboard.

  Versioning — there are two distinct version fields:
    - AppBinaryVersion : AUTOMATIC. The SDK reads the FileVersion from the
                         executable's version info resource (e.g. "2.0.0.0").
                         You don't need to set this — it's always extracted
                         automatically. If the executable has no version info,
                         it falls back to "not available".
    - AppVersion       : MANUAL. A label you define yourself to identify the
                         release (e.g. "2024-Q1", "v3.1-hotfix"). Set it via
                         the third parameter of InitializeExeWatch, or via
                         Config.AppVersion when using the config-based overload.
                         If you don't need release tagging, just omit it.

  After this call the global shortcut EW is available (alias for ExeWatch).
  The SDK immediately starts:
    - capturing unhandled exceptions (via System.ExceptProc)
    - collecting hardware/OS info and sending it to ExeWatch
    - buffering logs to disk and shipping them in the background
  ============================================================================ }
procedure TMainForm.FormCreate(Sender: TObject);
var
  ApiKey: string;
  Config: TExeWatchConfig;
begin
  Randomize;
  Constraints.MaxWidth := Width;
  Memo1.Clear;
  Caption := Caption + ' - ExeWatch SDK ' + EXEWATCH_SDK_VERSION;

  // ---------------------------------------------------------------
  // REQUIRED — your API key from https://exewatch.com, in bin\.env
  // ---------------------------------------------------------------
  ApiKey := EnvSetting(API_KEY_SETTING);
  if ApiKey = '' then
  begin
    ShowMessage(
      'API Key Not Configured' + sLineBreak + sLineBreak +
      'Create a file named .env next to this executable, containing:' + sLineBreak + sLineBreak +
      '    ' + API_KEY_SETTING + '=ew_win_your_key_here' + sLineBreak + sLineBreak +
      'That folder is gitignored, so the key stays out of the repository.' + sLineBreak +
      'Get your API key from: https://exewatch.com');
    Application.Terminate;
    Exit;
  end;

  // InitializeExeWatch(ApiKey, 'SampleCustomer') is enough; the config record
  // is used here only to set the OPTIONAL event filter (see BeforeSend above).
  Config := TExeWatchConfig.Create(ApiKey, 'SampleCustomer');
  Config.OnBeforeSend := BeforeSend;
  InitializeExeWatch(Config);

  // OPTIONAL — Get notified when the SDK encounters an error (e.g. network failure).
  // Useful for debugging integration issues. You can safely omit this in production.
  EW.OnError := OnEWError;

  EW.OnLogsSent := OnEWLogSent;

  // OPTIONAL — Attach custom key-value pairs to the device info sent to ExeWatch.
  // Use this to tag the environment, build variant, feature flags, etc.
  // Call SetCustomDeviceInfo() as many times as needed, then SendCustomDeviceInfo()
  // once to transmit them all.
  EW.SetCustomDeviceInfo('env', 'staging');
  EW.SetCustomDeviceInfo('sample', 'DelphiVCL');
  EW.SendCustomDeviceInfo;

  // OPTIONAL — Register periodic gauges. The SDK calls these anonymous functions
  // automatically every 30 seconds (configurable via Config.GaugeSamplingIntervalSec)
  // and sends the returned values as gauge metrics. Use this for values you want
  // to monitor continuously without placing manual RecordGauge calls everywhere.
  // The callbacks run on a background thread — keep them fast and thread-safe.
  // You can register up to 20 periodic gauges.
  EW.RegisterPeriodicGauge('memory_mb',
    function: Double
    begin
      Result := GetWorkingSetMB;
    end, 'system');

  EW.RegisterPeriodicGauge('disk_free_gb',
    function: Double
    begin
      Result := GetDiskFreeGB;
    end, 'system');

  Log('ExeWatch initialized - SDK v' + EXEWATCH_SDK_VERSION);
end;

{ Helper — writes a timestamped line to the local activity log (Memo). }
procedure TMainForm.Log(const AMessage: string);
begin
  Memo1.Lines.Add(FormatDateTime('hh:nn:ss', Now) + '  ' + AMessage);
end;

{ Called by the SDK when something goes wrong internally (network errors, etc.) }
procedure TMainForm.OnEWError(const ErrorMessage: string);
begin
  Log('SDK ERROR: ' + ErrorMessage);
end;

procedure TMainForm.OnEWLogSent(AAcceptedCount, ARejectedCount: Integer);
begin
  Log('Events sent --> Accepted: ' + AAcceptedCount.ToString + ' - Rejected: ' + ARejectedCount.ToString);
end;

{ ============================================================================
  LOGGING — The core feature.

  Five severity levels, from least to most critical:
    EW.Debug   — fine-grained diagnostic info (hidden in dashboard by default)
    EW.Info    — normal operational events
    EW.Warning — unexpected situations that are not errors
    EW.Error   — failures that affect functionality
    EW.Fatal   — critical failures, app cannot continue

  All methods accept:
    - AMessage : the log text
    - ATag     : OPTIONAL grouping label (default 'main'). Use tags to filter
                 logs in the dashboard (e.g. 'auth', 'billing', 'db').

  Format-style overloads are also available:
    EW.Info('User %s logged in from %s', [UserName, IP], 'auth');

  Logs are buffered to disk first (crash-safe), then shipped to ExeWatch
  in the background every 5 seconds.
  ============================================================================ }
procedure TMainForm.btnDebugClick(Sender: TObject);
begin
  EW.Debug('This is a DEBUG message', 'sample');
  Log('[DEBUG] Sent debug log');
end;

procedure TMainForm.btnInfoClick(Sender: TObject);
begin
  EW.Info('This is an INFO message', 'sample');
  Log('[INFO] Sent info log');
end;

procedure TMainForm.btnWarningClick(Sender: TObject);
begin
  EW.Warning('This is a WARNING message', 'sample');
  Log('[WARNING] Sent warning log');
end;

procedure TMainForm.btnErrorClick(Sender: TObject);
begin
  EW.Error('This is an ERROR message', 'sample');
  Log('[ERROR] Sent error log');
end;

procedure TMainForm.btnFatalClick(Sender: TObject);
begin
  EW.Fatal('This is a FATAL message', 'sample');
  Log('[FATAL] Sent fatal log');
end;

{ ============================================================================
  TIMING — Measure how long operations take.

  Wrap any operation between StartTiming / EndTiming:
    EW.StartTiming('operation_id', 'optional_tag');
    // ... your code ...
    Elapsed := EW.EndTiming('operation_id');

  - The operation_id links the start/end pair. Use descriptive names like
    'db_query', 'generate_report', 'api_call'.
  - EndTiming returns the elapsed time in milliseconds (-1 if id not found).
  - The SDK sends a timing event to ExeWatch with Avg/Min/Max/P95 stats.
  - Timings are LIFO (stack-based), so nested timings are supported.
  - You can also call EW.EndTiming() without an id to end the last started timing.
  - Use EW.CancelTiming('id') to discard a timing without sending it.
  ============================================================================ }
procedure TMainForm.btnTimingClick(Sender: TObject);
begin
  for var I := 0 to 3 + Random(4) do
  begin
    var Duration := 100 + Random(1500);
    const Operations = ['Customers Query', 'Invoices Aggregate', 'Create Reports'];
    var TimingID := Operations[Random(Length(Operations))];

    Log('Timing started: Executing ' + TimingID + ' - simulating ' + Duration.ToString + ' ms operation...');

    EW.StartTiming(TimingID, 'sample');
    try
      Sleep(Duration);  // Simulates a real operation (e.g. DB query, API call)
      if Random(10) > 7 then //Simulates an error
        raise Exception.Create('Some Error Occurred');
      EW.EndTiming(TimingID);
      Log('Success');
    except
      on E: Exception do
      begin
        EW.EndTiming(TimingID, nil, False);
        Log('Failed');
        raise;
      end;
    end;
  end;
end;

{ ============================================================================
  BREADCRUMBS + ERROR — Capture a trail of events leading up to an error.

  Breadcrumbs are short messages that record what the user/app was doing
  before an error occurred. They give you context to understand the error
  without needing to reproduce it.

    EW.AddBreadcrumb('message', 'category');

  - The SDK keeps the last 20 breadcrumbs (older ones are dropped).
  - Breadcrumbs are automatically attached to the NEXT error/fatal event.
  - After the error is sent, call EW.ClearBreadcrumbs to reset the trail.
  - Categories are free-form strings. Common ones: 'navigation', 'ui',
    'user', 'http', 'db', 'system'.

  ErrorWithException is a convenience method that logs an exception at
  Error level, including the exception class name and message as extra data.
  ============================================================================ }
procedure TMainForm.btnBreadcrumbsErrorClick(Sender: TObject);
begin
  // Add breadcrumbs to record what happened before the error
  EW.AddBreadcrumb('User opened customer details', 'navigation');
  Log('Breadcrumb: User opened customer details');

  EW.AddBreadcrumb('Edited billing address', 'user');
  Log('Breadcrumb: Edited billing address');

  EW.AddBreadcrumb('Clicked Save', 'ui');
  Log('Breadcrumb: Clicked Save');

  // Simulate an exception — the breadcrumbs above will be attached to this error
  raise Exception.Create('Save failed: invalid postal code');

  EW.ClearBreadcrumbs;
end;

{ ============================================================================
  USER IDENTITY — OPTIONAL. Track which user triggered events.

  Call EW.SetUser once (e.g. after login). All subsequent logs, errors,
  and timings will include this user's info, so you can search by user
  in the ExeWatch dashboard.

    EW.SetUser('user-id', 'email', 'display-name');

  - Only the id is required; email and name are optional.
  - Call EW.ClearUser on logout.
  - User info is included in all events until cleared.
  ============================================================================ }
procedure TMainForm.btnSetUserClick(Sender: TObject);
begin
  EW.SetUser('user-42', 'jane@example.com', 'Jane Doe');
  // Send a log so you can immediately verify in the dashboard that
  // this event carries the user identity we just set.
  EW.Info('User identity configured', 'sample');
  Log('User set - id: user-42, email: jane@example.com, name: Jane Doe');
  Log('Sent a log - open the dashboard and check that this event includes the user');
end;

procedure TMainForm.btnSingleTimingClick(Sender: TObject);
begin
  var Duration := 100 + Random(1500);
  Log('Timing started: Operation [Billing] simulating ' + Duration.ToString + ' ms operation...');



  EW.StartTiming('Billing', 'billing');
  try
    Sleep(Duration);  // Simulates a real operation (e.g. DB query, API call)
    //do somtehing
    EW.EndTiming('Billing');
    Log('Success');
  except
    on E: Exception do
    begin
      EW.EndTiming('Billing', nil, False);
      Log('Failed');
      raise;
    end;
  end;
end;

procedure TMainForm.btnClearUserClick(Sender: TObject);
begin
  EW.ClearUser;
  EW.Info('User identity cleared', 'sample');
  Log('User cleared');
  Log('Sent a log - open the dashboard and verify this event has no user');
end;

procedure TMainForm.btnCounter3Click(Sender: TObject);
begin
  EW.IncrementCounter('orders.billed', 1, 'wharehouse');
  Log('Counter incremented');
end;

{ ============================================================================
  TAGS — OPTIONAL. Attach key-value metadata to all subsequent events.

  Tags are global — once set, they are included in every log, error, and
  timing until removed. Use them for cross-cutting context like environment,
  feature flags, A/B test groups, etc.

    EW.SetTag('key', 'value');     — set one tag
    EW.RemoveTag('key');           — remove one tag
    EW.ClearTags;                  — remove all tags
  ============================================================================ }
procedure TMainForm.btnSetTagsClick(Sender: TObject);
begin
  EW.SetTag('environment', 'staging');
  EW.SetTag('feature_flag', 'new_checkout');
  // Send a log so you can immediately verify in the dashboard that
  // this event carries the tags we just set.
  EW.Info('Tags configured - this event carries the additional tags', 'sample');
  Log('Tags set - environment=staging, feature_flag=new_checkout');
  Log('Sent a log - open the dashboard and check that this event includes the tags');
end;

procedure TMainForm.btnClearTagsClick(Sender: TObject);
begin
  EW.ClearTags;
  EW.Info('Tags cleared - this event has no tags', 'sample');
  Log('Tags cleared');
  Log('Sent a log - open the dashboard and verify this event has no tags');
end;

{ ============================================================================
  METRICS — OPTIONAL. Track counters and gauges.

  COUNTERS — cumulative values that only go up.
    EW.IncrementCounter('name', value, 'tag');
    value defaults to 1.0, tag defaults to ''.

    Real-world examples:
      EW.IncrementCounter('invoices_generated');        // +1 every time
      EW.IncrementCounter('emails_sent', 1, 'notify');  // tagged by subsystem
      EW.IncrementCounter('items_exported', BatchSize); // +N per batch
      EW.IncrementCounter('login_failures', 1, 'auth'); // track security events
      EW.IncrementCounter('cache_hits');                 // measure cache effectiveness
      EW.IncrementCounter('api_calls', 1, 'rest');       // count external API usage

  GAUGES — point-in-time values that go up and down.
    EW.RecordGauge('name', value, 'tag');

    Real-world examples:
      EW.RecordGauge('active_users', GetActiveUserCount);          // who's online now
      EW.RecordGauge('pending_orders', OrderQueue.Count);          // queue depth
      EW.RecordGauge('memory_mb', GetProcessMemoryMB, 'system');   // resource usage
      EW.RecordGauge('db_pool_used', Pool.ActiveCount, 'db');      // connection pool
      EW.RecordGauge('disk_free_gb', GetDiskFreeGB('C'), 'infra'); // disk monitoring
      EW.RecordGauge('cart_total_eur', Cart.Total, 'ecommerce');   // business metric

  PERIODIC GAUGES — auto-sampled on a background timer.
    EW.RegisterPeriodicGauge('name', callback, 'tag');
    The callback is called every GaugeSamplingIntervalSec (default 30s).
    Use this for values you want to monitor continuously without manual calls.

    Real-world examples:
      EW.RegisterPeriodicGauge('memory_mb',
        function: Double begin Result := GetProcessMemoryMB end, 'system');
      EW.RegisterPeriodicGauge('thread_count',
        function: Double begin Result := TThread.CurrentThread.ThreadID end, 'system');

  - Metrics are pre-aggregated in memory and flushed to ExeWatch every
    60 seconds (counters as sum, gauges as min/max/avg/last).
  - In the dashboard you get charts with trends, min, max, avg, and last value.
  ============================================================================ }
procedure TMainForm.btnIncrementCounter1Click(Sender: TObject);
begin
  // IncrementCounter adds to the running total for this metric name.
  // The value parameter (default 1) is the amount to add.
  EW.IncrementCounter('orders.new', 1, 'wharehouse');
  Log('Counter incremented');
end;

procedure TMainForm.btnIncrementCounter2Click(Sender: TObject);
begin
  // IncrementCounter adds to the running total for this metric name.
  // The value parameter (default 1) is the amount to add.
  EW.IncrementCounter('orders.shipped', 1, 'sample');
  Log('Counter incremented');
end;

procedure TMainForm.btnRecordGaugeClick(Sender: TObject);
var
  Items: Integer;
begin
  Items := 1 + Random(10);
  // RecordGauge records a snapshot value. The SDK tracks min/max/avg/last
  // across all recordings within the 60-second flush window.
  EW.RecordGauge('cart_items', Items, 'sample');
  Log('Gauge recorded - cart_items = ' + Items.ToString);
end;

{ ============================================================================
  THREAD SAFETY — Concurrent timings with the same id.

  Realistic scenario: a VCL app hosts a TCP server; every incoming request
  is processed on its own TThread; each worker measures the same logical
  operation via EW.StartTiming('process_request'). Before v0.21.x the
  pending-timings dictionary was process-global, so two concurrent workers
  collided on 'process_request' and one of them had its entry auto-closed
  by the other.

  From v0.21.x the dictionary is per-thread: each worker gets its own slot
  and measures its own duration. The timing_id stays the same across
  threads, so the dashboard keeps aggregating (Avg / Min / Max / P95) under
  a single name.

  The button below spawns 8 threads that all call StartTiming with the
  SAME id, released simultaneously via a TEvent gate. Every thread should
  report a positive duration.
  ============================================================================ }

type
  TConcurrentTimingWorker = class(TThread)
  private
    FTimingId: string;
    FWorkMs: Integer;
    FGate: TEvent;
    FDuration: Double;
    FEndedOk: Boolean;
  protected
    procedure Execute; override;
  public
    constructor Create(const ATimingId: string; AWorkMs: Integer; AGate: TEvent);
    property Duration: Double read FDuration;
    property EndedOk: Boolean read FEndedOk;
  end;

constructor TConcurrentTimingWorker.Create(const ATimingId: string;
  AWorkMs: Integer; AGate: TEvent);
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FTimingId := ATimingId;
  FWorkMs := AWorkMs;
  FGate := AGate;
  FDuration := -1;
  FEndedOk := False;
end;

procedure TConcurrentTimingWorker.Execute;
begin
  // All workers wait on the gate so they start timing as close together as
  // possible — this is what makes the old process-global collision
  // observable; without the gate the first thread could finish before the
  // second even begins.
  FGate.WaitFor(INFINITE);
  EW.StartTiming(FTimingId, 'concurrent-demo');
  Sleep(FWorkMs);
  FDuration := EW.EndTiming(FTimingId);
  FEndedOk := FDuration > 0;
end;

procedure TMainForm.btnConcurrentTimingsClick(Sender: TObject);
const
  THREAD_COUNT = 8;
  TIMING_ID = 'process_request';
var
  Gate: TEvent;
  Workers: array of TConcurrentTimingWorker;
  I, OkCount: Integer;
begin
  Log('-- Concurrent Timings demo --');
  Log(Format('Spawning %d threads that all call EW.StartTiming(%s)',
    [THREAD_COUNT, QuotedStr(TIMING_ID)]));

  Gate := TEvent.Create(nil, True, False, '');
  try
    SetLength(Workers, THREAD_COUNT);
    for I := 0 to THREAD_COUNT - 1 do
    begin
      Workers[I] := TConcurrentTimingWorker.Create(TIMING_ID, 50 + I * 10, Gate);
      Workers[I].Start;
    end;

    // Release all workers simultaneously to maximise the race window
    Gate.SetEvent;

    OkCount := 0;
    for I := 0 to THREAD_COUNT - 1 do
    begin
      Workers[I].WaitFor;
      if Workers[I].EndedOk then
      begin
        Inc(OkCount);
        Log(Format('  thread #%d: %.1f ms', [I, Workers[I].Duration]));
      end
      else
        Log(Format('  thread #%d: LOST (old process-global collision)', [I]));
      Workers[I].Free;
    end;
    Log(Format('%d/%d threads measured their own timing.', [OkCount, THREAD_COUNT]));
    Log(Format('Dashboard aggregates them all under a single ''%s'' operation.', [TIMING_ID]));
  finally
    Gate.Free;
  end;
end;

{ ============================================================================
  NESTED TRACE — profiler-style tree of nested timings.

  StartTrace opens a NAMED ROOT. Every EW.StartTiming/EndTiming you call before
  EW.EndTrace nests UNDER it (on the same thread), so the dashboard can show the
  whole operation as a waterfall: which sub-step took the time, and how often a
  step ran.

    EW.StartTrace('GenerateInvoiceReport');
      EW.StartTiming('LoadCustomers'); ... EW.EndTiming('LoadCustomers');
      // a loop: the same id repeated is merged into one node with a count
      for ... EW.StartTiming('RenderRow'); ... EW.EndTiming('RenderRow');
    EW.EndTrace;

  - Single-thread / synchronous: a timing started on another thread is NOT part
    of the trace (measuring across threads would just capture scheduling noise).
  - In the dashboard log list the root shows a trace badge — click it to open
    the waterfall. Child steps do not clutter the list.
  ============================================================================ }
procedure TMainForm.btnNestedTraceClick(Sender: TObject);
var
  TraceId: string;
  Total: Double;
  I: Integer;
begin
  Log('-- Nested Trace demo (profiler-style tree) --');

  // Open the named root. Returns the trace id (handy for correlation/logging).
  TraceId := EW.StartTrace('GenerateInvoiceReport');
  Log('Trace started: GenerateInvoiceReport (' + TraceId + ')');
  try
    // Step 1 — a child span.
    EW.StartTiming('LoadCustomers', 'db');
    Sleep(40);
    EW.EndTiming('LoadCustomers');

    // Step 2 — a loop. The same 'RenderRow' id runs many times; the dashboard
    // merges these siblings into ONE node showing the count + avg/min/max,
    // exactly like a real profiler call tree.
    EW.StartTiming('Transform', 'cpu');
    for I := 1 to 5 do
    begin
      EW.StartTiming('RenderRow', 'cpu');
      Sleep(10 + Random(15));
      EW.EndTiming('RenderRow');
    end;
    EW.EndTiming('Transform');

    // Step 3 — a grandchild (Flush nested inside WriteFile) to show real depth.
    EW.StartTiming('WriteFile', 'io');
    Sleep(20);
    EW.StartTiming('Flush', 'io');
    Sleep(15);
    EW.EndTiming('Flush');
    EW.EndTiming('WriteFile');

    Total := EW.EndTrace;  // closes the root and ships the whole tree
    Log(Format('Trace finished in %.0f ms.', [Total]));
    Log('Open the dashboard log list and click the "GenerateInvoiceReport" trace');
    Log('badge to see the waterfall (RenderRow appears once, with x5).');
  except
    on E: Exception do
    begin
      EW.EndTrace;  // always close the trace, even on failure
      Log('Trace failed: ' + E.Message);
    end;
  end;
end;

{ ============================================================================
  EVENT FILTER: the three rules of BeforeSend, one button each.
  ============================================================================ }

procedure TMainForm.btnValidationErrorClick(Sender: TObject);
begin
  // Raised like any input check in a real form. The VCL hook records it as an
  // Error and shows the usual message box; BeforeSend turns it into a Warning.
  Log('Raising EValidationError: the dashboard shows it as a Warning');
  raise EValidationError.Create('Item code not found');
end;

procedure TMainForm.btnNoisyTagClick(Sender: TObject);
begin
  EW.Warning('Cache miss on a cold start', 'noise');
  Log('Warning with tag "noise" written: BeforeSend discards it, nothing is sent');
end;

procedure TMainForm.btnSensitiveDataClick(Sender: TObject);
var
  Extra: TJSONObject;
begin
  Extra := TJSONObject.Create;
  Extra.AddPair('order_id', '1042');
  Extra.AddPair('card_number', '0000 0000 0000 0000');
  // Log takes ownership of Extra and frees it.
  EW.Log(llInfo, 'Payment accepted', 'payments', Extra);
  Log('Info "Payment accepted" sent with order_id only: BeforeSend removed card_number');
end;

{ Clear Log }

procedure TMainForm.btnClearLogClick(Sender: TObject);
begin
  Memo1.Clear;
end;

end.
