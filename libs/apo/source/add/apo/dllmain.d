/// DLL entrypoint and standard COM in-process server exports (`add_apo.dll`).
module add.apo.dllmain;

version (Windows):

import core.sys.windows.dll : SimpleDllMain;
import core.sys.windows.windows;
import add.apo.apo_com;
import add.apo.apo_impl;

version (unittest) {}
else
{
    mixin SimpleDllMain;
}

private __gshared HMODULE gModule = null;

enum string APO_CLSID_STR = "{A4D2F810-7C3B-4E19-9D24-6B8E51A0C301}";

export extern (Windows) HRESULT DllGetClassObject(const(GUID)* rclsid, const(GUID)* riid, void** ppv) nothrow
{
    if (ppv is null)
        return E_POINTER;
    *ppv = null;

    if (rclsid is null || riid is null)
        return E_INVALIDARG;

    if (*rclsid != CLSID_AddAudioProcessingObject_GUID)
        return CLASS_E_CLASSNOTAVAILABLE;

    try
    {
        auto factory = new AddApoClassFactory();
        const hr = factory.QueryInterface(riid, ppv);
        factory.Release();
        return hr;
    }
    catch (Exception)
    {
        return E_OUTOFMEMORY;
    }
}

export extern (Windows) HRESULT DllCanUnloadNow() nothrow @nogc
{
    return activeObjectOrLockCount() == 0 ? S_OK : S_FALSE;
}

export extern (Windows) HRESULT DllRegisterServer() nothrow
{
    try
    {
        import std.utf : toUTF16z;

        wchar[520] dllPath = 0;
        const pathChars = GetModuleFileNameW(GetModuleHandleW("add_apo.dll"w.ptr), dllPath.ptr, dllPath.length);
        if (pathChars == 0)
            return E_FAIL;

        const clsidKey = `CLSID\` ~ APO_CLSID_STR;
        const inprocKey = clsidKey ~ `\InprocServer32`;

        HKEY hk = null;
        if (RegCreateKeyExW(HKEY_CLASSES_ROOT, clsidKey.toUTF16z(), 0, null, 0, KEY_SET_VALUE, null, &hk, null)
            != ERROR_SUCCESS || hk is null)
            return E_ACCESSDENIED;
        scope (exit)
            RegCloseKey(hk);

        enum wstring desc = "Audio Device Duplicator APO\0"w;
        RegSetValueExW(hk, null, 0, REG_SZ, cast(const(ubyte)*) desc.ptr, cast(uint) (desc.length * wchar.sizeof));

        HKEY hkInproc = null;
        if (RegCreateKeyExW(HKEY_CLASSES_ROOT, inprocKey.toUTF16z(), 0, null, 0, KEY_SET_VALUE, null, &hkInproc, null)
            != ERROR_SUCCESS || hkInproc is null)
            return E_ACCESSDENIED;
        scope (exit)
            RegCloseKey(hkInproc);

        RegSetValueExW(hkInproc, null, 0, REG_SZ,
            cast(const(ubyte)*) dllPath.ptr, cast(uint) ((pathChars + 1) * wchar.sizeof));

        enum wstring both = "Both\0"w;
        RegSetValueExW(hkInproc, "ThreadingModel"w.ptr, 0, REG_SZ,
            cast(const(ubyte)*) both.ptr, cast(uint) (both.length * wchar.sizeof));

        return S_OK;
    }
    catch (Exception)
    {
        return E_FAIL;
    }
}

export extern (Windows) HRESULT DllUnregisterServer() nothrow
{
    try
    {
        import std.utf : toUTF16z;
        const inprocKey = `CLSID\` ~ APO_CLSID_STR ~ `\InprocServer32`;
        const clsidKey = `CLSID\` ~ APO_CLSID_STR;
        RegDeleteKeyW(HKEY_CLASSES_ROOT, inprocKey.toUTF16z());
        RegDeleteKeyW(HKEY_CLASSES_ROOT, clsidKey.toUTF16z());
        return S_OK;
    }
    catch (Exception)
    {
        return E_FAIL;
    }
}
