{ *******************************************************************************
  ExeWatch public read API - a small Delphi client

  Reads your own data back from https://api.exewatch.com/v1/ with an account
  API key (ew_api_...). No UI in here: copy this unit into your own tool.

  The account key reads ALL the data of the account. Use it in your own
  servers, scripts and internal tools. Never put it inside an application you
  ship to your customers, and never in a web page.

  What the unit shows:
    - the Authorization: Bearer header (the key is never put in the URL);
    - JSON responses turned into plain records;
    - offset paging (has_more / next_offset) on /logs;
    - cursor paging on /logs/export, with the cursor saved to a file so the
      next run resumes where the last one stopped;
    - 429 and 503: wait Retry-After seconds, then retry;
    - every other error raised as EExeWatchApiError with the server's
      "error" and "detail" fields.
******************************************************************************* }
unit ExeWatchPublicApiClient;

interface

uses
  System.SysUtils,
  System.JSON,
  System.Net.HttpClient;

const
  EW_API_DEFAULT_BASE_URL = 'https://api.exewatch.com/v1';
  EW_API_KEY_PREFIX = 'ew_api_';
  // How many times one request is tried when the API answers 429 or 503.
  EW_API_MAX_ATTEMPTS = 5;
  // Used when a 429/503 arrives without a readable Retry-After header.
  EW_API_DEFAULT_RETRY_AFTER_SEC = 15;

type
  /// <summary>
  ///   An error answered by the API. ErrorCode and Detail come from the JSON
  ///   body {"error": "...", "detail": "..."}; Detail tells you what to change.
  /// </summary>
  EExeWatchApiError = class(Exception)
  private
    FStatusCode: Integer;
    FErrorCode: string;
    FDetail: string;
  public
    constructor Create(AStatusCode: Integer; const AErrorCode, ADetail: string);
    property StatusCode: Integer read FStatusCode;
    property ErrorCode: string read FErrorCode;
    property Detail: string read FDetail;
  end;

  /// <summary>One raw HTTP answer. Kept as a record so tests can fake it.</summary>
  TEWApiResponse = record
    StatusCode: Integer;
    Body: string;
    RetryAfter: string;
  end;

  TEWApplication = record
    Id: string;
    Name: string;
    PlatformName: string;
    IsActive: Boolean;
  end;

  TEWLogEvent = record
    Id: string;
    Level: string;
    Message: string;
    Tag: string;
    ClientTimestamp: TDateTime; // UTC
    CustomerExternalId: string;
    DeviceHostname: string;     // empty when the SDK did not send it
  end;

  TEWLogPage = record
    Items: TArray<TEWLogEvent>;
    HasMore: Boolean;
    NextOffset: Integer;        // pass it as AOffset to read the next page
  end;

  TEWMetric = record
    Name: string;
    MetricType: string;         // 'counter' or 'gauge'
    Tag: string;
  end;

  TEWSeriesPoint = record
    BucketStart: TDateTime;     // UTC
    Value: Double;
    SampleCount: Int64;
  end;

  TExeWatchPublicApi = class
  private
    FBaseUrl: string;
    FApiKey: string;
    FHttp: THTTPClient;
    function GetJson(const APathAndQuery: string): TJSONObject;
    function AppPath(const AAppId: string): string;
  protected
    // The only two places that touch the network and the clock.
    // The self-check project overrides them to replay canned responses.
    function Send(const AUrl: string): TEWApiResponse; virtual;
    procedure Wait(ASeconds: Integer); virtual;
  public
    constructor Create(const AApiKey: string; const ABaseUrl: string = EW_API_DEFAULT_BASE_URL);
    destructor Destroy; override;

    /// <summary>GET /applications: the applications this key can see.</summary>
    function GetApplications: TArray<TEWApplication>;

    /// <summary>
    ///   GET /applications/{id}/logs, most recent first, last 24 hours.
    ///   ALevel: '' for every level, or debug/info/warning/error/fatal.
    ///   When Result.HasMore is True, call again with AOffset := Result.NextOffset.
    /// </summary>
    function SearchLogs(const AAppId, ALevel: string; ALimit: Integer = 100;
      AOffset: Integer = 0): TEWLogPage;

    /// <summary>GET /applications/{id}/metrics: metrics seen in the last 24 hours.</summary>
    function GetMetrics(const AAppId: string): TArray<TEWMetric>;

    /// <summary>
    ///   GET /applications/{id}/metrics/series. ATimeRange: 1h, 6h, 24h, 7d, 30d.
    ///   Buckets without data are simply missing.
    /// </summary>
    function GetMetricSeries(const AAppId, AName, AMetricType: string;
      const ATimeRange: string = '24h'): TArray<TEWSeriesPoint>;

    /// <summary>
    ///   Incremental pull of /applications/{id}/logs/export into a JSON Lines
    ///   file (one event per line, appended). The first run starts from
    ///   ASinceUtc; every page saves next_cursor in ACursorFile, and the
    ///   following runs resume from it and ignore ASinceUtc. Returns the
    ///   number of events written by this run.
    /// </summary>
    function ExportLogs(const AAppId: string; ASinceUtc: TDateTime;
      const AOutputFile, ACursorFile: string): Integer;
  end;

