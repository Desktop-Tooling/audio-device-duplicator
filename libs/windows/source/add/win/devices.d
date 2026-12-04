/// Windows Core Audio device enumeration, format inspection, and format syncing.
module add.win.devices;

import add.core.format : AudioFormat, formatSummary;
import add.core.identity : DeviceIdentity, EndpointFlow, detectVirtualCable,
    extractEndpointGuid, extractVidPid;
import add.win.apo_registry : hasAnyApoRegistered;

/// Enumerate all active/present Windows audio capture and render endpoints.
/// Read-only operation; safe for automated diagnostics and UI refresh.
DeviceIdentity[] enumerateAudioDevices(bool includeUnplugged = false) @trusted
{
    version (Windows)
    {
        import core.sys.windows.com : CoInitializeEx, CoUninitialize, CoCreateInstance,
            CLSCTX_ALL, COINIT_MULTITHREADED, RPC_E_CHANGED_MODE;
        import core.sys.windows.windows : SUCCEEDED, S_OK, STGM_READ, DWORD, LPWSTR, GUID;
        import add.win.com_audio;

        DeviceIdentity[] result;
        const hrInit = CoInitializeEx(null, COINIT_MULTITHREADED);
        const bool needUninit = SUCCEEDED(hrInit);
        if (!needUninit && hrInit != RPC_E_CHANGED_MODE)
            return result;
        scope (exit)
        {
            if (needUninit)
                CoUninitialize();
        }

        IMMDeviceEnumerator enumerator;
        const clsid = CLSID_MMDeviceEnumerator_GUID;
        const iid = IID_IMMDeviceEnumerator_GUID;
        if (!SUCCEEDED(CoCreateInstance(&clsid, null, CLSCTX_ALL, &iid, cast(void**) &enumerator))
            || enumerator is null)
            return result;
        scope (exit)
            enumerator.Release();

        string defaultCaptureId = getDefaultEndpointId(enumerator, EDataFlow.eCapture);
        string defaultRenderId = getDefaultEndpointId(enumerator, EDataFlow.eRender);

        const DWORD mask = includeUnplugged ? DEVICE_STATEMASK_ALL : DEVICE_STATE_ACTIVE;
        collectFlowDevices(enumerator, EDataFlow.eCapture, EndpointFlow.capture, mask, defaultCaptureId, result);
        collectFlowDevices(enumerator, EDataFlow.eRender, EndpointFlow.render, mask, defaultRenderId, result);
        return result;
    }
    else
    {
        return [
            DeviceIdentity(
                "{0.0.1.00000000}.{MOCK-CAP-01}", "{MOCK-CAP-01}",
                "Mock Studio Microphone", "{MOCK-CONT-1}", `USB\VID_0000&PID_0001\0`,
                "VID_0000&PID_0001", EndpointFlow.capture, true, true, false, false,
                AudioFormat(44_100, 1, 16, false, 0x4)
            ),
            DeviceIdentity(
                "{0.0.0.00000000}.{MOCK-REN-01}", "{MOCK-REN-01}",
                "Audio Device Duplicator (Cable Input)", "{MOCK-CONT-2}", `ROOT\ADDVIRTUALCABLE\0000`,
                "", EndpointFlow.render, false, true, true, true,
                AudioFormat(48_000, 2, 32, true, 0x3)
            ),
        ];
    }
}

