/// Windows Core Audio (MMDeviceAPI + WASAPI + PropertyStore) COM bindings and
/// exact SDK IIDs/PROPERTYKEYs from Windows Kits 10.0.26100.0.
module add.win.com_audio;

version (Windows):

public import core.sys.windows.windows;
public import core.sys.windows.com : IUnknown;
public import core.sys.windows.objidl : PROPVARIANT, STATSTG;
public import core.sys.windows.wtypes : VARTYPE;

enum VARTYPE VT_LPWSTR = 31;
enum VARTYPE VT_BLOB   = 65;
enum VARTYPE VT_CLSID  = 72;

extern (Windows) void CoTaskMemFree(void* pv) nothrow @nogc;

alias REFERENCE_TIME = long;

enum : uint
{
    DEVICE_STATE_ACTIVE     = 0x00000001,
    DEVICE_STATE_DISABLED   = 0x00000002,
    DEVICE_STATE_NOTPRESENT = 0x00000004,
    DEVICE_STATE_UNPLUGGED  = 0x00000008,
    DEVICE_STATEMASK_ALL    = 0x0000000F,
}

enum EDataFlow : uint
{
    eRender = 0,
    eCapture = 1,
    eAll = 2,
}

enum ERole : uint
{
    eConsole = 0,
    eMultimedia = 1,
    eCommunications = 2,
}

enum AUDCLNT_SHAREMODE : uint
{
    AUDCLNT_SHAREMODE_SHARED = 0,
    AUDCLNT_SHAREMODE_EXCLUSIVE = 1,
}

enum : uint
{
    AUDCLNT_STREAMFLAGS_CROSSPROCESS        = 0x00010000,
    AUDCLNT_STREAMFLAGS_LOOPBACK            = 0x00020000,
    AUDCLNT_STREAMFLAGS_EVENTCALLBACK       = 0x00040000,
    AUDCLNT_STREAMFLAGS_NOPERSIST           = 0x00080000,
    AUDCLNT_STREAMFLAGS_RATEADJUST          = 0x00100000,
    AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM      = 0x80000000,
    AUDCLNT_STREAMFLAGS_SRC_DEFAULT_QUALITY = 0x08000000,
}

enum : uint
{
    AUDCLNT_BUFFERFLAGS_DATA_DISCONTINUITY = 0x1,
    AUDCLNT_BUFFERFLAGS_SILENT             = 0x2,
    AUDCLNT_BUFFERFLAGS_TIMESTAMP_ERROR    = 0x4,
}

enum ushort WAVE_FORMAT_PCM        = 1;
enum ushort WAVE_FORMAT_IEEE_FLOAT = 3;
enum ushort WAVE_FORMAT_EXTENSIBLE = 0xFFFE;

align(1)
struct WAVEFORMATEX
{
    ushort wFormatTag;
    ushort nChannels;
    uint   nSamplesPerSec;
    uint   nAvgBytesPerSec;
    ushort nBlockAlign;
    ushort wBitsPerSample;
    ushort cbSize;
}

align(1)
struct WAVEFORMATEXTENSIBLE
{
    WAVEFORMATEX Format;
    union SamplesUnion
    {
        ushort wValidBitsPerSample;
        ushort wSamplesPerBlock;
        ushort wReserved;
    }
    SamplesUnion Samples;
    uint dwChannelMask;
    GUID SubFormat;
}

struct PROPERTYKEY
{
    GUID fmtid;
    uint pid;
}

// KSDATAFORMAT_SUBTYPE_PCM = {00000001-0000-0010-8000-00aa00389b71}
enum GUID KSDATAFORMAT_SUBTYPE_PCM_GUID = GUID(
    0x00000001, 0x0000, 0x0010, [0x80, 0x00, 0x00, 0xaa, 0x00, 0x38, 0x9b, 0x71]
);

// KSDATAFORMAT_SUBTYPE_IEEE_FLOAT = {00000003-0000-0010-8000-00aa00389b71}
enum GUID KSDATAFORMAT_SUBTYPE_IEEE_FLOAT_GUID = GUID(
    0x00000003, 0x0000, 0x0010, [0x80, 0x00, 0x00, 0xaa, 0x00, 0x38, 0x9b, 0x71]
);

// CLSID_MMDeviceEnumerator = {BCDE0395-E52F-467C-8E3D-C4579291692E}
enum GUID CLSID_MMDeviceEnumerator_GUID = GUID(
    0xBCDE0395, 0xE52F, 0x467C, [0x8E, 0x3D, 0xC4, 0x57, 0x92, 0x91, 0x69, 0x2E]
);

// IID_IMMDeviceEnumerator = {A95664D2-9614-4F35-A746-DE8DB63617E6}
enum GUID IID_IMMDeviceEnumerator_GUID = GUID(
    0xA95664D2, 0x9614, 0x4F35, [0xA7, 0x46, 0xDE, 0x8D, 0xB6, 0x36, 0x17, 0xE6]
);