implementation

uses
  System.Classes,
  System.DateUtils,
  System.Generics.Collections,
  System.IOUtils,
  System.NetEncoding,
  System.Net.URLClient,
  System.StrUtils;

{ helpers }

function UrlEncode(const AValue: string): string;
begin
  Result := TNetEncoding.URL.Encode(AValue);
end;

/// Missing field and JSON null both read as ''.
function JsonStr(const AObj: TJSONObject; const AName: string): string;
var
  Value: TJSONValue;
begin
  Value := AObj.GetValue(AName);
  if (Value = nil) or (Value is TJSONNull) then
    Result := ''
  else
    Result := Value.Value;
end;

function JsonUtc(const AObj: TJSONObject; const AName: string): TDateTime;
begin
  // The API sends ISO 8601 in UTC, e.g. 2026-10-14T08:15:42.123456Z
  Result := ISO8601ToDate(JsonStr(AObj, AName), True);
end;

function JsonItems(const APage: TJSONObject): TJSONArray;
begin
  if not (APage.GetValue('items') is TJSONArray) then
    raise EExeWatchApiError.Create(200, 'bad_response', 'The response has no "items" array.');
  Result := TJSONArray(APage.GetValue('items'));
end;

function ErrorFromResponse(const AResponse: TEWApiResponse): EExeWatchApiError;
var
  Body: TJSONValue;
  Code, Detail: string;
  DetailValue: TJSONValue;
begin
  Code := 'http_' + IntToStr(AResponse.StatusCode);
  Detail := Copy(AResponse.Body, 1, 300);
  Body := TJSONObject.ParseJSONValue(AResponse.Body);
  try
    if Body is TJSONObject then
    begin
      if JsonStr(TJSONObject(Body), 'error') <> '' then
        Code := JsonStr(TJSONObject(Body), 'error');
      DetailValue := TJSONObject(Body).GetValue('detail');
      // ExeWatch errors carry a string. A malformed parameter (an id that is
      // not a UUID, an unknown level) is rejected before the route runs and
      // its "detail" is a list of problems: keep it as JSON text.
      if DetailValue is TJSONString then
        Detail := DetailValue.Value
      else if DetailValue <> nil then
        Detail := DetailValue.ToJSON;
    end;
  finally
    Body.Free;
  end;
  Result := EExeWatchApiError.Create(AResponse.StatusCode, Code, Detail);
end;

/// Appends text as UTF-8 without a BOM: a BOM would break the first JSON line.
procedure AppendUtf8(const AFileName, AText: string);
var
  Stream: TFileStream;
  Bytes: TBytes;
begin
  if FileExists(AFileName) then
    Stream := TFileStream.Create(AFileName, fmOpenReadWrite or fmShareDenyWrite)
  else
    Stream := TFileStream.Create(AFileName, fmCreate);
  try
    Stream.Seek(0, soEnd);
    Bytes := TEncoding.UTF8.GetBytes(AText);
    if Length(Bytes) > 0 then
      Stream.WriteBuffer(Bytes[0], Length(Bytes));
  finally
    Stream.Free;
  end;
end;

{ EExeWatchApiError }

constructor EExeWatchApiError.Create(AStatusCode: Integer; const AErrorCode, ADetail: string);
begin
  inherited CreateFmt('ExeWatch API error %d (%s): %s', [AStatusCode, AErrorCode, ADetail]);
  FStatusCode := AStatusCode;
  FErrorCode := AErrorCode;
  FDetail := ADetail;
end;

{ TExeWatchPublicApi }

constructor TExeWatchPublicApi.Create(const AApiKey, ABaseUrl: string);
var
  Host: string;