version (Windows)
{
    import core.sys.windows.com : CLSCTX_ALL;
    import core.sys.windows.windows : SUCCEEDED, STGM_READ, DWORD, LPWSTR, GUID;
    import add.win.com_audio;

    private string getDefaultEndpointId(IMMDeviceEnumerator enumerator, EDataFlow flow) @trusted
    {
        IMMDevice dev;
        if (!SUCCEEDED(enumerator.GetDefaultAudioEndpoint(flow, ERole.eConsole, &dev)) || dev is null)
            return "";
        scope (exit)
            dev.Release();

        LPWSTR wid = null;
        if (!SUCCEEDED(dev.GetId(&wid)) || wid is null)
            return "";
        scope (exit)
            CoTaskMemFree(wid);
        return wstringFromPtr(wid);
    }

    private void collectFlowDevices(
        IMMDeviceEnumerator enumerator,
        EDataFlow dataFlow,
        EndpointFlow flow,
        DWORD stateMask,
        string defaultId,
        ref DeviceIdentity[] outDevices
    ) @trusted
    {
        IMMDeviceCollection coll;
        if (!SUCCEEDED(enumerator.EnumAudioEndpoints(dataFlow, stateMask, &coll)) || coll is null)
            return;
        scope (exit)
            coll.Release();

        uint count = 0;
        if (!SUCCEEDED(coll.GetCount(&count)))
            return;

        foreach (i; 0 .. count)
        {
            IMMDevice dev;
            if (!SUCCEEDED(coll.Item(i, &dev)) || dev is null)
                continue;
            scope (exit)
                dev.Release();

            DeviceIdentity id;
            id.flow = flow;

            LPWSTR wid = null;
            if (SUCCEEDED(dev.GetId(&wid)) && wid !is null)
            {
                id.endpointId = wstringFromPtr(wid);
                id.endpointGuid = extractEndpointGuid(id.endpointId);
                CoTaskMemFree(wid);
            }
            id.isDefault = (id.endpointId.length && id.endpointId == defaultId);

            DWORD state = 0;
            if (SUCCEEDED(dev.GetState(&state)))
                id.isActive = (state == DEVICE_STATE_ACTIVE);

            IPropertyStore props;
            if (SUCCEEDED(dev.OpenPropertyStore(STGM_READ, &props)) && props !is null)
            {
                scope (exit)
                    props.Release();

                id.friendlyName = readPropString(props, PKEY_Device_FriendlyName);
                id.instanceId = readPropString(props, PKEY_Device_InstanceId);
                id.containerId = readPropGuid(props, PKEY_Device_ContainerId);
                id.hardwareVidPid = extractVidPid(id.instanceId);
                id.activeFormat = readPropDeviceFormat(props);
            }

            // Fallback to IAudioClient::GetMixFormat if PKEY_AudioEngine_DeviceFormat was empty
            if (!id.activeFormat.isValid())
                id.activeFormat = queryMixFormat(dev);

            id.isVirtualCable = detectVirtualCable(id.friendlyName, id.instanceId);
            id.apoInstalled = hasAnyApoRegistered(flow, id.endpointGuid);

            if (!id.friendlyName.length)
                id.friendlyName = id.endpointGuid;

            outDevices ~= id;
        }
    }

    private string readPropString(IPropertyStore props, const PROPERTYKEY key) @trusted
    {
        PROPVARIANT pv;
        if (!SUCCEEDED(props.GetValue(&key, &pv)))
            return "";
        scope (exit)
            PropVariantClear(&pv);

        if (pv.vt == VT_LPWSTR && pv.pwszVal !is null)
            return wstringFromPtr(pv.pwszVal);
        return "";
    }

    private string readPropGuid(IPropertyStore props, const PROPERTYKEY key) @trusted
    {
        PROPVARIANT pv;
        if (!SUCCEEDED(props.GetValue(&key, &pv)))
            return "";
        scope (exit)
            PropVariantClear(&pv);

        if (pv.vt == VT_CLSID && pv.puuid !is null)
            return guidToString(*pv.puuid);
        return "";
    }

    private AudioFormat readPropDeviceFormat(IPropertyStore props) @trusted
    {
        AudioFormat fmt;
        PROPVARIANT pv;
        const key = PKEY_AudioEngine_DeviceFormat;
        if (!SUCCEEDED(props.GetValue(&key, &pv)))
            return fmt;
        scope (exit)
            PropVariantClear(&pv);

        if (pv.vt == VT_BLOB && pv.blob.cbSize >= WAVEFORMATEX.sizeof && pv.blob.pBlobData !is null)
        {
            const wfx = cast(const(WAVEFORMATEX)*) pv.blob.pBlobData;
            fmt = waveFormatToAudioFormat(wfx);
        }
        return fmt;
    }

    private AudioFormat queryMixFormat(IMMDevice dev) @trusted
    {
        AudioFormat fmt;
        IAudioClient client;
        const iid = IID_IAudioClient_GUID;
        if (!SUCCEEDED(dev.Activate(&iid, CLSCTX_ALL, null, cast(void**) &client)) || client is null)
            return fmt;
        scope (exit)
            client.Release();

        WAVEFORMATEX* wfx = null;
        if (SUCCEEDED(client.GetMixFormat(&wfx)) && wfx !is null)
        {
            fmt = waveFormatToAudioFormat(wfx);
            CoTaskMemFree(wfx);
        }
        return fmt;
    }
}

unittest
{
    // Verify read-only enumeration executes safely on this machine without error
    auto devs = enumerateAudioDevices();
    foreach (ref d; devs)
    {
        assert(d.endpointGuid.length > 0);
        assert(d.friendlyName.length > 0);
    }
}
