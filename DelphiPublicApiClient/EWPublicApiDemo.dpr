{ *******************************************************************************
  ExeWatch public read API - console demo

  Usage:
    EWPublicApiDemo apps
    EWPublicApiDemo errors  <app_id>
    EWPublicApiDemo metrics <app_id>
    EWPublicApiDemo series  <app_id> <metric_name> <counter|gauge> [1h|6h|24h|7d|30d]
    EWPublicApiDemo export  <app_id> [since, e.g. 2026-10-01T00:00:00Z]

  The key comes from the EXEWATCH_API_KEY environment variable or, if that is
  empty, from a .env file next to the executable (see .env.example). It is
  never written in this source.
******************************************************************************* }
program EWPublicApiDemo;

{$APPTYPE CONSOLE}

uses
  Winapi.Windows,
  System.SysUtils,
  System.Classes,
  System.DateUtils,
  System.Math,
  System.StrUtils,
  ExeWatchPublicApiClient in 'ExeWatchPublicApiClient.pas';

const
  API_KEY_ENV = 'EXEWATCH_API_KEY';
  API_KEY_SETTING = 'exewatch.api.key';
  BASE_URL_ENV = 'EXEWATCH_API_BASE_URL';
  BASE_URL_SETTING = 'exewatch.api.baseurl';

/// Reads one key=value setting from the .env file beside the executable.
function EnvFileSetting(const AName: string): string;
var
  Lines: TStringList;
  I, SepPos: Integer;
  Line, EnvFile: string;
begin
  Result := '';
  EnvFile := ExtractFilePath(ParamStr(0)) + '.env';
  if not FileExists(EnvFile) then
    Exit;
  Lines := TStringList.Create;
  try
    Lines.LoadFromFile(EnvFile);
    for I := 0 to Lines.Count - 1 do
    begin
      Line := Trim(Lines[I]);
      if (Line = '') or (Line[1] = '#') then
        Continue;
      SepPos := Pos('=', Line);
      if (SepPos > 1) and SameText(Trim(Copy(Line, 1, SepPos - 1)), AName) then
        Exit(Trim(Copy(Line, SepPos + 1, MaxInt)));
    end;
  finally
    Lines.Free;
  end;
end;

/// Environment variable first, then .env, then the default.
function Setting(const AEnvVar, AEnvFileKey, ADefault: string): string;
begin
  Result := Trim(GetEnvironmentVariable(AEnvVar));
  if Result = '' then
    Result := EnvFileSetting(AEnvFileKey);
  if Result = '' then
    Result := ADefault;
end;

function Utc(ADateTime: TDateTime): string;
begin
  Result := FormatDateTime('yyyy-mm-dd hh:nn:ss', ADateTime) + 'Z';
end;

procedure ListApplications(AApi: TExeWatchPublicApi);
var
  App: TEWApplication;
begin
  for App in AApi.GetApplications do
    Writeln(Format('%s  %-8s %s%s',
      [App.Id, App.PlatformName, App.Name, IfThen(App.IsActive, '', '  (inactive)')]));
end;

procedure ShowLatestErrors(AApi: TExeWatchPublicApi; const AAppId: string);
var
  Page: TEWLogPage;
  Event: TEWLogEvent;
begin
  // One page of 20 is enough to look at. To read further, call again with
  // AOffset := Page.NextOffset while Page.HasMore is True (up to offset
  // 10,000; beyond that the export is the right tool).
  Page := AApi.SearchLogs(AAppId, 'error', 20);
  if Length(Page.Items) = 0 then
    Writeln('No errors in the last 24 hours.');
  for Event in Page.Items do
    Writeln(Format('%s  %-20s %-12s %s',
      [Utc(Event.ClientTimestamp), Event.DeviceHostname, Event.Tag, Event.Message]));
  if Page.HasMore then
    Writeln(Format('... more errors: next page at offset=%d', [Page.NextOffset]));
end;

procedure ListMetrics(AApi: TExeWatchPublicApi; const AAppId: string);
var
  Metric: TEWMetric;
begin
  for Metric in AApi.GetMetrics(AAppId) do
    Writeln(Format('%-8s %s%s', [Metric.MetricType, Metric.Name,
      IfThen(Metric.Tag <> '', '  [tag=' + Metric.Tag + ']', '')]));
end;

procedure PlotSeries(AApi: TExeWatchPublicApi; const AAppId, AName, AType, ARange: string);
const
  BAR_WIDTH = 50;
var
  Points: TArray<TEWSeriesPoint>;
  Point: TEWSeriesPoint;
  Top: Double;
