/// Stateful real-time `@nogc nothrow` cubic Hermite resampler, level meter,
/// and combined `AudioBridgeProcessor` (auto channel mixdown + resampling).
module add.core.resampler;

import std.math : sqrt, sin, PI;
import add.core.format : AudioFormat, MixdownMode, planFormatBridge;
import add.core.mixer : ChannelMixer, MAX_MIX_CHANNELS;

enum size_t BRIDGE_SCRATCH_FRAMES = 4096;

/// Lock-free peak & RMS audio meter updated on the RT thread.
struct LevelMeter
{
    float peak = 0.0f;
    float rms = 0.0f;

    @safe pure nothrow @nogc:

    void observe(const(float)[] samples)
    {
        if (samples.length == 0)
            return;
        float p = 0.0f;
        double sumSq = 0.0;
        foreach (s; samples)
        {
            const float a = s < 0.0f ? -s : s;
            if (a > p) p = a;
            sumSq += cast(double) s * cast(double) s;
        }
        // Smooth decay for readable UI telemetry
        peak = p > peak ? p : (peak * 0.85f + p * 0.15f);
        const float instantRms = sqrt(cast(float) (sumSq / cast(double) samples.length));
        rms = rms * 0.80f + instantRms * 0.20f;
    }
}

/// 4-point cubic Hermite (Catmull-Rom) streaming resampler supporting up to
/// `MAX_MIX_CHANNELS` channels with zero heap allocations.
struct StreamingResampler
{
    uint inRate = 48_000;
    uint outRate = 48_000;
    ushort channels = 2;

    private double phase = 0.0;
    // 4-frame history ring per channel: hist[0..3][ch]
    private float[MAX_MIX_CHANNELS][4] hist = 0.0f;
    private bool primed = false;

    @safe pure nothrow @nogc:

    void configure(uint srcRate, uint dstRate, ushort ch)
    {
        inRate = srcRate > 0 ? srcRate : 48_000;
        outRate = dstRate > 0 ? dstRate : 48_000;
        channels = ch < 1 ? 1 : (ch > MAX_MIX_CHANNELS ? MAX_MIX_CHANNELS : ch);
        reset();
    }

    void reset()
    {
        phase = 0.0;
        primed = false;
        foreach (i; 0 .. 4)
            foreach (c; 0 .. MAX_MIX_CHANNELS)
                hist[i][c] = 0.0f;
    }

    bool isBypassed() const
    {
        return inRate == outRate;
    }

    /// Process `inFrames` interleaved frames from `src` into `dst`.
    /// Returns the number of output frames written into `dst`.
    size_t process(const(float)[] src, size_t inFrames, float[] dst)
    {
        if (inFrames == 0 || channels == 0)
            return 0;

        const size_t maxIn = src.length / channels;
        if (maxIn < inFrames)
            inFrames = maxIn;

        const size_t maxOut = dst.length / channels;
        if (maxOut == 0 || inFrames == 0)
            return 0;

        if (inRate == outRate)
        {
            const size_t copyFrames = inFrames <= maxOut ? inFrames : maxOut;
            const size_t total = copyFrames * channels;
            dst[0 .. total] = src[0 .. total];
            return copyFrames;
        }

        const double step = cast(double) inRate / cast(double) outRate;
        size_t outCount = 0;

        if (!primed)
        {
            foreach (c; 0 .. channels)
            {
                const float s0 = src[c];
                hist[0][c] = s0;
                hist[1][c] = s0;
                hist[2][c] = s0;
                hist[3][c] = s0;
            }
            primed = true;
        }

        size_t inIdx = 0;
        while (inIdx < inFrames && outCount < maxOut)
        {
            while (phase < 1.0 && outCount < maxOut)
            {
                const float t = cast(float) phase;
                const size_t db = outCount * channels;
                foreach (c; 0 .. channels)
                {
                    dst[db + c] = hermite4(hist[0][c], hist[1][c], hist[2][c], hist[3][c], t);
                }
                outCount++;
                phase += step;
            }

            while (phase >= 1.0 && inIdx < inFrames)
            {
                phase -= 1.0;
                // Shift 4-tap window forward by 1 frame
                foreach (c; 0 .. channels)
                {
                    hist[0][c] = hist[1][c];
                    hist[1][c] = hist[2][c];
                    hist[2][c] = hist[3][c];
                    hist[3][c] = src[inIdx * channels + c];
                }
                inIdx++;
            }
        }

        return outCount;
    }

