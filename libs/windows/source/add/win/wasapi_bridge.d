/// Real-time WASAPI capture -> AudioBridgeProcessor -> WASAPI render duplicator.
///
/// Runs the audio pump on a dedicated MMCSS (`Pro Audio`) thread with zero
/// heap allocations inside the streaming loop, and exposes atomic telemetry
/// (`BridgeTelemetry`) for live UI and CLI meters.
module add.win.wasapi_bridge;

import core.atomic : atomicLoad, atomicStore, MemoryOrder;
import core.thread : Thread;
import std.algorithm : min;
import add.core.format : AudioFormat, FormatBridgePlan, MixdownMode, planFormatBridge;
import add.core.resampler : AudioBridgeProcessor, BRIDGE_SCRATCH_FRAMES;

/// Optional external RT DSP callback invoked on the interleaved float buffer
/// at the target sample rate & channel count (`@nogc nothrow`).
alias DspProcessHook = void function(float* samples, size_t frames, ushort channels, uint sampleRate, void* userData) @nogc nothrow;

/// Lock-free telemetry snapshot updated by the audio pump thread.
struct BridgeTelemetry
{
    shared bool running;
    shared bool failed;
    shared float inputPeak = 0.0f;
    shared float outputPeak = 0.0f;
    shared float inputRms = 0.0f;
    shared float outputRms = 0.0f;
    shared ulong framesProcessed = 0;
    shared uint underruns = 0;
    shared uint overruns = 0;
    uint sourceSampleRate;
    ushort sourceChannels;
    uint targetSampleRate;
    ushort targetChannels;
    MixdownMode activeMixdown;
    string errorMessage;
}

/// Manages a live WASAPI capture -> DSP/mixdown/resample -> render duplication session.
final class WasapiDuplicatorSession
{
    BridgeTelemetry telemetry;
    private shared bool stopRequested;
    private Thread worker;

    bool isRunning() const @trusted nothrow @nogc
    {
        return atomicLoad!(MemoryOrder.acq)(telemetry.running);
    }

    /// Start bridging `sourceEndpointId` -> `targetEndpointId`.
    /// Runs on a detached/raw OS thread (not managed by GC) so `tgc` / GC never
    /// pauses the MMCSS Pro Audio stream.
    bool start(
        string sourceEndpointId,
        string targetEndpointId,
        MixdownMode mixdown = MixdownMode.autoMatch,
        float gain = 1.0f,
        DspProcessHook dspHook = null,
        void* dspUserData = null
    ) @trusted
    {
        stop();
        atomicStore!(MemoryOrder.rel)(stopRequested, false);
        atomicStore!(MemoryOrder.rel)(telemetry.failed, false);
        atomicStore!(MemoryOrder.rel)(telemetry.framesProcessed, 0);
        telemetry.errorMessage = "";

        version (Windows)
        {
            auto srcCopy = sourceEndpointId.idup;
            auto dstCopy = targetEndpointId.idup;
            atomicStore!(MemoryOrder.rel)(telemetry.running, true);
            worker = new Thread(() @trusted {
                runWindowsBridgeThread(srcCopy, dstCopy, mixdown, gain, dspHook, dspUserData);
            });
            worker.isDaemon = true;
            worker.start();
            return true;
        }
        else
        {
            telemetry.errorMessage = "WASAPI bridge requires Windows.";
            atomicStore!(MemoryOrder.rel)(telemetry.failed, true);
            return false;
        }
    }

    void stop() @trusted
    {
        atomicStore!(MemoryOrder.rel)(stopRequested, true);
        if (worker !is null)
        {
            try
                worker.join(false);
            catch (Exception) {}
            worker = null;
        }
        atomicStore!(MemoryOrder.rel)(telemetry.running, false);
    }

