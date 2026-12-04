/// Exact Windows Audio Processing Object (APO) COM interface bindings & ABI
/// structs derived from Windows Kits 10.0.26100.0 (`audioenginebaseapo.h`,
/// `AudioAPOTypes.h`, `audiomediatype.h`).
module add.apo.apo_com;

version (Windows):

public import core.sys.windows.windows;
public import core.sys.windows.com : IUnknown;
import core.sys.windows.objidl : PROPVARIANT;

alias HNSTIME = long;

enum : uint
{
    APO_CONNECTION_DESCRIPTOR_SIGNATURE  = 0x41434453, // 'ACDS'
    APO_CONNECTION_PROPERTY_SIGNATURE    = 0x41435053, // 'ACPS'
    APO_CONNECTION_PROPERTY_V2_SIGNATURE = 0x41435032, // 'ACP2'
}

enum APO_BUFFER_FLAGS : uint
{
    BUFFER_INVALID = 0,
    BUFFER_VALID   = 1,
    BUFFER_SILENT  = 2,
}

enum APO_CONNECTION_BUFFER_TYPE : uint
{
    APO_CONNECTION_BUFFER_TYPE_ALLOCATED = 0,
    APO_CONNECTION_BUFFER_TYPE_EXTERNAL  = 1,
    APO_CONNECTION_BUFFER_TYPE_DEPENDANT = 2,
}

enum APO_FLAG : uint
{
    APO_FLAG_NONE                        = 0x0,
    APO_FLAG_INPLACE                     = 0x1,
    APO_FLAG_SAMPLESPERFRAME_MUST_MATCH  = 0x2,
    APO_FLAG_FRAMESPERSECOND_MUST_MATCH  = 0x4,
    APO_FLAG_BITSPERSAMPLE_MUST_MATCH    = 0x8,
    APO_FLAG_MIXER                       = 0x10,
    APO_FLAG_DEFAULT                     = 0x2 | 0x4 | 0x8,
}

struct APO_CONNECTION_PROPERTY
{
    size_t           pBuffer;
    uint             u32ValidFrameCount;
    APO_BUFFER_FLAGS u32BufferFlags;
    uint             u32Signature;
}

struct APO_CONNECTION_DESCRIPTOR
{
    APO_CONNECTION_BUFFER_TYPE Type;
    size_t                     pBuffer;
    uint                       u32MaxFrameCount;
    IAudioMediaType            pFormat;
    uint                       u32Signature;
}

struct APO_REG_PROPERTIES
{
    GUID     clsid;
    APO_FLAG Flags;
    wchar[256] szFriendlyName;
    wchar[256] szCopyrightInfo;
    uint     u32MajorVersion;
    uint     u32MinorVersion;
    uint     u32MinInputConnections;
    uint     u32MaxInputConnections;
    uint     u32MinOutputConnections;
    uint     u32MaxOutputConnections;
    uint     u32MaxInstances;
    uint     u32NumAPOInterfaces;
    GUID[4]  iidAPOInterfaceList;
}

struct UNCOMPRESSEDAUDIOFORMAT
{
    GUID  guidFormatType;
    DWORD dwSamplesPerFrame;
    DWORD dwBytesPerSampleContainer;
    DWORD dwValidBitsPerSample;
    float fFramesPerSecond;
    DWORD dwChannelMask;
}

// Custom CLSID for Audio Device Duplicator APO: {A4D2F810-7C3B-4E19-9D24-6B8E51A0C301}
enum GUID CLSID_AddAudioProcessingObject_GUID = GUID(
    0xA4D2F810, 0x7C3B, 0x4E19, [0x9D, 0x24, 0x6B, 0x8E, 0x51, 0xA0, 0xC3, 0x01]
);

// IID_IUnknown = {00000000-0000-0000-C000-000000000046}
enum GUID IID_IUnknown_GUID = GUID(
    0x00000000, 0x0000, 0x0000, [0xC0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x46]
);

// IID_IClassFactory = {00000001-0000-0000-C000-000000000046}
enum GUID IID_IClassFactory_GUID = GUID(
    0x00000001, 0x0000, 0x0000, [0xC0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x46]
);

// IID_IAudioMediaType = {4E997F73-B71F-4798-873B-ED7DFCF15B4D}
enum GUID IID_IAudioMediaType_GUID = GUID(
    0x4E997F73, 0xB71F, 0x4798, [0x87, 0x3B, 0xED, 0x7D, 0xFC, 0xF1, 0x5B, 0x4D]
);

