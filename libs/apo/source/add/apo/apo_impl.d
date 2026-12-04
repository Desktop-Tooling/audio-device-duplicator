/// Concrete Windows COM Audio Processing Object (`AddApoObject`) and
/// `IClassFactory` implementation. `APOProcess` runs strictly `@nogc nothrow`
/// inside `audiodg.exe` without heap allocations, locks, or GC pauses.
module add.apo.apo_impl;

version (Windows):

import core.atomic : atomicLoad, atomicOp, atomicStore, MemoryOrder;
import core.stdc.string : memcpy, memset;
import core.sys.windows.objbase : CoTaskMemAlloc;
import core.sys.windows.windows;

import add.apo.apo_com;
import add.core.format : MixdownMode;
import add.core.mixer : ChannelMixer;

private shared int gObjectCount = 0;
private shared int gLockCount = 0;

uint activeObjectOrLockCount() nothrow @nogc
{
    return cast(uint) (atomicLoad!(MemoryOrder.acq)(gObjectCount) + atomicLoad!(MemoryOrder.acq)(gLockCount));
}

/// Real-time COM Audio Processing Object for Audio Device Duplicator.
final class AddApoObject :
    IAudioProcessingObjectRT,
    IAudioProcessingObjectConfiguration,
    IAudioProcessingObject,
    IAudioSystemEffects
{
    private shared int refCount = 1;
    private bool initialized;
    private bool locked;
    private ushort inChannels = 2;
    private ushort outChannels = 2;
    private uint sampleRate = 48_000;
    private ChannelMixer mixer;
    private shared float masterGain = 1.0f;

    this() nothrow @nogc
    {
        atomicOp!"+="(gObjectCount, 1);
        mixer.configure(2, 2, MixdownMode.autoMatch, 1.0f);
    }

    ~this() nothrow @nogc
    {
        atomicOp!"-="(gObjectCount, 1);
    }

    void setGain(float gain) nothrow @nogc
    {
        atomicStore!(MemoryOrder.rel)(masterGain, gain);
    }

    extern (Windows):

    override HRESULT QueryInterface(const(GUID)* riid, void** ppvObject) nothrow
    {
        if (ppvObject is null)
            return E_POINTER;
        *ppvObject = null;

        if (*riid == IID_IUnknown_GUID || *riid == IID_IAudioProcessingObject_GUID)
            *ppvObject = cast(void*) cast(IAudioProcessingObject) this;
        else if (*riid == IID_IAudioProcessingObjectRT_GUID)
            *ppvObject = cast(void*) cast(IAudioProcessingObjectRT) this;
        else if (*riid == IID_IAudioProcessingObjectConfiguration_GUID)
            *ppvObject = cast(void*) cast(IAudioProcessingObjectConfiguration) this;
        else if (*riid == IID_IAudioSystemEffects_GUID)
            *ppvObject = cast(void*) cast(IAudioSystemEffects) this;
        else
            return E_NOINTERFACE;

        AddRef();
        return S_OK;
    }

    override ULONG AddRef() nothrow
    {
        return cast(ULONG) atomicOp!"+="(refCount, 1);
    }

    override ULONG Release() nothrow
    {
        const next = atomicOp!"-="(refCount, 1);
        if (next == 0)
        {
            import core.memory : GC;
            // Let runtime reclaim when COM host drops final reference outside RT callback
        }
        return cast(ULONG) next;
    }

    // --- IAudioProcessingObjectRT (strictly @nogc nothrow inside audiodg.exe) ---

    override void APOProcess(
        uint u32NumInputConnections,
        APO_CONNECTION_PROPERTY** ppInputConnections,
        uint u32NumOutputConnections,
        APO_CONNECTION_PROPERTY** ppOutputConnections
    ) nothrow @nogc
    {
        if (u32NumInputConnections == 0 || u32NumOutputConnections == 0
            || ppInputConnections is null || ppOutputConnections is null)
            return;

        auto inConn = ppInputConnections[0];
        auto outConn = ppOutputConnections[0];
        if (inConn is null || outConn is null)
            return;

        const frames = inConn.u32ValidFrameCount;
        outConn.u32ValidFrameCount = frames;

        if (frames == 0 || inConn.u32BufferFlags == APO_BUFFER_FLAGS.BUFFER_SILENT
            || inConn.u32BufferFlags == APO_BUFFER_FLAGS.BUFFER_INVALID)
        {
            outConn.u32BufferFlags = APO_BUFFER_FLAGS.BUFFER_SILENT;
            return;
        }

        const inPtr = cast(const(float)*) inConn.pBuffer;
        auto outPtr = cast(float*) outConn.pBuffer;
        if (inPtr is null || outPtr is null)
        {
            outConn.u32BufferFlags = APO_BUFFER_FLAGS.BUFFER_SILENT;
            return;
        }

        const g = atomicLoad!(MemoryOrder.acq)(masterGain);
        if (inChannels == outChannels && g == 1.0f)
        {
            const size_t bytes = cast(size_t) frames * inChannels * float.sizeof;
            if (inPtr != outPtr)
                memcpy(outPtr, inPtr, bytes);
        }
        else
        {
            ChannelMixer localMixer = mixer;
            localMixer.masterGain = g;
            const size_t inCount = cast(size_t) frames * inChannels;
            const size_t outCount = cast(size_t) frames * outChannels;
            localMixer.process(inPtr[0 .. inCount], outPtr[0 .. outCount], frames);
        }

        outConn.u32BufferFlags = APO_BUFFER_FLAGS.BUFFER_VALID;
    }

    override uint CalcInputFrames(uint u32OutputFrameCount) nothrow @nogc
    {
        return u32OutputFrameCount;
    }

    override uint CalcOutputFrames(uint u32InputFrameCount) nothrow @nogc
    {
        return u32InputFrameCount;
    }

    // --- IAudioProcessingObjectConfiguration ---

    override HRESULT LockForProcess(
        uint u32NumInputConnections,
        APO_CONNECTION_DESCRIPTOR** ppInputConnections,
        uint u32NumOutputConnections,
        APO_CONNECTION_DESCRIPTOR** ppOutputConnections
    ) nothrow
    {
        if (u32NumInputConnections != 1 || u32NumOutputConnections != 1
            || ppInputConnections is null || ppOutputConnections is null)
            return APOERR_NUM_CONNECTIONS_INVALID;

        if (ppInputConnections[0] !is null && ppInputConnections[0].pFormat !is null)
        {
            UNCOMPRESSEDAUDIOFORMAT fmt;
            if (SUCCEEDED(ppInputConnections[0].pFormat.GetUncompressedAudioFormat(&fmt)))
            {
                inChannels = cast(ushort) fmt.dwSamplesPerFrame;
                sampleRate = cast(uint) fmt.fFramesPerSecond;
            }
        }
        if (ppOutputConnections[0] !is null && ppOutputConnections[0].pFormat !is null)
        {
            UNCOMPRESSEDAUDIOFORMAT fmt;
            if (SUCCEEDED(ppOutputConnections[0].pFormat.GetUncompressedAudioFormat(&fmt)))
                outChannels = cast(ushort) fmt.dwSamplesPerFrame;
        }

        mixer.configure(inChannels, outChannels, MixdownMode.autoMatch,
            atomicLoad!(MemoryOrder.acq)(masterGain));
        locked = true;
        return S_OK;
    }

    override HRESULT UnlockForProcess() nothrow
    {
        locked = false;
        return S_OK;
    }

    // --- IAudioProcessingObject ---

    override HRESULT Reset()
    {
        return S_OK;
    }

    override HRESULT GetLatency(HNSTIME* pTime)
    {
        if (pTime is null)
            return E_POINTER;
        *pTime = 0; // Zero algorithmic delay
        return S_OK;
    }

    override HRESULT GetRegistrationProperties(APO_REG_PROPERTIES** ppRegProps)
    {
        if (ppRegProps is null)
            return E_POINTER;

        auto mem = cast(APO_REG_PROPERTIES*) CoTaskMemAlloc(APO_REG_PROPERTIES.sizeof);
        if (mem is null)
            return E_OUTOFMEMORY;
        memset(mem, 0, APO_REG_PROPERTIES.sizeof);

        mem.clsid = CLSID_AddAudioProcessingObject_GUID;
        mem.Flags = cast(APO_FLAG) (APO_FLAG.APO_FLAG_INPLACE | APO_FLAG.APO_FLAG_FRAMESPERSECOND_MUST_MATCH
            | APO_FLAG.APO_FLAG_BITSPERSAMPLE_MUST_MATCH);

        enum wstring name = "Audio Device Duplicator APO\0"w;
        enum wstring copy = "Copyright (c) 2026 Desktop-Tooling (MIT)\0"w;
        memcpy(mem.szFriendlyName.ptr, name.ptr, name.length * wchar.sizeof);
        memcpy(mem.szCopyrightInfo.ptr, copy.ptr, copy.length * wchar.sizeof);

        mem.u32MajorVersion = 1;
        mem.u32MinorVersion = 0;
        mem.u32MinInputConnections = 1;
        mem.u32MaxInputConnections = 1;
        mem.u32MinOutputConnections = 1;
        mem.u32MaxOutputConnections = 1;
        mem.u32MaxInstances = 32;
        mem.u32NumAPOInterfaces = 1;
        mem.iidAPOInterfaceList[0] = IID_IAudioProcessingObjectRT_GUID;

        *ppRegProps = mem;
        return S_OK;
    }

    override HRESULT Initialize(uint cbDataSize, ubyte* pbyData)
    {
        initialized = true;
        return S_OK;
    }

    override HRESULT IsInputFormatSupported(
        IAudioMediaType pOppositeFormat,
        IAudioMediaType pRequestedInputFormat,
        IAudioMediaType* ppSupportedInputFormat
    )
    {
        if (pRequestedInputFormat is null || ppSupportedInputFormat is null)
            return E_POINTER;
        *ppSupportedInputFormat = pRequestedInputFormat;
        pRequestedInputFormat.AddRef();
        return S_OK;
    }

    override HRESULT IsOutputFormatSupported(
        IAudioMediaType pOppositeFormat,
        IAudioMediaType pRequestedOutputFormat,
        IAudioMediaType* ppSupportedOutputFormat
    )
    {
        if (pRequestedOutputFormat is null || ppSupportedOutputFormat is null)
            return E_POINTER;
        *ppSupportedOutputFormat = pRequestedOutputFormat;
        pRequestedOutputFormat.AddRef();
        return S_OK;
    }

    override HRESULT GetInputChannelCount(uint* pu32ChannelCount)
    {
        if (pu32ChannelCount is null)
            return E_POINTER;
        *pu32ChannelCount = inChannels;
        return S_OK;
    }
}