begin
  inherited Create;
  FApiKey := Trim(AApiKey);
  if not StartsStr(EW_API_KEY_PREFIX, FApiKey) then
    raise EArgumentException.Create(
      'This is not an account API key. The read API wants a key that starts with "' +
      EW_API_KEY_PREFIX + '", created by the account owner in Settings > API access. ' +
      'The ew_win_/ew_web_/... keys of your applications only send data.');

  FBaseUrl := Trim(ABaseUrl);
  while EndsStr('/', FBaseUrl) do
    Delete(FBaseUrl, Length(FBaseUrl), 1);
  // The key travels in a header: over plain http anyone on the path reads it.
  // Plain http is accepted only towards this machine, for a local publicapi.
  if not StartsText('https://', FBaseUrl) then
  begin
    Host := LowerCase(TURI.Create(FBaseUrl).Host);
    if (Host <> 'localhost') and (Host <> '127.0.0.1') then
      raise EArgumentException.Create('The base URL must use https:// (http:// only for localhost).');
  end;

  FHttp := THTTPClient.Create;
  // The API never redirects. Following a redirect could hand the
  // Authorization header to another host, so we do not.
  FHttp.HandleRedirects := False;
  FHttp.ConnectionTimeout := 15000;
  FHttp.ResponseTimeout := 60000;
end;

destructor TExeWatchPublicApi.Destroy;
begin
  FHttp.Free;
  inherited;
end;

function TExeWatchPublicApi.Send(const AUrl: string): TEWApiResponse;
var
  Response: IHTTPResponse;
begin
  Response := FHttp.Get(AUrl, nil, [
    TNetHeader.Create('Authorization', 'Bearer ' + FApiKey),
    TNetHeader.Create('Accept', 'application/json')]);
  Result.StatusCode := Response.StatusCode;
  Result.Body := Response.ContentAsString(TEncoding.UTF8);
  Result.RetryAfter := Response.HeaderValue['Retry-After'];
end;

procedure TExeWatchPublicApi.Wait(ASeconds: Integer);
begin
  Sleep(ASeconds * 1000);
end;

function TExeWatchPublicApi.AppPath(const AAppId: string): string;
begin
  Result := '/applications/' + UrlEncode(Trim(AAppId));
end;

function TExeWatchPublicApi.GetJson(const APathAndQuery: string): TJSONObject;
var
  Attempt, Seconds: Integer;
  Response: TEWApiResponse;
  Value: TJSONValue;
begin
  Result := nil;
  for Attempt := 1 to EW_API_MAX_ATTEMPTS do
  begin
    Response := Send(FBaseUrl + APathAndQuery);
    if Response.StatusCode = 200 then
    begin
      Value := TJSONObject.ParseJSONValue(Response.Body);
      if not (Value is TJSONObject) then
      begin
        Value.Free;
        raise EExeWatchApiError.Create(200, 'bad_response', 'The response is not a JSON object.');
      end;
      Exit(TJSONObject(Value));
    end;
    // 429 = an account limit was reached, 503 = the API is busy. Both are
    // temporary and both say how long to wait. Retrying sooner only burns
    // the same limit again.
    // A 504 is NOT retried: the same query would take just as long. Narrow
    // the time range or add a filter.
    if ((Response.StatusCode = 429) or (Response.StatusCode = 503)) and
      (Attempt < EW_API_MAX_ATTEMPTS) then
    begin
      Seconds := StrToIntDef(Trim(Response.RetryAfter), EW_API_DEFAULT_RETRY_AFTER_SEC);
      if Seconds < 1 then
        Seconds := 1;
      Wait(Seconds);
      Continue;
    end;
    raise ErrorFromResponse(Response);
  end;
end;

function TExeWatchPublicApi.GetApplications: TArray<TEWApplication>;
var
  Page: TJSONObject;
  Items: TJSONArray;
  Item: TJSONObject;
  I: Integer;
begin
  Page := GetJson('/applications');
  try
    Items := JsonItems(Page);
    SetLength(Result, Items.Count);
    for I := 0 to Items.Count - 1 do
    begin
      Item := Items.Items[I] as TJSONObject;
      Result[I].Id := JsonStr(Item, 'id');
      Result[I].Name := JsonStr(Item, 'name');
      Result[I].PlatformName := JsonStr(Item, 'platform');
      Result[I].IsActive := Item.GetValue('is_active') is TJSONTrue;
    end;
  finally
    Page.Free;
  end;
end;

function TExeWatchPublicApi.SearchLogs(const AAppId, ALevel: string; ALimit,
  AOffset: Integer): TEWLogPage;
var
  Query: string;
  Page: TJSONObject;
  Items: TJSONArray;
  Item: TJSONObject;
  I: Integer;
