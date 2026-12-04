/// Windows APO `FxProperties` Registry inspector, registration planner, and
/// safe `--dry-run` / elevated repair helper.
///
/// Never mutates HKLM or restarts `audiosrv` unless explicitly invoked with
/// `dryRun = false`. Read-only inspection and planning are safe unprivileged.
module add.win.apo_registry;

import std.format : format;
import add.core.identity : DeviceIdentity, EndpointFlow;

/// Audio Device Duplicator COM APO CLSID (`add_apo.dll`).
enum string ADD_APO_CLSID = "{A4D2F810-7C3B-4E19-9D24-6B8E51A0C301}";
enum string ADD_APO_FRIENDLY_NAME = "Audio Device Duplicator APO";

/// Windows `PKEY_FX_*` value names stored under each endpoint's `FxProperties` key.
enum string FX_PROP_PREMIX_CLSID   = "{D04E05A6-594B-4fb6-A80D-01AF5EED7D1D},1";
enum string FX_PROP_POSTMIX_CLSID  = "{D04E05A6-594B-4fb6-A80D-01AF5EED7D1D},2";
enum string FX_PROP_FRIENDLY_NAME  = "{D04E05A6-594B-4fb6-A80D-01AF5EED7D1D},4";
enum string FX_PROP_STREAM_CLSID   = "{D04E05A6-594B-4fb6-A80D-01AF5EED7D1D},5";
enum string FX_PROP_MODE_CLSID     = "{D04E05A6-594B-4fb6-A80D-01AF5EED7D1D},6";
enum string FX_PROP_ASSOCIATION    = "{D04E05A6-594B-4fb6-A80D-01AF5EED7D1D},0";

/// Single planned Registry operation.
struct RegistryOp
{
    string hiveKey;
    string valueName;
    string currentValue;
    string plannedValue;
    string action; // "set" | "delete" | "noop"
}

/// Complete APO registration/removal plan for an endpoint.
struct ApoActionPlan
{
    string endpointGuid;
    string friendlyName;
    EndpointFlow flow;
    bool removeMode;
    bool requiresElevation = true;
    bool requiresAudioServiceRestart = true;
    RegistryOp[] operations;
}

/// Result of inspecting or applying an `ApoActionPlan`.
struct ApoApplyResult
{
    bool success;
    bool dryRun;
    bool elevationNeeded;
    string message;
}

/// Return the HKLM `FxProperties` subkey path for an audio endpoint.
string endpointFxPropertiesKey(EndpointFlow flow, string endpointGuid) @safe pure
{
    const folder = flow == EndpointFlow.render ? "Render" : "Capture";
    return format(`SOFTWARE\Microsoft\Windows\CurrentVersion\MMDevices\Audio\%s\%s\FxProperties`,
        folder, endpointGuid);
}

/// Check (read-only) whether any APO CLSID is currently registered on an endpoint.
bool hasAnyApoRegistered(EndpointFlow flow, string endpointGuid) @trusted
{
    version (Windows)
    {
        if (!endpointGuid.length)
            return false;
        const keyPath = endpointFxPropertiesKey(flow, endpointGuid);
        return readHklmString(keyPath, FX_PROP_PREMIX_CLSID).length > 0
            || readHklmString(keyPath, FX_PROP_POSTMIX_CLSID).length > 0
            || readHklmString(keyPath, FX_PROP_STREAM_CLSID).length > 0
            || readHklmString(keyPath, FX_PROP_MODE_CLSID).length > 0;
    }
    else
    {
        return false;
    }
}

