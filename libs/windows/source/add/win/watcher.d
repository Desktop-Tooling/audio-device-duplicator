/// Self-healing Windows Core Audio endpoint watcher (`IMMNotificationClient`).
///
/// Listens for slow-boot USB/Bluetooth device arrivals, reconnects, and
/// property changes (`OnDeviceAdded`, `OnDeviceStateChanged`, `OnPropertyValueChanged`).
/// Matches re-enumerated hardware by stable VID/PID, ContainerId, and name
/// instead of volatile Endpoint GUIDs, and plans or applies APO healing.
module add.win.watcher;

import core.atomic : atomicOp, atomicLoad, atomicStore, MemoryOrder;
import core.sync.mutex : Mutex;
import add.core.config : DuplicatorConfig;
import add.core.identity : DeviceIdentity, DeviceMatchResult, DeviceMatchRule,
    EndpointFlow, matchDevice;
import add.win.apo_registry : ApoActionPlan, applyApoPlan, planApoRegistration;
import add.win.devices : enumerateAudioDevices;

/// Event emitted when the watcher detects device arrival, GUID churn, or APO drift.
struct WatcherEvent
{
    string ruleId;
    string deviceName;
    string oldGuid;
    string newGuid;
    string matchReason;
    bool apoMissing;
    bool dryRun;
    bool healed;
    string summary;
}

/// Evaluate all `watchRules` against live devices, returning any healing events.
/// Safe when `dryRun == true` (never touches Registry or `audiosrv`).
WatcherEvent[] evaluateWatchRules(ref DuplicatorConfig cfg, bool dryRun = true) @trusted
{
    auto devices = enumerateAudioDevices();
    WatcherEvent[] events;

    foreach (ref rule; cfg.watchRules)
    {
        auto m = matchDevice(rule, devices);
        if (!m.matched)
            continue;

        const dev = devices[m.index];
        const bool needApoHeal = rule.autoHealApo && !dev.apoInstalled;

        if (m.guidChanged || needApoHeal)
        {
            WatcherEvent ev;
            ev.ruleId = rule.ruleId;
            ev.deviceName = dev.friendlyName;
            ev.oldGuid = rule.lastKnownGuid;
            ev.newGuid = dev.endpointGuid;
            ev.matchReason = m.matchReason;
            ev.apoMissing = !dev.apoInstalled;
            ev.dryRun = dryRun;

            if (needApoHeal)
            {
                auto plan = planApoRegistration(dev, false);
                if (!dryRun)
                {
                    auto applied = applyApoPlan(plan, false);
                    ev.healed = applied.success;
                    ev.summary = applied.message;
                }
                else
                {
                    ev.healed = false;
                    ev.summary = "[dry-run] Would re-apply APO CLSID to " ~ dev.endpointGuid
                        ~ " (matched via " ~ m.matchReason ~ ")";
                }
            }
            else
            {
                ev.healed = true;
                ev.summary = "Updated tracked GUID (" ~ m.matchReason ~ "): "
                    ~ rule.lastKnownGuid ~ " -> " ~ dev.endpointGuid;
            }

            if (!dryRun)
                rule.lastKnownGuid = dev.endpointGuid;

            events ~= ev;
        }
    }

    return events;
}