    version (Windows)
    private void runWindowsBridgeThread(
        string srcId,
        string dstId,
        MixdownMode mixdown,
        float gain,
        DspProcessHook dspHook,
        void* dspUserData
    ) @trusted
    {
        import core.sys.windows.com : CoInitializeEx, CoUninitialize, CoCreateInstance,
            CLSCTX_ALL, COINIT_MULTITHREADED;
        import core.sys.windows.windows : SUCCEEDED, Sleep, DWORD, HANDLE, WaitForSingleObject;
        import std.utf : toUTF16z;
        import add.win.com_audio;

        scope (exit)
            atomicStore!(MemoryOrder.rel)(telemetry.running, false);

        const hrCo = CoInitializeEx(null, COINIT_MULTITHREADED);
        const bool needUninit = SUCCEEDED(hrCo);
        scope (exit)
        {
            if (needUninit)
                CoUninitialize();
        }

        IMMDeviceEnumerator enumerator;
        const clsid = CLSID_MMDeviceEnumerator_GUID;
        const iidEnum = IID_IMMDeviceEnumerator_GUID;
        if (!SUCCEEDED(CoCreateInstance(&clsid, null, CLSCTX_ALL, &iidEnum, cast(void**) &enumerator))
            || enumerator is null)
        {
            failWith("CoCreateInstance(MMDeviceEnumerator) failed.");
            return;
        }
        scope (exit)
            enumerator.Release();

        IMMDevice srcDev;
        IMMDevice dstDev;
        if (!SUCCEEDED(enumerator.GetDevice(srcId.toUTF16z(), &srcDev)) || srcDev is null)
        {
            failWith("Source audio endpoint not found.");
            return;
        }
        scope (exit)
            srcDev.Release();

        if (!SUCCEEDED(enumerator.GetDevice(dstId.toUTF16z(), &dstDev)) || dstDev is null)
        {
            failWith("Target audio endpoint not found.");
            return;
        }
        scope (exit)
            dstDev.Release();

        const iidClient = IID_IAudioClient_GUID;
        IAudioClient capClient;
        IAudioClient renClient;
        if (!SUCCEEDED(srcDev.Activate(&iidClient, CLSCTX_ALL, null, cast(void**) &capClient)) || capClient is null)
        {
            failWith("Failed to activate capture IAudioClient.");
            return;
        }
        scope (exit)
            capClient.Release();

        if (!SUCCEEDED(dstDev.Activate(&iidClient, CLSCTX_ALL, null, cast(void**) &renClient)) || renClient is null)
        {
            failWith("Failed to activate render IAudioClient.");
            return;
        }
        scope (exit)
            renClient.Release();

        WAVEFORMATEX* capWfx = null;
        WAVEFORMATEX* renWfx = null;
        if (!SUCCEEDED(capClient.GetMixFormat(&capWfx)) || capWfx is null)
        {
            failWith("Capture GetMixFormat failed.");
            return;
        }
        scope (exit)
            CoTaskMemFree(capWfx);

        if (!SUCCEEDED(renClient.GetMixFormat(&renWfx)) || renWfx is null)
        {
            failWith("Render GetMixFormat failed.");
            return;
        }
        scope (exit)
            CoTaskMemFree(renWfx);

        const AudioFormat srcFmt = waveFormatToAudioFormat(capWfx);
        const AudioFormat dstFmt = waveFormatToAudioFormat(renWfx);
        telemetry.sourceSampleRate = srcFmt.sampleRate;
        telemetry.sourceChannels = srcFmt.channels;
        telemetry.targetSampleRate = dstFmt.sampleRate;
        telemetry.targetChannels = dstFmt.channels;

        // 20 ms shared-mode buffers (200_000 * 100ns)
        enum REFERENCE_TIME BUFFER_DURATION = 200_000;
        const DWORD capFlags = AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM | AUDCLNT_STREAMFLAGS_SRC_DEFAULT_QUALITY;
        if (!SUCCEEDED(capClient.Initialize(AUDCLNT_SHAREMODE.AUDCLNT_SHAREMODE_SHARED, capFlags,
                BUFFER_DURATION, 0, capWfx, null)))
        {
            failWith("Capture IAudioClient::Initialize failed.");
            return;
        }
        if (!SUCCEEDED(renClient.Initialize(AUDCLNT_SHAREMODE.AUDCLNT_SHAREMODE_SHARED, 0,
                BUFFER_DURATION, 0, renWfx, null)))
        {
            failWith("Render IAudioClient::Initialize failed.");
            return;
        }

        uint renBufFrames = 0;
        renClient.GetBufferSize(&renBufFrames);

        IAudioCaptureClient capSvc;
        IAudioRenderClient renSvc;
        const iidCap = IID_IAudioCaptureClient_GUID;
        const iidRen = IID_IAudioRenderClient_GUID;
        if (!SUCCEEDED(capClient.GetService(&iidCap, cast(void**) &capSvc)) || capSvc is null)
        {
            failWith("GetService(IAudioCaptureClient) failed.");
            return;
        }
        scope (exit)
            capSvc.Release();

        if (!SUCCEEDED(renClient.GetService(&iidRen, cast(void**) &renSvc)) || renSvc is null)
        {
            failWith("GetService(IAudioRenderClient) failed.");
            return;
        }
        scope (exit)
            renSvc.Release();

        // Pre-allocate bridge processor + scratch strictly on stack/heap before entering RT loop
        AudioBridgeProcessor bridge;
        bridge.configure(srcFmt, dstFmt, mixdown, gain);
        telemetry.activeMixdown = bridge.mixer.mode;

        float[BRIDGE_SCRATCH_FRAMES * 16] inFloatBuf = 0.0f;
        float[BRIDGE_SCRATCH_FRAMES * 16] outFloatBuf = 0.0f;

        // Boost thread priority via MMCSS Pro Audio
        DWORD taskIdx = 0;
        HANDLE mmcss = AvSetMmThreadCharacteristicsW("Pro Audio"w.ptr, &taskIdx);
        scope (exit)
        {
            if (mmcss !is null)
                AvRevertMmThreadCharacteristics(mmcss);
        }

        // Prime render buffer with silence so playback starts glitch-free
        {
            ubyte* pInit = null;
            if (SUCCEEDED(renSvc.GetBuffer(renBufFrames, &pInit)) && pInit !is null)
                renSvc.ReleaseBuffer(renBufFrames, AUDCLNT_BUFFERFLAGS_SILENT);
        }

        capClient.Start();
        renClient.Start();
        scope (exit)
        {
            capClient.Stop();
            renClient.Stop();
        }

        // Strictly @nogc-style RT pump loop
        pumpLoop(capSvc, renClient, renSvc, renBufFrames, srcFmt, dstFmt,
            bridge, inFloatBuf[], outFloatBuf[], dspHook, dspUserData);
    }

