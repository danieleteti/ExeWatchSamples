# ExeWatch: Delphi client for the read API

The other samples send data to ExeWatch. This one reads it back, through the read-only API at `https://api.exewatch.com/v1/`: the list of your applications, the latest errors of one of them, a metric over time, and an incremental export of the logs into a local file that you can run every night.

## Read this first: the key reads everything

The read API uses an **account key** (`ew_api_...`), not the per-application key the SDK uses. The account owner creates it in Settings → API access, on a paid plan. Whoever holds it reads the logs, customers and machines of every application in the account (or of the applications the key was limited to).

So the key belongs on machines you control: a server, a scheduled job, an internal tool used by your own staff. Never compile it into an application you ship to your customers, and never put it in a web page. Anyone can pull a string out of an executable.

This sample never has the key in its source. It reads it from the `EXEWATCH_API_KEY` environment variable or, if that is empty, from a `.env` file next to the executable. `bin\` is gitignored, so a key put there cannot reach a commit.

## Requirements

- Embarcadero Delphi 11+ (built and tested here with 12 Athens and 13 Florence, Win32 and Win64)
- An ExeWatch account on a paid plan, and an account key

No third-party libraries: `System.Net.HttpClient` and `System.JSON` only.

## Step-by-step

**Step 1.** Open `EWPublicApiDemo.dproj` and build it (or `msbuild EWPublicApiDemo.dproj /p:Config=Debug /p:Platform=Win64`). The executable lands in `bin\`.

**Step 2.** Give it the key, in one of two ways:

```
set EXEWATCH_API_KEY=ew_api_your_key_here
```

or copy `.env.example` to `bin\.env` and fill in `exewatch.api.key`.

**Step 3.** Run it from a command prompt:

```
EWPublicApiDemo apps
EWPublicApiDemo errors  <app_id>
EWPublicApiDemo metrics <app_id>
EWPublicApiDemo series  <app_id> memory.used_mb gauge 24h
EWPublicApiDemo export  <app_id> 2026-10-01T00:00:00Z
```

`apps` prints the application ids that the other commands take.

| Command | Route | What you see |
|---|---|---|
| `apps` | `GET /applications` | id, platform and name of each application the key can see |
| `errors` | `GET /applications/{id}/logs?level=error` | the 20 most recent errors of the last 24 hours, and the offset of the next page if there is one |
| `metrics` | `GET /applications/{id}/metrics` | the counters and gauges recorded in the last 24 hours |
| `series` | `GET /applications/{id}/metrics/series` | one metric over time, drawn as a text bar chart |
| `export` | `GET /applications/{id}/logs/export` | appends every new event to `bin\<app_id>.logs.jsonl` |

**Step 4.** Run `export` a second time. It prints `Resuming from the cursor saved in ...` and appends only what arrived since the first run. Schedule it with the Windows Task Scheduler and you have a local copy of your logs that stays current.

## How it is built

Two files matter:

| File | Role |
|---|---|
| `ExeWatchPublicApiClient.pas` | The client. No UI, no globals: copy it into your own tool. |
| `EWPublicApiDemo.dpr` | The console program above. Reads the configuration, calls the client, prints the results. |

The demo is a console program on purpose. The export is meant to run unattended from a scheduler, and the people who will write a tool like this usually want a script, a service or a report, not a form. A console also keeps all the code visible in one place, with no `.dfm` to open.

### The client in five calls

```pascal
Api := TExeWatchPublicApi.Create(ApiKey);   // base URL defaults to https://api.exewatch.com/v1
try
  for App in Api.GetApplications do
    Writeln(App.Id, ' ', App.Name);

  Page := Api.SearchLogs(AppId, 'error', 50);          // most recent first
  while Page.HasMore do
    Page := Api.SearchLogs(AppId, 'error', 50, Page.NextOffset);

  Points := Api.GetMetricSeries(AppId, 'memory.used_mb', 'gauge', '7d');

  Count := Api.ExportLogs(AppId, SinceUtc, 'logs.jsonl', 'logs.cursor');
finally
  Api.Free;
end;
```

### What the client does for you

**The key goes in a header.** Every request carries `Authorization: Bearer ew_api_...`. The API does not accept the key in the URL. The client also refuses a base URL on plain `http://` unless it points at `localhost`, and it does not follow redirects, so the header cannot be sent anywhere you did not choose. It refuses an `ew_win_`/`ew_web_` key with a message that explains the difference, because pasting the application key is the first mistake everyone makes.

**429 and 503 are waited out.** Both mean "try again later" and both carry a `Retry-After` header with the number of seconds. The client sleeps that long and retries, up to 5 attempts. Retrying sooner would hit the same limit again. The limits are per account (120 requests a minute, 2 at a time, 60 seconds of database time every 10 minutes), so a second key does not buy more.

**504 is not retried.** It means the query took longer than 10 seconds, and it will take just as long the next time. Narrow the time range or add a filter.

**Every other error raises `EExeWatchApiError`** with the HTTP status, the `error` code and the `detail` sentence from the response body. The detail says what to change (`` `offset` cannot exceed 10000. To read further, use the export endpoint with a cursor. ``), so show it to whoever runs the tool.

**The export resumes from a cursor saved on disk.** The first call sends `since`; the answer contains `next_cursor`, and every later call sends that instead. The client writes the cursor to a file after each page, so a run that stops halfway (network down, machine rebooted) resumes from the last page it saved. The rows are appended before the cursor is saved: if the program dies between the two, the next run reads that page again. You may get a duplicate, which you can drop by `id`, but you never get a gap. Each line of the `.jsonl` file is one event exactly as the API sent it.

Two details of the export that surprise people:

- `has_more` can be `true` on an empty page. One call covers at most 7 days (1 day with a filter), so catching up on a quiet month takes several calls even if nothing happened. Keep calling until `has_more` is `false`.
- The newest few seconds of data are held back until they are fully written. They arrive on the next run.

If the saved cursor is ever rejected (a `400`), delete the `.cursor` file and start again with a `since` date.

### Pointing it at another server

During development you can run the API locally and set `EXEWATCH_API_BASE_URL=http://localhost:8003/v1` (or `exewatch.api.baseurl` in `.env`).

## Testing without a server

`EWPublicApiSelfCheck.dproj` builds a console program that checks the client with no network at all. It subclasses `TExeWatchPublicApi` and overrides the two methods that touch the outside world: `Send` replays canned JSON responses shaped like the real ones, and `Wait` records how long the client would have slept. It checks the JSON parsing (nulls, microsecond timestamps, numbers), offset paging, the export across several pages and across runs, a page that fails halfway, the 429/503 retries, the 504 and 4xx errors, and the key and URL checks. Exit code 0 means every check passed.

```
msbuild EWPublicApiSelfCheck.dproj /p:Config=Debug /p:Platform=Win32
bin\EWPublicApiSelfCheck.exe
```

Use the same trick in your own tests: override `Send`, and you can test what your tool does with a 429 without waiting a minute for one.

## Learn more

The routes, limits and error codes are described in the ExeWatch developer guide, chapter "Reading your data". The full schema is at `https://api.exewatch.com/v1/openapi.json`.
