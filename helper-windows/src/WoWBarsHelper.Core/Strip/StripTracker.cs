namespace WoWBarsHelper.Core.Strip;

public enum TrackerStatus
{
    Searching,
    Connected,
    Stale, // found before, but no good frame recently
}

/// <summary>
/// Follows the strip across captured frames: remembers where it is, searches again when it
/// moves, and keeps the last good state across bad frames. Mirrors helper/Sources/StripKit/StripTracker.swift.
/// </summary>
public sealed class StripTracker
{
    /// <summary>Seconds without a good frame before the state counts as stale (heartbeat is 1 s).</summary>
    public double StaleAfter { get; set; } = 2.5;

    /// <summary>Minimum seconds between full-image searches.</summary>
    public double SearchInterval { get; set; } = 0.5;

    public StripGeometry? Geometry { get; private set; }
    public StripFrame? Frame { get; private set; }
    public double LastGoodTime { get; private set; } = double.NegativeInfinity;
    public double LastSearchTime { get; private set; } = double.NegativeInfinity;
    public int BadFrames { get; private set; }
    public DecodeFailure? LastFailure { get; private set; }

    public TrackerStatus Status(double now) =>
        Frame is null ? TrackerStatus.Searching
        : now - LastGoodTime <= StaleAfter ? TrackerStatus.Connected
        : TrackerStatus.Stale;

    /// <summary>Processes one captured image. Returns true when a new sequence was decoded.</summary>
    public bool Process<P>(P img, double now) where P : IPixelSource
    {
        if (Geometry is { } g)
        {
            var result = StripDecoder.Decode(img, g);
            if (result.Frame is { } f) return Accept(f, now);
            LastFailure = result.Failure;
            BadFrames++;
            // A single torn frame is normal; search again if it persists.
            if (result.Failure == DecodeFailure.BadChecksum && BadFrames < 3) return false;
        }
        if (now - LastSearchTime < SearchInterval) return false;
        LastSearchTime = now;
        var (geometry, found) = StripDecoder.Search(img);
        if (found.Frame is { } frame)
        {
            Geometry = geometry;
            return Accept(frame, now);
        }
        LastFailure = found.Failure;
        Geometry = null;
        return false;
    }

    bool Accept(StripFrame next, double now)
    {
        var merged = next.Copy();
        // Keep the last readable count for a slot whose count could not be read.
        if (Frame is { } old)
            for (int i = 0; i < merged.Slots.Length; i++)
            {
                if (!merged.Slots[i].HasCount || merged.Slots[i].Count is not null) continue;
                var prev = old.Slots[i];
                if (prev.IconID == merged.Slots[i].IconID) merged.Slots[i].Count = prev.Count;
            }
        bool isNew = Frame?.Sequence != merged.Sequence || Frame != merged;
        Frame = merged;
        LastGoodTime = now;
        BadFrames = 0;
        LastFailure = null;
        return isNew;
    }
}
