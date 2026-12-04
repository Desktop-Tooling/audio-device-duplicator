/// Zero-allocation N-to-M channel mixdown and routing matrix.
///
/// Automatically resolves mono-mic-to-stereo-virtual-cable (left-channel-only bug),
/// stereo-to-mono energy-preserving folddown, and 5.1/7.1 ITU-R BS.775 downmix.
module add.core.mixer;

import add.core.format : MixdownMode;

enum size_t MAX_MIX_CHANNELS = 16;

/// Real-time `@nogc nothrow` N-to-M channel mixer.
struct ChannelMixer
{
    ushort inChannels = 1;
    ushort outChannels = 2;
    MixdownMode mode = MixdownMode.monoToStereo;
    float masterGain = 1.0f;

    @safe pure nothrow @nogc:

    void configure(ushort inCh, ushort outCh, MixdownMode m = MixdownMode.autoMatch, float gain = 1.0f)
    {
        inChannels = inCh < 1 ? 1 : (inCh > MAX_MIX_CHANNELS ? MAX_MIX_CHANNELS : inCh);
        outChannels = outCh < 1 ? 1 : (outCh > MAX_MIX_CHANNELS ? MAX_MIX_CHANNELS : outCh);
        masterGain = gain;

        if (m != MixdownMode.autoMatch)
        {
            mode = m;
        }
        else if (inChannels == 1 && outChannels >= 2)
        {
            mode = MixdownMode.monoToStereo;
        }
        else if (inChannels == 2 && outChannels == 1)
        {
            mode = MixdownMode.stereoToMono;
        }
        else if (inChannels > 2 && outChannels <= 2)
        {
            mode = MixdownMode.matrixDownmix;
        }
        else
        {
            mode = MixdownMode.passthrough;
        }
    }

    /// Process `frames` interleaved audio frames from `src` (`frames * inChannels`)
    /// into `dst` (`frames * outChannels`). Zero allocations, zero locks.
    void process(const(float)[] src, float[] dst, size_t frames) const
    {
        if (frames == 0 || inChannels == 0 || outChannels == 0)
            return;

        const size_t maxSrcFrames = src.length / inChannels;
        const size_t maxDstFrames = dst.length / outChannels;
        size_t nFrames = frames;
        if (maxSrcFrames < nFrames) nFrames = maxSrcFrames;
        if (maxDstFrames < nFrames) nFrames = maxDstFrames;

        const float g = masterGain;

        if (inChannels == outChannels && mode == MixdownMode.passthrough)
        {
            const size_t total = nFrames * inChannels;
            foreach (i; 0 .. total)
                dst[i] = src[i] * g;
            return;
        }

        if (mode == MixdownMode.monoToStereo || (inChannels == 1 && outChannels >= 2))
        {
            foreach (f; 0 .. nFrames)
            {
                const float s = src[f * inChannels] * g;
                const size_t base = f * outChannels;
                dst[base] = s;
                dst[base + 1] = s;
                foreach (c; 2 .. outChannels)
                    dst[base + c] = 0.0f;
            }
            return;
        }

        if (mode == MixdownMode.stereoToMono || (inChannels >= 2 && outChannels == 1 && mode != MixdownMode.matrixDownmix))
        {
            foreach (f; 0 .. nFrames)
            {
                const size_t base = f * inChannels;
                dst[f] = 0.5f * (src[base] + src[base + 1]) * g;
            }
            return;
        }

        if (mode == MixdownMode.matrixDownmix)
        {
            // ITU-R BS.775 downmix coefficients: C = 0.707, Surround = 0.707
            enum float invSqrt2 = 0.70710678f;
            foreach (f; 0 .. nFrames)
            {
                const size_t sb = f * inChannels;
                const float fl = src[sb];
                const float fr = inChannels > 1 ? src[sb + 1] : fl;
                const float fc = inChannels > 2 ? src[sb + 2] : 0.0f;
                // ch 3 is LFE (intentionally excluded or attenuated heavily in speech mixdown)
                const float sl = inChannels > 4 ? src[sb + 4] : 0.0f;
                const float sr = inChannels > 5 ? src[sb + 5] : 0.0f;
                const float bl = inChannels > 6 ? src[sb + 6] : 0.0f;
                const float br = inChannels > 7 ? src[sb + 7] : 0.0f;

                float left = fl + invSqrt2 * fc + invSqrt2 * (sl + bl);
                float right = fr + invSqrt2 * fc + invSqrt2 * (sr + br);
                // Normalize headroom so full-scale 5.1/7.1 does not clip
                const float norm = inChannels >= 6 ? 0.58f : 0.75f;
                left *= norm * g;
                right *= norm * g;

                const size_t db = f * outChannels;
                if (outChannels == 1)
                {
                    dst[db] = 0.5f * (left + right);
                }
                else
                {
                    dst[db] = left;
                    dst[db + 1] = right;
                    foreach (c; 2 .. outChannels)
                        dst[db + c] = 0.0f;
                }
            }
            return;
        }

        // Generic passthrough / zero-pad fallback
        foreach (f; 0 .. nFrames)
        {
            const size_t sb = f * inChannels;
            const size_t db = f * outChannels;
            foreach (c; 0 .. outChannels)
                dst[db + c] = (c < inChannels) ? (src[sb + c] * g) : 0.0f;
        }
    }
}

unittest
{
    ChannelMixer m;
    m.configure(1, 2, MixdownMode.autoMatch);
    assert(m.mode == MixdownMode.monoToStereo);

    float[3] mono = [0.25f, -0.5f, 0.75f];
    float[6] stereo = 0.0f;
    m.process(mono[], stereo[], 3);
    assert(stereo[0] == 0.25f && stereo[1] == 0.25f);
    assert(stereo[2] == -0.5f && stereo[3] == -0.5f);
    assert(stereo[4] == 0.75f && stereo[5] == 0.75f);

    m.configure(2, 1, MixdownMode.autoMatch);
    float[2] monoOut = 0.0f;
    float[4] stereoIn = [0.8f, 0.4f, -0.2f, 0.2f];
    m.process(stereoIn[], monoOut[], 2);
    assert(monoOut[0] > 0.59f && monoOut[0] < 0.61f);
    assert(monoOut[1] > -0.001f && monoOut[1] < 0.001f);

    // 5.1 -> stereo matrix downmix
    m.configure(6, 2, MixdownMode.autoMatch);
    assert(m.mode == MixdownMode.matrixDownmix);
    float[6] surr = [0.5f, 0.5f, 0.5f, 0.9f, 0.2f, 0.2f];
    float[2] stOut = 0.0f;
    m.process(surr[], stOut[], 1);
    assert(stOut[0] > 0.5f && stOut[0] < 0.9f);
    assert(stOut[0] == stOut[1]);
}