version (Windows)
{
    import core.sys.windows.com : IUnknown, CoInitializeEx, CoUninitialize, CoCreateInstance,
        CLSCTX_ALL, COINIT_MULTITHREADED, RPC_E_CHANGED_MODE;
    import core.sys.windows.windows : HRESULT, ULONG, DWORD, LPCWSTR, GUID, SUCCEEDED,
        S_OK, E_NOINTERFACE, E_POINTER, InterlockedIncrement, InterlockedDecrement;
    import add.win.com_audio;

    /// Concrete COM implementation of `IMMNotificationClient` that sets an atomic
    /// dirty flag whenever Windows Core Audio topology or format properties change.
    final class ComEndpointNotificationSink : IMMNotificationClient
    {
        private shared int refCount = 1;
        private shared uint dirtyCount = 0;
        private Mutex logMtx;
        private string[] rawNotifications;

        this() @trusted
        {
            logMtx = new Mutex();
        }

        uint pendingChanges() const @trusted nothrow @nogc
        {
            return atomicLoad!(MemoryOrder.acq)(dirtyCount);
        }

        void clearPending() @trusted nothrow @nogc
        {
            atomicStore!(MemoryOrder.rel)(dirtyCount, 0);
        }

        string[] drainNotifications() @trusted
        {
            synchronized (logMtx)
            {
                auto copy = rawNotifications.dup;
                rawNotifications.length = 0;
                return copy;
            }
        }

        private void record(string msg) @trusted
        {
            atomicOp!"+="(dirtyCount, 1);
            synchronized (logMtx)
            {
                if (rawNotifications.length < 128)
                    rawNotifications ~= msg;
            }
        }

        extern (Windows):

        override HRESULT QueryInterface(const(GUID)* riid, void** ppvObject) nothrow
        {
            if (ppvObject is null)
                return E_POINTER;
            *ppvObject = null;
            // Compare against IID_IUnknown or IID_IMMNotificationClient
            enum GUID IID_IUnknown_GUID = GUID(0x00000000, 0x0000, 0x0000,
                [0xC0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x46]);
            if (*riid == IID_IUnknown_GUID || *riid == IID_IMMNotificationClient_GUID)
            {
                *ppvObject = cast(void*) cast(IMMNotificationClient) this;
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

        override HRESULT OnDeviceStateChanged(LPCWSTR pwstrDeviceId, DWORD dwNewState) nothrow
        {
            try { record("OnDeviceStateChanged: " ~ wstringFromPtr(pwstrDeviceId)); } catch (Exception) {}
            return S_OK;
        }

        override HRESULT OnDeviceAdded(LPCWSTR pwstrDeviceId) nothrow
        {
            try { record("OnDeviceAdded: " ~ wstringFromPtr(pwstrDeviceId)); } catch (Exception) {}
            return S_OK;
        }

        override HRESULT OnDeviceRemoved(LPCWSTR pwstrDeviceId) nothrow
        {
            try { record("OnDeviceRemoved: " ~ wstringFromPtr(pwstrDeviceId)); } catch (Exception) {}
            return S_OK;
        }

        override HRESULT OnDefaultDeviceChanged(EDataFlow flow, ERole role, LPCWSTR pwstrDefaultDeviceId) nothrow
        {
            try { record("OnDefaultDeviceChanged: " ~ wstringFromPtr(pwstrDefaultDeviceId)); } catch (Exception) {}
            return S_OK;
        }

        override HRESULT OnPropertyValueChanged(LPCWSTR pwstrDeviceId, const PROPERTYKEY key) nothrow
        {
            try
            {
                if (key.fmtid == PKEY_AudioEngine_DeviceFormat.fmtid && key.pid == PKEY_AudioEngine_DeviceFormat.pid)
                    record("FormatChanged: " ~ wstringFromPtr(pwstrDeviceId));
            }
            catch (Exception) {}
            return S_OK;
        }
    }

    /// Active watcher handle holding the COM `IMMDeviceEnumerator` registration.
    final class EndpointWatcherHandle
    {
        private IMMDeviceEnumerator enumerator;
        private ComEndpointNotificationSink sink;
        private bool registered;
        private bool ownsCom;

        bool start() @trusted
        {
            if (registered)
                return true;

            const hrInit = CoInitializeEx(null, COINIT_MULTITHREADED);
            ownsCom = SUCCEEDED(hrInit);
            if (!ownsCom && hrInit != RPC_E_CHANGED_MODE)
                return false;

            const clsid = CLSID_MMDeviceEnumerator_GUID;
            const iid = IID_IMMDeviceEnumerator_GUID;
            if (!SUCCEEDED(CoCreateInstance(&clsid, null, CLSCTX_ALL, &iid, cast(void**) &enumerator))
                || enumerator is null)
                return false;

            sink = new ComEndpointNotificationSink();
            if (!SUCCEEDED(enumerator.RegisterEndpointNotificationCallback(sink)))
            {
                enumerator.Release();
                enumerator = null;
                return false;
            }
            registered = true;
            return true;
        }

        bool hasPendingChanges() const @trusted nothrow @nogc
        {
            return sink !is null && sink.pendingChanges() > 0;
        }

        string[] drainRawNotifications() @trusted
        {
            if (sink is null)
                return null;
            sink.clearPending();
            return sink.drainNotifications();
        }

        void stop() @trusted
        {
            if (registered && enumerator !is null && sink !is null)
                enumerator.UnregisterEndpointNotificationCallback(sink);
            if (enumerator !is null)
            {
                enumerator.Release();
                enumerator = null;
            }
            registered = false;
            if (ownsCom)
            {
                CoUninitialize();
                ownsCom = false;
            }
        }

        ~this()
        {
            stop();
        }
    }
}

unittest
{
    // Smoke-test watcher evaluation in safe dryRun mode
    DuplicatorConfig cfg;
    auto devs = enumerateAudioDevices();
    if (devs.length > 0)
    {
        DeviceMatchRule r;
        r.ruleId = "test-rule";
        r.friendlyName = devs[0].friendlyName;
        r.hardwareVidPid = devs[0].hardwareVidPid;
        r.containerId = devs[0].containerId;
        r.lastKnownGuid = "{00000000-0000-0000-0000-000000000001}";
        r.flow = devs[0].flow;
        r.autoHealApo = true;
        cfg.watchRules ~= r;

        auto events = evaluateWatchRules(cfg, true);
        assert(events.length == 1);
        assert(events[0].dryRun);
        assert(events[0].oldGuid != events[0].newGuid);
    }
}