begin
  Query := Format('?limit=%d&offset=%d', [ALimit, AOffset]);
  if ALevel <> '' then
    Query := Query + '&level=' + UrlEncode(ALevel);
  Page := GetJson(AppPath(AAppId) + '/logs' + Query);
  try
    Items := JsonItems(Page);
    SetLength(Result.Items, Items.Count);
    for I := 0 to Items.Count - 1 do
    begin
      Item := Items.Items[I] as TJSONObject;
      Result.Items[I].Id := JsonStr(Item, 'id');
      Result.Items[I].Level := JsonStr(Item, 'level');
      Result.Items[I].Message := JsonStr(Item, 'message');
      Result.Items[I].Tag := JsonStr(Item, 'tag');
      Result.Items[I].ClientTimestamp := JsonUtc(Item, 'client_timestamp');
      Result.Items[I].CustomerExternalId := JsonStr(Item, 'customer_external_id');
      Result.Items[I].DeviceHostname := JsonStr(Item, 'device_hostname');
    end;
    Result.HasMore := Page.GetValue('has_more') is TJSONTrue;
    Result.NextOffset := StrToIntDef(JsonStr(Page, 'next_offset'), AOffset + Items.Count);
  finally
    Page.Free;
  end;
end;

function TExeWatchPublicApi.GetMetrics(const AAppId: string): TArray<TEWMetric>;
var
  Page: TJSONObject;
  Items: TJSONArray;
  Item: TJSONObject;
  I: Integer;
begin
  Page := GetJson(AppPath(AAppId) + '/metrics');
  try
    Items := JsonItems(Page);
    SetLength(Result, Items.Count);
    for I := 0 to Items.Count - 1 do
    begin
      Item := Items.Items[I] as TJSONObject;
      Result[I].Name := JsonStr(Item, 'name');
      Result[I].MetricType := JsonStr(Item, 'type');
      Result[I].Tag := JsonStr(Item, 'tag');
    end;
  finally
    Page.Free;
  end;
end;

function TExeWatchPublicApi.GetMetricSeries(const AAppId, AName, AMetricType,
  ATimeRange: string): TArray<TEWSeriesPoint>;
var
  Page: TJSONObject;
  Items: TJSONArray;
  Item: TJSONObject;
  I: Integer;
begin
  Page := GetJson(AppPath(AAppId) + '/metrics/series?name=' + UrlEncode(AName) +
    '&type=' + UrlEncode(AMetricType) + '&time_range=' + UrlEncode(ATimeRange));
  try
    Items := JsonItems(Page);
    SetLength(Result, Items.Count);
    for I := 0 to Items.Count - 1 do
    begin
      Item := Items.Items[I] as TJSONObject;
      Result[I].BucketStart := JsonUtc(Item, 'bucket_start');
      Result[I].Value := (Item.GetValue('value') as TJSONNumber).AsDouble;
      Result[I].SampleCount := (Item.GetValue('sample_count') as TJSONNumber).AsInt64;
    end;
  finally
    Page.Free;
  end;
end;

function TExeWatchPublicApi.ExportLogs(const AAppId: string; ASinceUtc: TDateTime;
  const AOutputFile, ACursorFile: string): Integer;
var
  Cursor, Query: string;
  Page: TJSONObject;
  Items: TJSONArray;
  Lines: TStringBuilder;
  HasMore: Boolean;
  I: Integer;
begin
  Result := 0;
  Cursor := '';
  if FileExists(ACursorFile) then
    Cursor := Trim(TFile.ReadAllText(ACursorFile));

  repeat
    // First run: since. Every later call: the cursor, never both (that is a 400).
    if Cursor <> '' then
      Query := '?cursor=' + UrlEncode(Cursor)
    else
      Query := '?since=' + UrlEncode(DateToISO8601(ASinceUtc, True));

    Page := GetJson(AppPath(AAppId) + '/logs/export' + Query);
    try
      Items := JsonItems(Page);
      Lines := TStringBuilder.Create;
      try
        // Each event is written as the API sent it: nothing is lost in a
        // conversion, and every line is a JSON object of its own.
        for I := 0 to Items.Count - 1 do
          Lines.Append(Items.Items[I].ToJSON).Append(#10);
        AppendUtf8(AOutputFile, Lines.ToString);
      finally
        Lines.Free;
      end;
      Inc(Result, Items.Count);

      // Order matters: rows first, cursor after. If the program dies in
      // between, the next run reads that page again (a duplicate you can
      // drop by "id") instead of skipping it (a hole you would never see).
      // ponytail: the cursor file is overwritten in place, not swapped
      // atomically; write to a temp file and rename if a torn write matters.
      Cursor := JsonStr(Page, 'next_cursor');
      TFile.WriteAllText(ACursorFile, Cursor);

      // has_more can be True on an empty page: a page covers at most 7 days
      // (1 day with a filter), so a quiet week still needs another call.
      HasMore := Page.GetValue('has_more') is TJSONTrue;
    finally
      Page.Free;
    end;
  until not HasMore;
end;

end.
