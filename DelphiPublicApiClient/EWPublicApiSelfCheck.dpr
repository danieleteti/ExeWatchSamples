{ *******************************************************************************
  Self-check for ExeWatchPublicApiClient.pas - runs without network.

  A subclass replaces Send and Wait: Send replays canned responses (shaped like
  the real API schemas) and records the URLs asked for, Wait records how long
  the client would have slept. Exit code 0 = every check passed.
******************************************************************************* }
program EWPublicApiSelfCheck;

{$APPTYPE CONSOLE}

uses
  System.SysUtils,
  System.Classes,
  System.IOUtils,
  System.DateUtils,
  System.Generics.Collections,
  ExeWatchPublicApiClient in 'ExeWatchPublicApiClient.pas';

const
  FAKE_KEY = 'ew_api_selfcheck_not_a_real_key';
  APP_ID = '6f1c2b8e-0d4a-4c1e-9a52-3b7e8f9d0a11';

type
  TFakeApi = class(TExeWatchPublicApi)
  private
    FResponses: TQueue<TEWApiResponse>;
  protected
    function Send(const AUrl: string): TEWApiResponse; override;
    procedure Wait(ASeconds: Integer); override;
  public
    Urls: TStringList;
    Waits: TList<Integer>;
    constructor Create;
    destructor Destroy; override;
    procedure Reply(AStatus: Integer; const ABody: string; const ARetryAfter: string = '');
  end;

var
  Failures: Integer = 0;

constructor TFakeApi.Create;
begin
  inherited Create(FAKE_KEY, 'https://api.example.invalid/v1/');
  FResponses := TQueue<TEWApiResponse>.Create;
  Urls := TStringList.Create;
  Waits := TList<Integer>.Create;
end;

destructor TFakeApi.Destroy;
begin
  Waits.Free;
  Urls.Free;
  FResponses.Free;
  inherited;
end;

procedure TFakeApi.Reply(AStatus: Integer; const ABody, ARetryAfter: string);
var
  Response: TEWApiResponse;
begin
  Response.StatusCode := AStatus;
  Response.Body := ABody;
  Response.RetryAfter := ARetryAfter;
  FResponses.Enqueue(Response);
end;

function TFakeApi.Send(const AUrl: string): TEWApiResponse;
begin
  Urls.Add(AUrl);
  if FResponses.Count = 0 then
    raise Exception.Create('Unexpected request: ' + AUrl);
  Result := FResponses.Dequeue;
end;

procedure TFakeApi.Wait(ASeconds: Integer);
begin
  Waits.Add(ASeconds);
end;

procedure Check(ACondition: Boolean; const AWhat: string);
begin
  if ACondition then
    Writeln('  ok    ', AWhat)
  else
  begin
    Writeln('  FAIL  ', AWhat);
    Inc(Failures);
  end;
end;

function LogEventJson(const AId, AMessage, AServerTs: string): string;
begin
  // Every field of schemas.LogEvent, nullable ones included.
  Result := '{"id":"' + AId + '","level":"error","message":"' + AMessage + '","tag":"billing",' +
    '"client_timestamp":"2026-10-14T08:15:42.123456Z","server_timestamp":"' + AServerTs + '",' +
    '"thread_id":null,"session_id":null,"extra_data":{"order":42,"items":[1,2]},' +
    '"customer_external_id":"ACME","customer_name":null,' +
    '"device_external_id":"PC-01","device_hostname":"WS-ACCOUNTING"}';
end;

procedure CheckApplications;
var
  Api: TFakeApi;
  Apps: TArray<TEWApplication>;