begin
  Points := AApi.GetMetricSeries(AAppId, AName, AType, ARange);
  if Length(Points) = 0 then
  begin
    Writeln('No data for this metric in the chosen range.');
    Exit;
  end;
  Top := 0;
  for Point in Points do
    Top := Max(Top, Abs(Point.Value));
  // A text bar chart: enough to see the shape without a charting library.
  for Point in Points do
    Writeln(Format('%s %12.2f %s', [Utc(Point.BucketStart), Point.Value,
      StringOfChar('#', IfThen(Top > 0, Round(Abs(Point.Value) / Top * BAR_WIDTH), 0))]));
end;

procedure RunExport(AApi: TExeWatchPublicApi; const AAppId, ASince: string);
var
  Folder, OutputFile, CursorFile: string;
  Since: TDateTime;
  Count: Integer;
begin
  // Next to the executable, in bin\, which is gitignored: exported customer
  // data must not end up in a commit any more than the key.
  Folder := ExtractFilePath(ParamStr(0));
  OutputFile := Folder + AAppId + '.logs.jsonl';
  CursorFile := Folder + AAppId + '.logs.cursor';
  if ASince <> '' then
    Since := ISO8601ToDate(ASince, True)
  else
    Since := IncDay(TTimeZone.Local.ToUniversalTime(Now), -1);

  if FileExists(CursorFile) then
    Writeln('Resuming from the cursor saved in ', CursorFile)
  else
    Writeln('First run: everything that arrived since ', Utc(Since));
  Count := AApi.ExportLogs(AAppId, Since, OutputFile, CursorFile);
  Writeln(Format('%d new events appended to %s', [Count, OutputFile]));
  Writeln('Run the same command again later to receive only what arrived in the meantime.');
end;

procedure Usage;
begin
  Writeln('Usage:');
  Writeln('  EWPublicApiDemo apps');
  Writeln('  EWPublicApiDemo errors  <app_id>');
  Writeln('  EWPublicApiDemo metrics <app_id>');
  Writeln('  EWPublicApiDemo series  <app_id> <metric_name> <counter|gauge> [1h|6h|24h|7d|30d]');
  Writeln('  EWPublicApiDemo export  <app_id> [since, e.g. 2026-10-01T00:00:00Z]');
end;

var
  Api: TExeWatchPublicApi;
  ApiKey, Command: string;
begin
  // Log messages come from your users' machines in every language: print them
  // as UTF-8, or accented letters turn into question marks.
  SetConsoleOutputCP(CP_UTF8);
  SetTextCodePage(Output, CP_UTF8);
  SetTextCodePage(ErrOutput, CP_UTF8);

  Command := LowerCase(ParamStr(1));
  if (Command = '') or ((Command <> 'apps') and (ParamCount < 2)) then
  begin
    Usage;
    ExitCode := 2;
    Exit;
  end;

  ApiKey := Setting(API_KEY_ENV, API_KEY_SETTING, '');
  if ApiKey = '' then
  begin
    Writeln('No API key. Set the ', API_KEY_ENV, ' environment variable, or create a .env file');
    Writeln('next to this executable containing:');
    Writeln('  ', API_KEY_SETTING, '=ew_api_your_key_here');
    Writeln('The key is created by the account owner in Settings > API access.');
    ExitCode := 2;
    Exit;
  end;

  try
    Api := TExeWatchPublicApi.Create(ApiKey,
      Setting(BASE_URL_ENV, BASE_URL_SETTING, EW_API_DEFAULT_BASE_URL));
    try
      if Command = 'apps' then
        ListApplications(Api)
      else if Command = 'errors' then
        ShowLatestErrors(Api, ParamStr(2))
      else if Command = 'metrics' then
        ListMetrics(Api, ParamStr(2))
      else if (Command = 'series') and (ParamCount >= 4) then
        PlotSeries(Api, ParamStr(2), ParamStr(3), ParamStr(4), IfThen(ParamStr(5) <> '', ParamStr(5), '24h'))
      else if Command = 'export' then
        RunExport(Api, ParamStr(2), ParamStr(3))
      else
      begin
        Usage;
        ExitCode := 2;
      end;
    finally
      Api.Free;
    end;
  except
    on E: EExeWatchApiError do
    begin
      // Detail is the server's own explanation: show it as it is.
      Writeln(ErrOutput, E.Message);
      if E.StatusCode = 400 then
        Writeln(ErrOutput, 'If the saved cursor is the problem, delete the .cursor file and pass a since date.');
      ExitCode := 1;
    end;
    on E: Exception do
    begin
      Writeln(ErrOutput, E.ClassName, ': ', E.Message);
      ExitCode := 1;
    end;
  end;
end.