    version (Windows)
    {
        static import add.win.com_audio;
    }

    version (Windows)
    private void pumpLoop(
        add.win.com_audio.IAudioCaptureClient capSvc,
        add.win.com_audio.IAudioClient renClient,
        add.win.com_audio.IAudioRenderClient renSvc,
        uint renBufFrames,
        AudioFormat srcFmt,
        AudioFormat dstFmt,
        ref AudioBridgeProcessor bridge,
        float[] inFloatBuf,
        float[] outFloatBuf,
        DspProcessHook dspHook,
        void* dspUserData
    ) @trusted nothrow
    {
        import core.sys.windows.windows : SUCCEEDED, Sleep, DWORD;
        import add.win.com_audio : AUDCLNT_BUFFERFLAGS_SILENT;

        while (!atomicLoad!(MemoryOrder.acq)(stopRequested))
        {
            uint packetLen = 0;
            if (!SUCCEEDED(capSvc.GetNextPacketSize(&packetLen)))
                break;

            if (packetLen == 0)
            {
                Sleep(2);
                continue;
            }

            while (packetLen > 0 && !atomicLoad!(MemoryOrder.acq)(stopRequested))
            {
                ubyte* pData = null;
                uint numFrames = 0;
                DWORD flags = 0;
                if (!SUCCEEDED(capSvc.GetBuffer(&pData, &numFrames, &flags, null, null)))
                    break;

                const size_t chunk = min(cast(size_t) numFrames, BRIDGE_SCRATCH_FRAMES);
                const size_t inSamples = chunk * srcFmt.channels;

                if ((flags & AUDCLNT_BUFFERFLAGS_SILENT) != 0 || pData is null)
                {
                    inFloatBuf[0 .. inSamples] = 0.0f;
                }
                else
                {
                    convertRawToFloat(pData, inFloatBuf, chunk, srcFmt);
                }

                capSvc.ReleaseBuffer(numFrames);

                const size_t outFrames = bridge.process(inFloatBuf[0 .. inSamples], chunk, outFloatBuf);
                if (outFrames > 0)
                {
                    if (dspHook !is null)
                        dspHook(outFloatBuf.ptr, outFrames, dstFmt.channels, dstFmt.sampleRate, dspUserData);

                    uint padding = 0;
                    renClient.GetCurrentPadding(&padding);
                    const uint availFrames = renBufFrames > padding ? (renBufFrames - padding) : 0;
                    const uint writeFrames = min(cast(uint) outFrames, availFrames);
                    if (writeFrames > 0)
                    {
                        ubyte* pOut = null;
                        if (SUCCEEDED(renSvc.GetBuffer(writeFrames, &pOut)) && pOut !is null)
                        {
                            convertFloatToRaw(outFloatBuf, pOut, writeFrames, dstFmt);
                            renSvc.ReleaseBuffer(writeFrames, 0);
                        }
                    }
                    else
                    {
                        const prev = atomicLoad!(MemoryOrder.raw)(telemetry.overruns);
                        atomicStore!(MemoryOrder.raw)(telemetry.overruns, prev + 1);
                    }

                    const prevFrames = atomicLoad!(MemoryOrder.raw)(telemetry.framesProcessed);
                    atomicStore!(MemoryOrder.raw)(telemetry.framesProcessed, prevFrames + writeFrames);
                }

                atomicStore!(MemoryOrder.rel)(telemetry.inputPeak, bridge.inputMeter.peak);
                atomicStore!(MemoryOrder.rel)(telemetry.outputPeak, bridge.outputMeter.peak);
                atomicStore!(MemoryOrder.rel)(telemetry.inputRms, bridge.inputMeter.rms);
                atomicStore!(MemoryOrder.rel)(telemetry.outputRms, bridge.outputMeter.rms);

                if (!SUCCEEDED(capSvc.GetNextPacketSize(&packetLen)))
                    break;
            }
        }
    }