// IID_IMMNotificationClient = {7991EEC9-7E89-4D85-8390-6C703CEC60C0}
enum GUID IID_IMMNotificationClient_GUID = GUID(
    0x7991EEC9, 0x7E89, 0x4D85, [0x83, 0x90, 0x6C, 0x70, 0x3C, 0xEC, 0x60, 0xC0]
);

// IID_IMMEndpoint = {1BE09788-6894-4089-8586-9A2A6C265AC5}
enum GUID IID_IMMEndpoint_GUID = GUID(
    0x1BE09788, 0x6894, 0x4089, [0x85, 0x86, 0x9A, 0x2A, 0x6C, 0x26, 0x5A, 0xC5]
);

// IID_IAudioClient = {1CB9AD4C-DBFA-4c32-B178-C2F568A703B2}
enum GUID IID_IAudioClient_GUID = GUID(
    0x1CB9AD4C, 0xDBFA, 0x4C32, [0xB1, 0x78, 0xC2, 0xF5, 0x68, 0xA7, 0x03, 0xB2]
);

// IID_IAudioRenderClient = {F294ACFC-3146-4483-A7BF-ADDCA7C260E2}
enum GUID IID_IAudioRenderClient_GUID = GUID(
    0xF294ACFC, 0x3146, 0x4483, [0xA7, 0xBF, 0xAD, 0xDC, 0xA7, 0xC2, 0x60, 0xE2]
);

// IID_IAudioCaptureClient = {C8ADBD64-E71E-48a0-A4DE-185C395CD317}
enum GUID IID_IAudioCaptureClient_GUID = GUID(
    0xC8ADBD64, 0xE71E, 0x48A0, [0xA4, 0xDE, 0x18, 0x5C, 0x39, 0x5C, 0xD3, 0x17]
);

// PKEYs
enum PROPERTYKEY PKEY_Device_FriendlyName = PROPERTYKEY(
    GUID(0xa45c254e, 0xdf1c, 0x4efd, [0x80, 0x20, 0x67, 0xd1, 0x46, 0xa8, 0x50, 0xe0]), 14
);

enum PROPERTYKEY PKEY_Device_InstanceId = PROPERTYKEY(
    GUID(0x78c34fc8, 0x104a, 0x4aca, [0x9e, 0xa4, 0x52, 0x4d, 0x52, 0x99, 0x6e, 0x57]), 256
);

enum PROPERTYKEY PKEY_Device_ContainerId = PROPERTYKEY(
    GUID(0x8c7ed206, 0x3f8a, 0x4827, [0xb3, 0xab, 0xae, 0x9e, 0x1f, 0xae, 0xfc, 0x6c]), 2
);

enum PROPERTYKEY PKEY_AudioEngine_DeviceFormat = PROPERTYKEY(
    GUID(0xf19f064d, 0x082c, 0x4e27, [0xbc, 0x73, 0x68, 0x82, 0xa1, 0xbb, 0x8e, 0x4c]), 0
);

