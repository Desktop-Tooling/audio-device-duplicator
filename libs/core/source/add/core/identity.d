/// Hardware-stable Windows audio device identity and GUID-churn matching.
///
/// Equalizer APO binds strictly to volatile Endpoint GUIDs (`{...}`), which
/// change on slow USB/Bluetooth boot enumeration or port moves. Matching by
/// ContainerId, VID/PID, instance prefix, and friendly name lets the watcher
/// automatically heal APO registrations and virtual cable routes.
module add.core.identity;

import std.algorithm : canFind;
import std.string : indexOf, toLower, strip;
import add.core.format : AudioFormat, KNOWN_VIRTUAL_CABLE_MARKERS;

/// Direction of a Windows Core Audio endpoint.
enum EndpointFlow : ubyte
{
    capture = 0,
    render = 1,
}

/// Complete identity snapshot for an audio endpoint.
struct DeviceIdentity
{
    string endpointId;      /// Full Windows MMDevice ID, e.g. `{0.0.1.00000000}.{guid}`
    string endpointGuid;    /// Trailing `{guid}` portion
    string friendlyName;    /// PKEY_Device_FriendlyName
    string containerId;     /// PKEY_Device_ContainerId (stable per physical USB/BT device)
    string instanceId;      /// PKEY_Device_InstanceId (e.g. `USB\VID_1234&PID_5678\...`)
    string hardwareVidPid;  /// Normalized `VID_XXXX&PID_YYYY` if present
    EndpointFlow flow = EndpointFlow.capture;
    bool isDefault;
    bool isActive = true;
    bool isVirtualCable;
    bool apoInstalled;
    AudioFormat activeFormat;
}

/// Persistent match rule saved in `add-config.sdl`.
struct DeviceMatchRule
{
    string ruleId;
    string friendlyName;
    string hardwareVidPid;
    string containerId;
    string lastKnownGuid;
    EndpointFlow flow = EndpointFlow.capture;
    bool autoHealApo = true;
    bool autoSyncFormat = true;
}

/// Result of scoring a candidate `DeviceIdentity` against a `DeviceMatchRule`.
struct DeviceMatchResult
{
    bool matched;
    size_t index;
    int score;
    bool guidChanged;
    string matchReason;
}

/// Extract normalized `VID_XXXX&PID_YYYY` (uppercase) from a Windows PnP instance ID.
string extractVidPid(string instanceId) @safe pure
{
    if (!instanceId.length)
        return "";
    string upper;
    foreach (char c; instanceId)
    {
        if (c >= 'a' && c <= 'z')
            upper ~= cast(char) (c - ('a' - 'A'));
        else
            upper ~= c;
    }

    auto vidIdx = upper.indexOf("VID_");
    if (vidIdx < 0 || vidIdx + 8 > upper.length)
        return "";
    auto rest = upper[vidIdx .. $];
    auto pidIdx = rest.indexOf("PID_");
    if (pidIdx < 0 || pidIdx + 8 > rest.length)
        return rest[0 .. 8];
    // Usually VID_XXXX&PID_YYYY
    auto end = pidIdx + 8;
    return rest[0 .. end];
}

/// Extract the trailing `{GUID}` from a Windows MMDevice endpoint ID like `{0.0.1.00000000}.{...}`.
string extractEndpointGuid(string endpointId) @safe pure nothrow
{
    if (!endpointId.length)
        return "";
    auto dot = endpointId.indexOf("}.{");
    if (dot >= 0 && dot + 2 < endpointId.length)
        return endpointId[dot + 2 .. $];
    return endpointId;
}

/// Detect if a device's friendly name or instance ID identifies a known virtual cable.
bool detectVirtualCable(string friendlyName, string instanceId = "") @safe pure
{
    auto lowName = friendlyName.toLower();
    auto lowInst = instanceId.toLower();
    foreach (marker; KNOWN_VIRTUAL_CABLE_MARKERS)
    {
        auto m = marker.toLower();
        if (lowName.canFind(m) || lowInst.canFind(m))
            return true;
    }
    if (lowInst.canFind("addvirtualcable") || lowInst.canFind("vbaudio") || lowInst.canFind("virtualaudiodriver"))
        return true;
    return false;
}

