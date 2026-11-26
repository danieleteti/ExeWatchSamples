namespace ExeWatch;

/// <summary>What an event is: a log, or the event a timing writes when it ends.</summary>
public enum ExeWatchEventKind
{
    Log = 0,
    Timing = 1
}

/// <summary>
/// The event about to be queued, as <see cref="Config.ExeWatchConfig.OnBeforeSend"/> sees it.
/// Level, Message and Tag can be changed; Kind and Exception cannot. ExtraData is the event's own
/// dictionary: a key removed or changed there is removed or changed in what is sent.
/// Valid only during the call: do not keep it.
/// </summary>
public sealed class ExeWatchEvent
{
    internal ExeWatchEvent(LogLevel level, string message, string tag, ExeWatchEventKind kind,
        Exception? exception, Dictionary<string, object> extraData)
    {
        Level = level;
        Message = message;
        Tag = tag;
        Kind = kind;
        Exception = exception;
        ExtraData = extraData;
    }

    /// <summary>A value outside the LogLevel enum is ignored and the event keeps its level.</summary>
    public LogLevel Level { get; set; }

    /// <summary>A new text is cleaned of the user's folders like the rest. Null is ignored.</summary>
    public string Message { get; set; }

    /// <summary>The tag of the event. Null, "" and "exewatch" are ignored and the event keeps its tag.</summary>
    public string Tag { get; set; }

    /// <summary>Log, or Timing for the event EndTiming writes.</summary>
    public ExeWatchEventKind Kind { get; }

    /// <summary>
    /// The exception the event comes from: ErrorWithException, an unhandled exception, the WinForms
    /// hook. Null for a manual log and for a timing.
    /// </summary>
    public Exception? Exception { get; }

    /// <summary>
    /// The extra data the caller passed, never null. The user, the global tags and the breadcrumbs
    /// are added after the callback and are not here.
    /// </summary>
    public Dictionary<string, object> ExtraData { get; }
}