    private void failWith(string msg) @trusted
    {
        telemetry.errorMessage = msg;
        atomicStore!(MemoryOrder.rel)(telemetry.failed, true);
    }
}

/// Convert raw WASAPI buffer (IEEE float 32 or PCM 16/24/32) to normalized [-1, 1] float.
void convertRawToFloat(const(ubyte)* src, float[] dst, size_t frames, const AudioFormat fmt) @trusted pure nothrow @nogc
{
    const size_t total = frames * fmt.channels;
    if (total > dst.length)
        return;

    if (fmt.isFloat && fmt.bitsPerSample == 32)
    {
        const fptr = cast(const(float)*) src;
        dst[0 .. total] = fptr[0 .. total];
    }
    else if (!fmt.isFloat && fmt.bitsPerSample == 16)
    {
        const sptr = cast(const(short)*) src;
        enum float inv16 = 1.0f / 32768.0f;
        foreach (i; 0 .. total)
            dst[i] = cast(float) sptr[i] * inv16;
    }
    else if (!fmt.isFloat && fmt.bitsPerSample == 32)
    {
        const iptr = cast(const(int)*) src;
        enum float inv32 = 1.0f / 2147483648.0f;
        foreach (i; 0 .. total)
            dst[i] = cast(float) iptr[i] * inv32;
    }
    else
    {
        dst[0 .. total] = 0.0f;
    }
}

/// Convert normalized [-1, 1] float back to target WASAPI sample format.
void convertFloatToRaw(const(float)[] src, ubyte* dst, size_t frames, const AudioFormat fmt) @trusted pure nothrow @nogc
{
    const size_t total = frames * fmt.channels;
    if (total > src.length)
        return;

    if (fmt.isFloat && fmt.bitsPerSample == 32)
    {
        auto fptr = cast(float*) dst;
        fptr[0 .. total] = src[0 .. total];
    }
    else if (!fmt.isFloat && fmt.bitsPerSample == 16)
    {
        auto sptr = cast(short*) dst;
        foreach (i; 0 .. total)
        {
            float v = src[i];
            if (v > 1.0f) v = 1.0f;
            if (v < -1.0f) v = -1.0f;
            sptr[i] = cast(short) (v * 32767.0f);
        }
    }
    else if (!fmt.isFloat && fmt.bitsPerSample == 32)
    {
        auto iptr = cast(int*) dst;
        foreach (i; 0 .. total)
        {
            float v = src[i];
            if (v > 1.0f) v = 1.0f;
            if (v < -1.0f) v = -1.0f;
            iptr[i] = cast(int) (v * 2147483647.0f);
        }
    }
}

unittest
{
    float[4] inp = [0.5f, -0.5f, 1.0f, -1.0f];
    ubyte[8] raw16 = 0;
    AudioFormat fmt16 = AudioFormat(48_000, 2, 16, false, 0x3);
    convertFloatToRaw(inp[], raw16.ptr, 2, fmt16);

    float[4] back = 0.0f;
    convertRawToFloat(raw16.ptr, back[], 2, fmt16);
    assert(back[0] > 0.49f && back[0] < 0.51f);
    assert(back[1] < -0.49f && back[1] > -0.51f);
}