/// Match a persistent rule against the current set of live devices.
/// Priority weights:
///   - Same endpoint GUID + flow: +100
///   - Same ContainerId (non-empty) + flow: +80
///   - Same hardware VID/PID (non-empty) + flow: +60
///   - Exact friendlyName (case-insensitive) + flow: +50
///   - Substring friendlyName + flow: +25
DeviceMatchResult matchDevice(const DeviceMatchRule rule, const DeviceIdentity[] devices) @safe pure
{
    DeviceMatchResult best;
    best.score = -1;

    auto wantName = rule.friendlyName.strip().toLower();
    auto wantVidPid = rule.hardwareVidPid.strip().toLower();
    auto wantContainer = rule.containerId.strip().toLower();
    auto wantGuid = rule.lastKnownGuid.strip().toLower();

    foreach (i, ref dev; devices)
    {
        if (dev.flow != rule.flow)
            continue;

        int score = 0;
        string[] reasons;

        auto devGuid = dev.endpointGuid.strip().toLower();
        auto devName = dev.friendlyName.strip().toLower();
        auto devVidPid = dev.hardwareVidPid.strip().toLower();
        auto devContainer = dev.containerId.strip().toLower();

        if (wantGuid.length && devGuid == wantGuid)
        {
            score += 100;
            reasons ~= "guid";
        }
        if (wantContainer.length && devContainer == wantContainer)
        {
            score += 80;
            reasons ~= "containerId";
        }
        if (wantVidPid.length && devVidPid == wantVidPid)
        {
            score += 60;
            reasons ~= "vidPid";
        }
        if (wantName.length)
        {
            if (devName == wantName)
            {
                score += 50;
                reasons ~= "exactName";
            }
            else if (devName.canFind(wantName))
            {
                score += 25;
                reasons ~= "nameSubstr";
            }
        }

        if (score >= 50 && score > best.score)
        {
            best.matched = true;
            best.index = i;
            best.score = score;
            best.guidChanged = wantGuid.length > 0 && devGuid.length > 0 && devGuid != wantGuid;
            best.matchReason = reasons.length ? reasons[0] : "matched";
            if (reasons.length > 1)
            {
                string joined = reasons[0];
                foreach (r; reasons[1 .. $])
                    joined ~= "+" ~ r;
                best.matchReason = joined;
            }
        }
    }

    return best;
}

/// Simple query helper for CLI `--from` / `--to` flags (matches GUID, VID/PID, or name substring).
ptrdiff_t findDeviceByQuery(const DeviceIdentity[] devices, string query, EndpointFlow preferredFlow,
    bool restrictFlow = true) @safe pure
{
    auto q = query.strip().toLower();
    if (!q.length)
        return -1;

    ptrdiff_t bestIdx = -1;
    int bestScore = 0;

    foreach (i, ref dev; devices)
    {
        if (restrictFlow && dev.flow != preferredFlow)
            continue;

        int score = 0;
        auto name = dev.friendlyName.toLower();
        auto guid = dev.endpointGuid.toLower();
        auto eid = dev.endpointId.toLower();
        auto vidpid = dev.hardwareVidPid.toLower();

        if (eid == q || guid == q)
            score = 100;
        else if (name == q)
            score = 90;
        else if (vidpid.length && vidpid == q)
            score = 80;
        else if (name.canFind(q))
            score = 60;
        else if (guid.canFind(q) || vidpid.canFind(q))
            score = 40;

        if (dev.isActive)
            score += 5;

        if (score > bestScore)
        {
            bestScore = score;
            bestIdx = cast(ptrdiff_t) i;
        }
    }

    return bestIdx;
}

unittest
{
    assert(extractVidPid(`SWD\MMDEVAPI\USB\VID_046D&PID_0A8F&MI_02`) == "VID_046D&PID_0A8F");
    assert(extractEndpointGuid(`{0.0.1.00000000}.{AAAA-BBBB-CCCC}`) == `{AAAA-BBBB-CCCC}`);
    assert(detectVirtualCable("Audio Device Duplicator (Cable Input)"));
    assert(!detectVirtualCable("Blue Yeti Nano"));

    // Simulate slow USB boot / GUID churn: old GUID vanished, new GUID appeared with same VID/PID & ContainerId
    DeviceIdentity[] live = [
        DeviceIdentity(
            `{0.0.1.00000000}.{NEW-GUID-9999}`,
            `{NEW-GUID-9999}`,
            "Blue Yeti Nano",
            `{CONT-1111}`,
            `USB\VID_B58E&PID_9E84\001`,
            "VID_B58E&PID_9E84",
            EndpointFlow.capture,
            true, true, false, false
        )
    ];

    DeviceMatchRule rule;
    rule.ruleId = "primary-mic";
    rule.friendlyName = "Blue Yeti Nano";
    rule.hardwareVidPid = "VID_B58E&PID_9E84";
    rule.containerId = `{CONT-1111}`;
    rule.lastKnownGuid = `{OLD-GUID-1111}`;
    rule.flow = EndpointFlow.capture;

    auto res = matchDevice(rule, live);
    assert(res.matched);
    assert(res.index == 0);
    assert(res.guidChanged);
    assert(res.score == 80 + 60 + 50);
}