    private static float hermite4(float xm1, float x0, float x1, float x2, float t)
    {
        const float c0 = x0;
        const float c1 = 0.5f * (x1 - xm1);
        const float c2 = xm1 - 2.5f * x0 + 2.0f * x1 - 0.5f * x2;
        const float c3 = 0.5f * (x2 - xm1) + 1.5f * (x0 - x1);
        return ((c3 * t + c2) * t + c1) * t + c0;
    }
}

/// Complete real-time bridge processor combining `ChannelMixer`,
/// `StreamingResampler`, and `LevelMeter` using fixed inline scratch buffers.
struct AudioBridgeProcessor
{
    AudioFormat sourceFormat;
    AudioFormat targetFormat;
    ChannelMixer mixer;
    StreamingResampler resampler;
    LevelMeter inputMeter;
    LevelMeter outputMeter;

    private float[BRIDGE_SCRATCH_FRAMES * MAX_MIX_CHANNELS] mixScratch = 0.0f;

    @safe pure nothrow @nogc:

    void configure(const AudioFormat srcFmt, const AudioFormat dstFmt,
        MixdownMode requestedMixdown = MixdownMode.autoMatch, float gain = 1.0f)
    {
        sourceFormat = srcFmt;
        targetFormat = dstFmt;
        mixer.configure(srcFmt.channels, dstFmt.channels, requestedMixdown, gain);
        resampler.configure(srcFmt.sampleRate, dstFmt.sampleRate, dstFmt.channels);
        inputMeter = LevelMeter.init;
        outputMeter = LevelMeter.init;
    }

    /// Process `inFrames` of `sourceFormat` audio into `dst` (`targetFormat`).
    /// Returns output frames written. Strictly `@nogc nothrow`.
    size_t process(const(float)[] src, size_t inFrames, float[] dst)
    {
        if (inFrames == 0)
            return 0;

        const size_t chunk = inFrames <= BRIDGE_SCRATCH_FRAMES ? inFrames : BRIDGE_SCRATCH_FRAMES;
        const size_t inSamples = chunk * sourceFormat.channels;
        if (inSamples <= src.length)
            inputMeter.observe(src[0 .. inSamples]);

        // Step 1: N -> M channel mixdown into scratch
        mixer.process(src, mixScratch[], chunk);

        // Step 2: Resample at target channel width into dst
        const size_t outFrames = resampler.process(mixScratch[], chunk, dst);
        const size_t outSamples = outFrames * targetFormat.channels;
        if (outSamples <= dst.length)
            outputMeter.observe(dst[0 .. outSamples]);

        return outFrames;
    }
}

unittest
{
    enum double TWO_PI = 2.0 * PI;

    // Resample a 1 kHz mono sine wave at 44100 Hz -> 48000 Hz stereo
    AudioFormat srcFmt = AudioFormat(44_100, 1, 32, true, 0x4);
    AudioFormat dstFmt = AudioFormat(48_000, 2, 32, true, 0x3);

    AudioBridgeProcessor bridge;
    bridge.configure(srcFmt, dstFmt);

    float[4410] inBuf;
    foreach (i; 0 .. inBuf.length)
        inBuf[i] = 0.5f * cast(float) sin(TWO_PI * 1000.0 * cast(double) i / 44_100.0);

    float[12_000] outBuf = 0.0f;
    // Process in 441-frame (~10ms) blocks just like WASAPI
    size_t totalOutFrames = 0;
    for (size_t offset = 0; offset < 4410; offset += 441)
    {
        const size_t wrote = bridge.process(inBuf[offset .. offset + 441], 441,
            outBuf[totalOutFrames * 2 .. $]);
        totalOutFrames += wrote;
    }

    // 0.1 s at 48 kHz should produce ~4800 frames (within 8 frames of priming latency)
    assert(totalOutFrames >= 4790 && totalOutFrames <= 4805);
    assert(bridge.inputMeter.peak > 0.45f);
    assert(bridge.outputMeter.peak > 0.45f);

    // Verify stereo duplication: L == R for all frames
    foreach (f; 0 .. totalOutFrames)
        assert(outBuf[f * 2] == outBuf[f * 2 + 1]);

    // Verify 1 kHz pitch preserved: count positive zero-crossings in steady state (skip first 48 frames)
    size_t crossings = 0;
    foreach (f; 48 .. totalOutFrames - 1)
    {
        if (outBuf[f * 2] <= 0.0f && outBuf[(f + 1) * 2] > 0.0f)
            crossings++;
    }
    // ~99 ms of 1000 Hz => ~99 cycles
    assert(crossings >= 96 && crossings <= 102);
}