/// Build an explicit, auditable `ApoActionPlan` for attaching or removing
/// `ADD_APO_CLSID` on `dev`.
ApoActionPlan planApoRegistration(const DeviceIdentity dev, bool removeMode = false) @trusted
{
    ApoActionPlan plan;
    plan.endpointGuid = dev.endpointGuid;
    plan.friendlyName = dev.friendlyName;
    plan.flow = dev.flow;
    plan.removeMode = removeMode;

    const fxKey = `HKLM\` ~ endpointFxPropertiesKey(dev.flow, dev.endpointGuid);
    const subKey = endpointFxPropertiesKey(dev.flow, dev.endpointGuid);

    string curPre = "";
    string curStream = "";
    string curName = "";
    version (Windows)
    {
        curPre = readHklmString(subKey, FX_PROP_PREMIX_CLSID);
        curStream = readHklmString(subKey, FX_PROP_STREAM_CLSID);
        curName = readHklmString(subKey, FX_PROP_FRIENDLY_NAME);
    }

    if (removeMode)
    {
        plan.operations ~= RegistryOp(fxKey, FX_PROP_PREMIX_CLSID, curPre, "",
            curPre == ADD_APO_CLSID ? "delete" : "noop");
        plan.operations ~= RegistryOp(fxKey, FX_PROP_STREAM_CLSID, curStream, "",
            curStream == ADD_APO_CLSID ? "delete" : "noop");
        plan.operations ~= RegistryOp(fxKey, FX_PROP_FRIENDLY_NAME, curName, "",
            curName == ADD_APO_FRIENDLY_NAME ? "delete" : "noop");
    }
    else
    {
        plan.operations ~= RegistryOp(fxKey, FX_PROP_PREMIX_CLSID, curPre, ADD_APO_CLSID,
            curPre == ADD_APO_CLSID ? "noop" : "set");
        plan.operations ~= RegistryOp(fxKey, FX_PROP_STREAM_CLSID, curStream, ADD_APO_CLSID,
            curStream == ADD_APO_CLSID ? "noop" : "set");
        plan.operations ~= RegistryOp(fxKey, FX_PROP_FRIENDLY_NAME, curName, ADD_APO_FRIENDLY_NAME,
            curName == ADD_APO_FRIENDLY_NAME ? "noop" : "set");
    }

    return plan;
}

/// Apply an `ApoActionPlan`. When `dryRun == true` (default for CLI/tests),
/// makes zero Registry or service changes and summarizes the plan.
ApoApplyResult applyApoPlan(const ApoActionPlan plan, bool dryRun = true) @trusted
{
    ApoApplyResult res;
    res.dryRun = dryRun;

    if (dryRun)
    {
        size_t changeCount = 0;
        foreach (ref op; plan.operations)
            if (op.action != "noop")
                changeCount++;

        res.success = true;
        res.message = format("[dry-run] %s (%s): %u Registry change(s) planned.",
            plan.friendlyName, plan.endpointGuid, changeCount);
        return res;
    }

    version (Windows)
    {
        import core.sys.windows.windows : HKEY, HKEY_LOCAL_MACHINE, KEY_SET_VALUE,
            KEY_CREATE_SUB_KEY, REG_SZ, ERROR_SUCCESS, ERROR_ACCESS_DENIED,
            RegCreateKeyExW, RegSetValueExW, RegDeleteValueW, RegCloseKey;
        import std.utf : toUTF16z;

        const subKey = endpointFxPropertiesKey(plan.flow, plan.endpointGuid);
        HKEY hKey = null;
        const rcOpen = RegCreateKeyExW(
            HKEY_LOCAL_MACHINE,
            subKey.toUTF16z(),
            0, null, 0,
            KEY_SET_VALUE | KEY_CREATE_SUB_KEY,
            null, &hKey, null
        );

        if (rcOpen == ERROR_ACCESS_DENIED)
        {
            res.success = false;
            res.elevationNeeded = true;
            res.message = "Administrator privileges required to modify HKLM\\...\\FxProperties.";
            return res;
        }
        if (rcOpen != ERROR_SUCCESS || hKey is null)
        {
            res.success = false;
            res.message = format("RegCreateKeyExW failed with Win32 error %d.", rcOpen);
            return res;
        }
        scope (exit)
            RegCloseKey(hKey);

        foreach (ref op; plan.operations)
        {
            if (op.action == "noop")
                continue;
            if (op.action == "set")
            {
                auto val16 = op.plannedValue.toUTF16z();
                size_t wcharLen = 0;
                while (val16[wcharLen] != 0)
                    wcharLen++;
                const byteLen = cast(uint) ((wcharLen + 1) * wchar.sizeof);
                const rcSet = RegSetValueExW(hKey, op.valueName.toUTF16z(), 0, REG_SZ,
                    cast(const(ubyte)*) val16, byteLen);
                if (rcSet != ERROR_SUCCESS)
                {
                    res.success = false;
                    res.message = format("RegSetValueExW(%s) failed with error %d.", op.valueName, rcSet);
                    return res;
                }
            }
            else if (op.action == "delete")
            {
                RegDeleteValueW(hKey, op.valueName.toUTF16z());
            }
        }

        res.success = true;
        res.message = format("Applied APO registration plan for %s (%s). Restart Windows Audio (audiosrv) to activate.",
            plan.friendlyName, plan.endpointGuid);
        return res;
    }
    else
    {
        res.success = false;
        res.message = "Windows Registry APO registration is only supported on Windows.";
        return res;
    }
}

version (Windows)
private string readHklmString(string subKey, string valueName) @trusted
{
    import core.sys.windows.windows : HKEY, HKEY_LOCAL_MACHINE, KEY_READ, REG_SZ,
        ERROR_SUCCESS, RegOpenKeyExW, RegQueryValueExW, RegCloseKey;
    import std.conv : to;
    import std.utf : toUTF16z;

    HKEY hKey = null;
    if (RegOpenKeyExW(HKEY_LOCAL_MACHINE, subKey.toUTF16z(), 0, KEY_READ, &hKey) != ERROR_SUCCESS
        || hKey is null)
        return "";
    scope (exit)
        RegCloseKey(hKey);

    uint typ = 0;
    wchar[260] buf = 0;
    uint cb = cast(uint) (buf.length * wchar.sizeof);
    if (RegQueryValueExW(hKey, valueName.toUTF16z(), null, &typ, cast(ubyte*) buf.ptr, &cb) != ERROR_SUCCESS)
        return "";
    if (typ != REG_SZ || cb < wchar.sizeof)
        return "";

    size_t wlen = cb / wchar.sizeof;
    while (wlen > 0 && buf[wlen - 1] == 0)
        wlen--;
    return buf[0 .. wlen].to!string;
}

unittest
{
    DeviceIdentity dev;
    dev.endpointGuid = "{TEST-ENDPOINT-GUID}";
    dev.friendlyName = "Test Microphone";
    dev.flow = EndpointFlow.capture;

    auto plan = planApoRegistration(dev, false);
    assert(plan.operations.length == 3);
    assert(plan.operations[0].plannedValue == ADD_APO_CLSID);

    auto dry = applyApoPlan(plan, true);
    assert(dry.success);
    assert(dry.dryRun);
}