/// COM ClassFactory instantiating `AddApoObject`.
final class AddApoClassFactory : add.apo.apo_com.IClassFactory
{
    private shared int refCount = 1;

    extern (Windows):

    override HRESULT QueryInterface(const(GUID)* riid, void** ppvObject) nothrow
    {
        if (ppvObject is null)
            return E_POINTER;
        *ppvObject = null;
        if (*riid == IID_IUnknown_GUID || *riid == IID_IClassFactory_GUID)
        {
            *ppvObject = cast(void*) cast(add.apo.apo_com.IClassFactory) this;
            AddRef();
            return S_OK;
        }
        return E_NOINTERFACE;
    }

    override ULONG AddRef() nothrow
    {
        return cast(ULONG) atomicOp!"+="(refCount, 1);
    }

    override ULONG Release() nothrow
    {
        return cast(ULONG) atomicOp!"-="(refCount, 1);
    }

    override HRESULT CreateInstance(IUnknown pUnkOuter, const(GUID)* riid, void** ppvObject) nothrow
    {
        if (ppvObject is null)
            return E_POINTER;
        *ppvObject = null;
        if (pUnkOuter !is null)
            return CLASS_E_NOAGGREGATION;

        try
        {
            auto obj = new AddApoObject();
            const hr = obj.QueryInterface(riid, ppvObject);
            obj.Release();
            return hr;
        }
        catch (Exception)
        {
            return E_OUTOFMEMORY;
        }
    }