begin
  Writeln('GET /applications');
  Api := TFakeApi.Create;
  try
    Api.Reply(200, '{"items":[' +
      '{"id":"' + APP_ID + '","name":"Cash Desk","description":null,"platform":"windows",' +
      '"sdk_type":"delphi","is_active":true,"created_at":"2026-01-05T10:00:00Z"},' +
      '{"id":"9a0b","name":"Web Shop","description":"public site","platform":"web",' +
      '"sdk_type":"javascript","is_active":false,"created_at":"2026-02-01T00:00:00.5Z"}]}');
    Apps := Api.GetApplications;
    Check(Api.Urls[0] = 'https://api.example.invalid/v1/applications', 'trailing slash of base URL dropped');
    Check(Length(Apps) = 2, 'two applications parsed');
    Check((Apps[0].Id = APP_ID) and (Apps[0].Name = 'Cash Desk') and Apps[0].IsActive, 'first application');
    Check((Apps[1].PlatformName = 'web') and not Apps[1].IsActive, 'second application, inactive');
  finally
    Api.Free;
  end;
end;

procedure CheckSearchLogs;
var
  Api: TFakeApi;
  Page: TEWLogPage;
begin
  Writeln('GET /logs (offset paging)');
  Api := TFakeApi.Create;
  try
    Api.Reply(200, '{"items":[' + LogEventJson('e1', 'Payment failed', '2026-10-14T08:15:43Z') +
      '],"has_more":true,"next_offset":21}');
    Page := Api.SearchLogs(APP_ID, 'error', 20, 20);
    Check(Api.Urls[0] = 'https://api.example.invalid/v1/applications/' + APP_ID +
      '/logs?limit=20&offset=20&level=error', 'query string: ' + Api.Urls[0]);
    Check(Length(Page.Items) = 1, 'one event parsed');
    Check(Page.HasMore and (Page.NextOffset = 21), 'has_more and next_offset');
    Check((Page.Items[0].Message = 'Payment failed') and (Page.Items[0].DeviceHostname = 'WS-ACCOUNTING') and
      (Page.Items[0].CustomerExternalId = 'ACME'), 'event fields');
    Check(Page.Items[0].ClientTimestamp = EncodeDateTime(2026, 10, 14, 8, 15, 42, 123),
      'microsecond timestamp parsed as UTC: ' + DateToISO8601(Page.Items[0].ClientTimestamp));
  finally
    Api.Free;
  end;
end;

procedure CheckSeries;
var
  Api: TFakeApi;
  Points: TArray<TEWSeriesPoint>;
begin
  Writeln('GET /metrics/series');
  Api := TFakeApi.Create;
  try
    Api.Reply(200, '{"items":[' +
      '{"bucket_start":"2026-10-14T08:00:00Z","value":512.5,"min_value":null,"max_value":null,' +
      '"avg_value":null,"sample_count":3},' +
      '{"bucket_start":"2026-10-14T08:15:00Z","value":7,"min_value":1.0,"max_value":9.0,' +
      '"avg_value":4.5,"sample_count":12}]}');
    Points := Api.GetMetricSeries(APP_ID, 'disk+net used', 'gauge');
    // A space may travel as + in a query string; a real + must not.
    Check(Pos('/metrics/series?name=disk%2Bnet+used&type=gauge&time_range=24h', Api.Urls[0]) > 0,
      'name is URL-encoded: ' + Api.Urls[0]);
    Check(Length(Points) = 2, 'two points');
    Check((Points[0].Value = 512.5) and (Points[0].SampleCount = 3), 'decimal value, nulls tolerated');
    Check(Points[1].Value = 7, 'integer value read as a number');
  finally
    Api.Free;
  end;
end;

procedure CheckExport;
var
  Api: TFakeApi;
  Folder, OutputFile, CursorFile: string;
  Lines: TArray<string>;
  Count: Integer;