// IID_IAudioProcessingObjectRT = {9E1D6A6D-DDBC-4E95-A4C7-AD64BA37846C}
enum GUID IID_IAudioProcessingObjectRT_GUID = GUID(
    0x9E1D6A6D, 0xDDBC, 0x4E95, [0xA4, 0xC7, 0xAD, 0x64, 0xBA, 0x37, 0x84, 0x6C]
);

// IID_IAudioProcessingObjectConfiguration = {0E5ED805-ABA6-49c3-8F9A-2B8C889C4FA8}
enum GUID IID_IAudioProcessingObjectConfiguration_GUID = GUID(
    0x0E5ED805, 0xABA6, 0x49C3, [0x8F, 0x9A, 0x2B, 0x8C, 0x88, 0x9C, 0x4F, 0xA8]
);

// IID_IAudioProcessingObject = {FD7F2B29-24D0-4b5c-B177-592C39F9CA10}
enum GUID IID_IAudioProcessingObject_GUID = GUID(
    0xFD7F2B29, 0x24D0, 0x4B5C, [0xB1, 0x77, 0x59, 0x2C, 0x39, 0xF9, 0xCA, 0x10]
);

// IID_IAudioSystemEffects = {5FA00F27-ADD6-499a-8A9D-6B98521FA75B}
enum GUID IID_IAudioSystemEffects_GUID = GUID(
    0x5FA00F27, 0xADD6, 0x499A, [0x8A, 0x9D, 0x6B, 0x98, 0x52, 0x1F, 0xA7, 0x5B]
);

enum HRESULT APOERR_ALREADY_INITIALIZED        = cast(HRESULT) 0x887D0001;
enum HRESULT APOERR_NOT_INITIALIZED            = cast(HRESULT) 0x887D0002;
enum HRESULT APOERR_FORMAT_NOT_SUPPORTED       = cast(HRESULT) 0x887D0003;
enum HRESULT APOERR_NUM_CONNECTIONS_INVALID    = cast(HRESULT) 0x887D0007;

extern (Windows)
{

interface IClassFactory : IUnknown
{
    nothrow:
    HRESULT CreateInstance(IUnknown pUnkOuter, const(GUID)* riid, void** ppvObject);
    HRESULT LockServer(BOOL fLock);
}

interface IAudioMediaType : IUnknown
{
    nothrow:
    HRESULT IsCompressedFormat(BOOL* pfCompressed);
    HRESULT IsEqual(IAudioMediaType pIAudioType, DWORD* pdwFlags);
    const(void)* GetAudioFormat();
    HRESULT GetUncompressedAudioFormat(UNCOMPRESSEDAUDIOFORMAT* pUncompressedAudioFormat);
}

interface IAudioProcessingObjectRT : IUnknown
{
    nothrow @nogc:
    void APOProcess(
        uint u32NumInputConnections,
        APO_CONNECTION_PROPERTY** ppInputConnections,
        uint u32NumOutputConnections,
        APO_CONNECTION_PROPERTY** ppOutputConnections
    );
    uint CalcInputFrames(uint u32OutputFrameCount);
    uint CalcOutputFrames(uint u32InputFrameCount);
}

interface IAudioProcessingObjectConfiguration : IUnknown
{
    nothrow:
    HRESULT LockForProcess(
        uint u32NumInputConnections,
        APO_CONNECTION_DESCRIPTOR** ppInputConnections,
        uint u32NumOutputConnections,
        APO_CONNECTION_DESCRIPTOR** ppOutputConnections
    );
    HRESULT UnlockForProcess();
}

interface IAudioProcessingObject : IUnknown
{
    HRESULT Reset();
    HRESULT GetLatency(HNSTIME* pTime);
    HRESULT GetRegistrationProperties(APO_REG_PROPERTIES** ppRegProps);
    HRESULT Initialize(uint cbDataSize, ubyte* pbyData);
    HRESULT IsInputFormatSupported(
        IAudioMediaType pOppositeFormat,
        IAudioMediaType pRequestedInputFormat,
        IAudioMediaType* ppSupportedInputFormat
    );
    HRESULT IsOutputFormatSupported(
        IAudioMediaType pOppositeFormat,
        IAudioMediaType pRequestedOutputFormat,
        IAudioMediaType* ppSupportedOutputFormat
    );
    HRESULT GetInputChannelCount(uint* pu32ChannelCount);
}

interface IAudioSystemEffects : IUnknown
{
}

} // extern (Windows)