extern (Windows) nothrow
{

interface IPropertyStore : IUnknown
{
    HRESULT GetCount(uint* cProps);
    HRESULT GetAt(uint iProp, PROPERTYKEY* pkey);
    HRESULT GetValue(const(PROPERTYKEY)* key, PROPVARIANT* pv);
    HRESULT SetValue(const(PROPERTYKEY)* key, const(PROPVARIANT)* propvar);
    HRESULT Commit();
}

interface IMMNotificationClient : IUnknown
{
    HRESULT OnDeviceStateChanged(LPCWSTR pwstrDeviceId, DWORD dwNewState);
    HRESULT OnDeviceAdded(LPCWSTR pwstrDeviceId);
    HRESULT OnDeviceRemoved(LPCWSTR pwstrDeviceId);
    HRESULT OnDefaultDeviceChanged(EDataFlow flow, ERole role, LPCWSTR pwstrDefaultDeviceId);
    HRESULT OnPropertyValueChanged(LPCWSTR pwstrDeviceId, const PROPERTYKEY key);
}

interface IMMEndpoint : IUnknown
{
    HRESULT GetDataFlow(EDataFlow* pDataFlow);
}

interface IMMDevice : IUnknown
{
    HRESULT Activate(const(GUID)* iid, DWORD dwClsCtx, PROPVARIANT* pActivationParams, void** ppInterface);
    HRESULT OpenPropertyStore(DWORD stgmAccess, IPropertyStore* ppProperties);
    HRESULT GetId(LPWSTR* ppstrId);
    HRESULT GetState(DWORD* pdwState);
}

interface IMMDeviceCollection : IUnknown
{
    HRESULT GetCount(uint* pcDevices);
    HRESULT Item(uint nDevice, IMMDevice* ppDevice);
}

interface IMMDeviceEnumerator : IUnknown
{
    HRESULT EnumAudioEndpoints(EDataFlow dataFlow, DWORD dwStateMask, IMMDeviceCollection* ppDevices);
    HRESULT GetDefaultAudioEndpoint(EDataFlow dataFlow, ERole role, IMMDevice* ppEndpoint);
    HRESULT GetDevice(LPCWSTR pwstrId, IMMDevice* ppDevice);
    HRESULT RegisterEndpointNotificationCallback(IMMNotificationClient pClient);
    HRESULT UnregisterEndpointNotificationCallback(IMMNotificationClient pClient);
}

interface IAudioClient : IUnknown
{
    nothrow:
    HRESULT Initialize(
        AUDCLNT_SHAREMODE ShareMode,
        DWORD StreamFlags,
        REFERENCE_TIME hnsBufferDuration,
        REFERENCE_TIME hnsPeriodicity,
        const(WAVEFORMATEX)* pFormat,
        const(GUID)* AudioSessionGuid
    );
    HRESULT GetBufferSize(uint* pNumBufferFrames);
    HRESULT GetStreamLatency(REFERENCE_TIME* phnsLatency);
    HRESULT GetCurrentPadding(uint* pNumPaddingFrames);
    HRESULT IsFormatSupported(
        AUDCLNT_SHAREMODE ShareMode,
        const(WAVEFORMATEX)* pFormat,
        WAVEFORMATEX** ppClosestMatch
    );
    HRESULT GetMixFormat(WAVEFORMATEX** ppDeviceFormat);
    HRESULT GetDevicePeriod(REFERENCE_TIME* phnsDefaultDevicePeriod, REFERENCE_TIME* phnsMinimumDevicePeriod);
    HRESULT Start();
    HRESULT Stop();
    HRESULT Reset();
    HRESULT SetEventHandle(HANDLE eventHandle);
    HRESULT GetService(const(GUID)* riid, void** ppv);
}

interface IAudioRenderClient : IUnknown
{
    nothrow:
    HRESULT GetBuffer(uint NumFramesRequested, ubyte** ppData);
    HRESULT ReleaseBuffer(uint NumFramesWritten, DWORD dwFlags);
}

interface IAudioCaptureClient : IUnknown
{
    nothrow:
    HRESULT GetBuffer(
        ubyte** ppData,
        uint* pNumFramesToRead,
        DWORD* pdwFlags,
        ulong* pu64DevicePosition,
        ulong* pu64QPCPosition
    );
    HRESULT ReleaseBuffer(uint NumFramesRead);
    HRESULT GetNextPacketSize(uint* pNumFramesInNextPacket);
}

// Ole32 / PropSys / Avrt functions
HRESULT PropVariantClear(PROPVARIANT* pvar);
HANDLE AvSetMmThreadCharacteristicsW(LPCWSTR TaskName, DWORD* TaskIndex);
BOOL AvRevertMmThreadCharacteristics(HANDLE AvrtHandle);

} // extern (Windows) nothrow

/// Format a Windows GUID as `{XXXXXXXX-XXXX-XXXX-XXXX-XXXXXXXXXXXX}`.
string guidToString(const(GUID) g) @trusted
{
    import std.format : format;
    return format("{%08X-%04X-%04X-%02X%02X-%02X%02X%02X%02X%02X%02X}",
        g.Data1, g.Data2, g.Data3,
        g.Data4[0], g.Data4[1],
        g.Data4[2], g.Data4[3], g.Data4[4], g.Data4[5], g.Data4[6], g.Data4[7]);
}

/// Convert a UTF-16 null-terminated LPWSTR to UTF-8 D `string`.
string wstringFromPtr(const(wchar)* p) @trusted
{
    import std.conv : to;
    if (p is null)
        return "";
    size_t len = 0;
    while (p[len] != 0)
        len++;
    if (len == 0)
        return "";
    return p[0 .. len].to!string;
}

/// Convert `WAVEFORMATEX*` (or `WAVEFORMATEXTENSIBLE*`) to `add.core.format.AudioFormat`.
auto waveFormatToAudioFormat(const(WAVEFORMATEX)* wfx) @trusted nothrow @nogc
{
    import add.core.format : AudioFormat;
    AudioFormat fmt;
    if (wfx is null)
        return fmt;

    fmt.sampleRate = wfx.nSamplesPerSec;
    fmt.channels = wfx.nChannels;
    fmt.bitsPerSample = wfx.wBitsPerSample;

    if (wfx.wFormatTag == WAVE_FORMAT_IEEE_FLOAT)
    {
        fmt.isFloat = true;
    }
    else if (wfx.wFormatTag == WAVE_FORMAT_PCM)
    {
        fmt.isFloat = false;
    }
    else if (wfx.wFormatTag == WAVE_FORMAT_EXTENSIBLE && wfx.cbSize >= 22)
    {
        const ext = cast(const(WAVEFORMATEXTENSIBLE)*) wfx;
        fmt.channelMask = ext.dwChannelMask;
        fmt.isFloat = (ext.SubFormat == KSDATAFORMAT_SUBTYPE_IEEE_FLOAT_GUID);
        if (ext.Samples.wValidBitsPerSample > 0)
            fmt.bitsPerSample = ext.Samples.wValidBitsPerSample;
    }

    if (fmt.channelMask == 0)
        fmt.channelMask = fmt.channels == 1 ? 0x4 : 0x3;
    return fmt;
}