    override HRESULT LockServer(BOOL fLock) nothrow
    {
        if (fLock)
            atomicOp!"+="(gLockCount, 1);
        else
            atomicOp!"-="(gLockCount, 1);
        return S_OK;
    }
}

unittest
{
    auto apo = new AddApoObject();
    scope (exit)
        apo.Release();

    float[4] inp = [0.25f, -0.5f, 0.75f, -0.25f];
    float[4] outp = 0.0f;

    APO_CONNECTION_PROPERTY inProp;
    inProp.pBuffer = cast(size_t) inp.ptr;
    inProp.u32ValidFrameCount = 2;
    inProp.u32BufferFlags = APO_BUFFER_FLAGS.BUFFER_VALID;
    inProp.u32Signature = APO_CONNECTION_PROPERTY_SIGNATURE;

    APO_CONNECTION_PROPERTY outProp;
    outProp.pBuffer = cast(size_t) outp.ptr;
    outProp.u32ValidFrameCount = 0;
    outProp.u32BufferFlags = APO_BUFFER_FLAGS.BUFFER_INVALID;
    outProp.u32Signature = APO_CONNECTION_PROPERTY_SIGNATURE;

    auto pIn = &inProp;
    auto pOut = &outProp;
    apo.APOProcess(1, &pIn, 1, &pOut);

    assert(outProp.u32ValidFrameCount == 2);
    assert(outProp.u32BufferFlags == APO_BUFFER_FLAGS.BUFFER_VALID);
    assert(outp[0] == 0.25f && outp[3] == -0.25f);
}
