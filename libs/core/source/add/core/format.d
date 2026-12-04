/// Audio format descriptors, channel layout classification, and format mismatch analysis.
module add.core.format;

import std.format : format;

/// Standard Windows/WASAPI channel layout classifications.
enum ChannelLayout : ubyte
{
    unknown = 0,
    mono = 1,
    stereo = 2,
    quad = 4,
    surround51 = 6,
    surround71 = 8,
}

/// Strategy for bridging mismatched channel counts between capture and render endpoints.
enum MixdownMode : ubyte
{
    autoMatch = 0,      /// Pick optimal rule based on input/output channel counts
    monoToStereo = 1,   /// Duplicate ch0 onto L and R (fixes left-channel-only mic issue)
    stereoToMono = 2,   /// Energy-preserving 0.5*(L+R) sum
    matrixDownmix = 3,  /// ITU-R BS.775 multi-channel downmix (5.1/7.1 -> stereo/mono)
    passthrough = 4,    /// 1:1 copy up to min(inCh, outCh), zero remaining
}

/// Complete PCM/IEEE-float stream format descriptor.
struct AudioFormat
{
    uint sampleRate = 48_000;
    ushort channels = 2;
    ushort bitsPerSample = 32;
    bool isFloat = true;
    uint channelMask = 0x3; // SPEAKER_FRONT_LEFT | SPEAKER_FRONT_RIGHT

    @safe pure nothrow @nogc:

    bool isValid() const
    {
        return sampleRate >= 8_000 && sampleRate <= 384_000
            && channels >= 1 && channels <= 16
            && (bitsPerSample == 16 || bitsPerSample == 24 || bitsPerSample == 32);
    }

    ChannelLayout layout() const
    {
        switch (channels)
        {
            case 1: return ChannelLayout.mono;
            case 2: return ChannelLayout.stereo;
            case 4: return ChannelLayout.quad;
            case 6: return ChannelLayout.surround51;
            case 8: return ChannelLayout.surround71;
            default: return ChannelLayout.unknown;
        }
    }

    uint blockAlign() const
    {
        return cast(uint) (channels * (bitsPerSample / 8));
    }

    bool matches(const AudioFormat other) const
    {
        return sampleRate == other.sampleRate
            && channels == other.channels
            && bitsPerSample == other.bitsPerSample
            && isFloat == other.isFloat;
    }

    bool needsResample(const AudioFormat target) const
    {
        return sampleRate != target.sampleRate;
    }

    bool needsChannelMixdown(const AudioFormat target) const
    {
        return channels != target.channels;
    }
}

/// Human-readable description of an `AudioFormat` (e.g., `48000 Hz / 2 ch / 32-bit float`).
string formatSummary(const AudioFormat fmt) @safe
{
    if (!fmt.isValid())
        return "invalid format";
    return format("%u Hz / %u ch / %u-bit %s",
        fmt.sampleRate,
        fmt.channels,
        fmt.bitsPerSample,
        fmt.isFloat ? "float" : "PCM");
}

/// Summary of what the bridge must convert between source and target endpoints.
struct FormatBridgePlan
{
    bool needsResample;
    bool needsMixdown;
    MixdownMode resolvedMixdown;
    double ratio;

    @safe pure nothrow @nogc:
    bool isBitTransparent() const
    {
        return !needsResample && !needsMixdown;
    }
}

/// Compute the required resampling and channel mixdown plan for two endpoints.
FormatBridgePlan planFormatBridge(const AudioFormat src, const AudioFormat dst,
    MixdownMode requested = MixdownMode.autoMatch) @safe pure nothrow @nogc
{
    FormatBridgePlan plan;
    plan.needsResample = src.sampleRate != dst.sampleRate && src.sampleRate > 0 && dst.sampleRate > 0;
    plan.ratio = (src.sampleRate > 0 && dst.sampleRate > 0)
        ? cast(double) dst.sampleRate / cast(double) src.sampleRate
        : 1.0;
    plan.needsMixdown = src.channels != dst.channels;

    if (requested != MixdownMode.autoMatch)
    {
        plan.resolvedMixdown = requested;
    }
    else if (src.channels == 1 && dst.channels >= 2)
    {
        plan.resolvedMixdown = MixdownMode.monoToStereo;
    }
    else if (src.channels == 2 && dst.channels == 1)
    {
        plan.resolvedMixdown = MixdownMode.stereoToMono;
    }
    else if (src.channels > 2 && dst.channels <= 2)
    {
        plan.resolvedMixdown = MixdownMode.matrixDownmix;
    }
    else
    {
        plan.resolvedMixdown = MixdownMode.passthrough;
    }
    return plan;
}

/// Canonical virtual audio cable device names recognized by Audio Device Duplicator.
enum string[] KNOWN_VIRTUAL_CABLE_MARKERS = [
    "Audio Device Duplicator",
    "ADD Virtual Cable",
    "CABLE Input",
    "CABLE Output",
    "VB-Audio Virtual Cable",
    "Virtual Audio Driver",
];

/// Parse a `MixdownMode` from CLI/config strings.
MixdownMode parseMixdownMode(string s) @safe pure nothrow @nogc
{
    switch (s)
    {
        case "mono-to-stereo":
        case "monoToStereo":
            return MixdownMode.monoToStereo;
        case "stereo-to-mono":
        case "stereoToMono":
            return MixdownMode.stereoToMono;
        case "matrix":
        case "matrixDownmix":
            return MixdownMode.matrixDownmix;
        case "passthrough":
            return MixdownMode.passthrough;
        default:
            return MixdownMode.autoMatch;
    }
}

string mixdownModeLabel(MixdownMode m) @safe pure nothrow @nogc
{
    final switch (m)
    {
        case MixdownMode.autoMatch:     return "auto";
        case MixdownMode.monoToStereo:  return "mono-to-stereo";
        case MixdownMode.stereoToMono:  return "stereo-to-mono";
        case MixdownMode.matrixDownmix: return "matrix";
        case MixdownMode.passthrough:   return "passthrough";
    }
}

unittest
{
    AudioFormat mic = AudioFormat(44_100, 1, 16, false, 0x4);
    AudioFormat cable = AudioFormat(48_000, 2, 32, true, 0x3);
    assert(mic.isValid());
    assert(mic.layout() == ChannelLayout.mono);
    assert(cable.layout() == ChannelLayout.stereo);

    auto plan = planFormatBridge(mic, cable);
    assert(plan.needsResample);
    assert(plan.needsMixdown);
    assert(plan.resolvedMixdown == MixdownMode.monoToStereo);
    assert(!plan.isBitTransparent());

    AudioFormat same = AudioFormat(48_000, 2, 32, true, 0x3);
    auto planSame = planFormatBridge(same, cable);
    assert(planSame.isBitTransparent());
    assert(formatSummary(cable) == "48000 Hz / 2 ch / 32-bit float");
}