begin
  Writeln('GET /logs/export (cursor saved to a file, resumed on the next run)');
  Folder := TPath.Combine(TPath.GetTempPath, 'EWPublicApiSelfCheck');
  TDirectory.CreateDirectory(Folder);
  OutputFile := TPath.Combine(Folder, 'logs.jsonl');
  CursorFile := TPath.Combine(Folder, 'logs.cursor');
  DeleteFile(OutputFile);
  DeleteFile(CursorFile);

  // Run 1: two pages, the second ends the backlog.
  Api := TFakeApi.Create;
  try
    Api.Reply(200, '{"items":[' + LogEventJson('e1', 'one', '2026-10-01T00:00:01Z') + ',' +
      LogEventJson('e2', 'two', '2026-10-01T00:00:02Z') + '],"has_more":true,"next_cursor":"CUR_A"}');
    // A quiet stretch: an empty page that still says has_more.
    Api.Reply(200, '{"items":[],"has_more":true,"next_cursor":"CUR_B"}');
    Api.Reply(200, '{"items":[' + LogEventJson('e3', 'tr\u00e8s', '2026-10-09T00:00:00Z') +
      '],"has_more":false,"next_cursor":"CUR_C"}');
    Count := Api.ExportLogs(APP_ID, EncodeDateTime(2026, 10, 1, 0, 0, 0, 0), OutputFile, CursorFile);
    Check(Count = 3, 'three events written');
    Check(Api.Urls.Count = 3, 'kept going through the empty page');
    Check(Pos('/logs/export?since=2026-10-01T00%3A00%3A00.000Z', Api.Urls[0]) > 0,
      'first call uses since: ' + Api.Urls[0]);
    Check((Pos('?cursor=CUR_A', Api.Urls[1]) > 0) and (Pos('since=', Api.Urls[1]) = 0),
      'second call uses the cursor and not since');
    Check(Trim(TFile.ReadAllText(CursorFile)) = 'CUR_C', 'last next_cursor saved');
  finally
    Api.Free;
  end;
  Lines := TFile.ReadAllLines(OutputFile, TEncoding.UTF8);
  Check(Length(Lines) = 3, 'three JSON lines in the file');
  Check(TFile.ReadAllBytes(OutputFile)[0] = Ord('{'), 'no BOM before the first line');
  Check(Pos('"id":"e3"', Lines[2]) > 0, 'events in arrival order');

  // Run 2: resumes from the saved cursor, ignores since, nothing new.
  Api := TFakeApi.Create;
  try
    Api.Reply(200, '{"items":[],"has_more":false,"next_cursor":"CUR_C"}');
    Count := Api.ExportLogs(APP_ID, Now, OutputFile, CursorFile);
    Check(Count = 0, 'second run: nothing new');
    Check(Pos('?cursor=CUR_C', Api.Urls[0]) > 0, 'second run resumes from the saved cursor');
  finally
    Api.Free;
  end;

  // Run 3: a page fails half way. What was written stays, with its cursor.
  Api := TFakeApi.Create;
  try
    Api.Reply(200, '{"items":[' + LogEventJson('e4', 'four', '2026-10-10T00:00:00Z') +
      '],"has_more":true,"next_cursor":"CUR_D"}');
    Api.Reply(504, '{"error":"query_timeout","detail":"Query took too long; narrow the time range."}');
    try
      Api.ExportLogs(APP_ID, Now, OutputFile, CursorFile);
      Check(False, '504 raises');
    except
      on E: EExeWatchApiError do
        Check(E.StatusCode = 504, '504 raises');
    end;
    Check(Trim(TFile.ReadAllText(CursorFile)) = 'CUR_D', 'cursor of the last written page kept');
    Check(Length(TFile.ReadAllLines(OutputFile, TEncoding.UTF8)) = 4, 'its event is in the file');
  finally
    Api.Free;
  end;
  TDirectory.Delete(Folder, True);
end;

procedure CheckRetries;
var
  Api: TFakeApi;
  I: Integer;
