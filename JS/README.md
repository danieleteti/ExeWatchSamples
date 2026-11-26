# ExeWatch — JavaScript Browser Sample

A single HTML page that demonstrates ExeWatch logging, timing, and error capture directly in the browser. No build tools required — just open the file.

## Requirements

- Any modern browser (Chrome, Firefox, Edge, Safari)
- No build tools, no npm

## Step-by-step

**Step 1** — Open `index.html` in a text editor and replace `YOUR_API_KEY_HERE` with your browser API key (starts with `ew_web_`, from [exewatch.com](https://exewatch.com)):

```javascript
window.ewConfig = {
  apiKey: 'YOUR_API_KEY_HERE',
  customerId: 'SampleCustomer',
  appVersion: '1.0.0',
  debug: true
};
```

**Step 2** — Open `index.html` in your browser (double-click the file, or use a local server).

**Step 3** — Click the buttons to try each feature: Logging, Timing, Breadcrumbs + Error, User Identity, Tags, Metrics, Event filter.

**Step 4** — Open the ExeWatch dashboard to see your events arrive in real time.

## How it works

The sample loads the ExeWatch JavaScript SDK from CDN. Set `window.ewConfig` before the SDK script — the global `ew` object is then available immediately:

```html
<script>
  window.ewConfig = {
    apiKey: 'ew_web_xxxx',
    customerId: 'SampleCustomer'
  };
</script>
<script src="https://exewatch.com/static/js/exewatch.v1.min.js"></script>
```

```javascript
// Logging
ew.debug('Page loaded');
ew.info('User signed in', 'auth');
ew.error('API call failed', 'api');

// Breadcrumbs
ew.addBreadcrumb('Clicked checkout button', 'ui');

// Timing
ew.startTiming('api_call');
// ... your operation ...
ew.endTiming('api_call');

// User identity
ew.setUser({ id: 'user-42', email: 'jane@example.com', name: 'Jane Doe' });

// Tags & Metrics
ew.setTag('environment', 'production');
ew.incrementCounter('page_views', 1, 'sample');
ew.recordGauge('cart_items', 5, 'sample');
```

## Event filter (beforeSend)

`ewConfig.beforeSend` is called for every event just before it is queued: logs, uncaught errors, failed resources and timings. The sample defines it in `window.ewConfig` in `index.html`:

```javascript
beforeSend: function (event) {
  if (event.kind === 'timing') return true;                // timings pass through unchanged
  if (event.tag === 'noise') return false;                 // a tag you do not want at all

  // Browser noise, not a bug of this page
  if (/ResizeObserver loop/.test(event.message)) return false;
  if (/^Script error\.?/.test(event.message)) return false;  // cross-origin script, no details
  var where = (event.error && event.error.stack) || event.extraData.stack_trace || event.extraData.source || '';
  if (/-extension:\/\//.test(where)) return false;          // thrown by a browser extension
  if (event.tag === 'resource' && event.extraData.url &&
      new URL(event.extraData.url, location.href).origin !== location.origin) return false;  // another site's file

  if (event.error instanceof ValidationError) event.level = 'warning';  // the only change
  delete event.extraData.card_number;                      // a value that must not leave the browser
  return true;
}
```

The **Event filter** buttons exercise each rule: an uncaught `ValidationError` reaches the dashboard as a Warning, a warning tagged `noise` is discarded, the browser noise button (a ResizeObserver warning, a `Script error.` and a failed image of another site) sends nothing, and `Payment accepted` arrives without `card_number`.

Use the filter mainly to **not send** what you do not need: a discarded event costs nothing and does not count against the quota. Change an event only with a clear reason: every change moves it away from what your code wrote, which makes it harder for an AI agent working through ExeWatch MCP to trace it back to the source and automate the fix. If the callback throws, the event is sent as it came in.