begin
  Writeln('429 / 503: wait Retry-After and retry');
  Api := TFakeApi.Create;
  try
    Api.Reply(429, '{"error":"rate_limited","detail":"Request limit reached for this account."}', '7');
    Api.Reply(503, '{"error":"busy","detail":"The API is busy. Retry shortly."}');
    Api.Reply(200, '{"items":[]}');
    Api.GetApplications;
    Check(Api.Urls.Count = 3, 'three attempts');
    Check((Api.Waits.Count = 2) and (Api.Waits[0] = 7), 'waited Retry-After = 7 s');
    Check(Api.Waits[1] = EW_API_DEFAULT_RETRY_AFTER_SEC, 'no Retry-After: default wait');
  finally
    Api.Free;
  end;

  Api := TFakeApi.Create;
  try
    for I := 1 to EW_API_MAX_ATTEMPTS do
      Api.Reply(429, '{"error":"rate_limited","detail":"Database time limit reached."}', '1');
    try
      Api.GetApplications;
      Check(False, 'gives up after the last attempt');
    except
      on E: EExeWatchApiError do
        Check((E.StatusCode = 429) and (Api.Urls.Count = EW_API_MAX_ATTEMPTS) and
          (E.Detail = 'Database time limit reached.'), 'gives up after the last attempt, with the detail');
    end;
  finally
    Api.Free;
  end;
end;

procedure CheckErrors;
var
  Api: TFakeApi;
begin
  Writeln('Errors that are not retried');
  Api := TFakeApi.Create;
  try
    Api.Reply(422, '{"detail":[{"type":"uuid_parsing","loc":["path","app_id"],"msg":"Input should be a valid UUID"}]}');
    try
      Api.GetMetrics('not-a-uuid');
      Check(False, '422 raises');
    except
      on E: EExeWatchApiError do
        Check((E.StatusCode = 422) and (Pos('valid UUID', E.Detail) > 0) and (Api.Waits.Count = 0),
          '422 with a list as detail keeps it readable: ' + E.Detail);
    end;

    Api.Reply(401, '{"error":"invalid_key","detail":"Unknown API key."}');
    try
      Api.GetApplications;
      Check(False, '401 raises');
    except
      on E: EExeWatchApiError do
        Check((E.ErrorCode = 'invalid_key') and (E.Detail = 'Unknown API key.'), '401 error and detail');
    end;

    Api.Reply(502, '<html>Bad Gateway</html>');
    try
      Api.GetApplications;
      Check(False, 'non-JSON error raises');
    except
      on E: EExeWatchApiError do
        Check((E.StatusCode = 502) and (E.ErrorCode = 'http_502'), 'non-JSON error body tolerated');
    end;
  finally
    Api.Free;
  end;
end;

procedure CheckConstructor;

  function Rejected(const AKey, ABaseUrl: string): Boolean;
  begin
    Result := False;
    try
      TExeWatchPublicApi.Create(AKey, ABaseUrl).Free;
    except
      on EArgumentException do
        Result := True;
    end;
  end;

begin
  Writeln('Key and base URL checks');
  Check(Rejected('ew_win_this_is_an_ingest_key_placeholder', EW_API_DEFAULT_BASE_URL), 'an ingest key is refused'); // exewatch:allow-secret (placeholder, not a key)
  Check(Rejected(FAKE_KEY, 'http://api.example.com/v1'), 'plain http to a remote host is refused');
  Check(not Rejected(FAKE_KEY, 'http://localhost:8003/v1'), 'plain http to localhost is accepted');
  Check(not Rejected(FAKE_KEY, EW_API_DEFAULT_BASE_URL), 'the default base URL is accepted');
end;

begin
  try
    CheckConstructor;
    CheckApplications;
    CheckSearchLogs;
    CheckSeries;
    CheckExport;
    CheckRetries;
    CheckErrors;
  except
    on E: Exception do
    begin
      Writeln('  CRASH ', E.ClassName, ': ', E.Message);
      Inc(Failures);
    end;
  end;
  Writeln;
  if Failures = 0 then
    Writeln('All checks passed.')
  else
    Writeln(Failures, ' check(s) FAILED.');
  ExitCode := Ord(Failures > 0);
end.
