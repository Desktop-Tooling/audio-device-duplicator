/// UI session model & formatting helpers for Audio Device Duplicator.
module add_ui.model;

import std.format : format;
import add.core;
import add.win;

/// Full reactive session state for the desktop patchbay & headless smoke test.
struct AddUiModel
{
    DeviceIdentity[] captureDevices;
    DeviceIdentity[] renderDevices;
    ptrdiff_t selectedCaptureIdx = -1;
    ptrdiff_t selectedRenderIdx = -1;

    MixdownMode mixdownMode = MixdownMode.autoMatch;
    bool autoSyncFormat = true;
    bool autoHealApo = true;

    bool bridgeRunning;
    bool watcherActive;
    DriverStatusReport driverStatus;

    float inputPeak = 0.0f;
    float outputPeak = 0.0f;
    ulong framesProcessed = 0;

    string[] eventLogs;
    string statusMessage;
    string errorMessage;

    const(DeviceIdentity)* activeSource() const @safe pure nothrow @nogc
    {
        if (selectedCaptureIdx >= 0 && selectedCaptureIdx < captureDevices.length)
            return &captureDevices[selectedCaptureIdx];
        return null;
    }

    const(DeviceIdentity)* activeTarget() const @safe pure nothrow @nogc
    {
        if (selectedRenderIdx >= 0 && selectedRenderIdx < renderDevices.length)
            return &renderDevices[selectedRenderIdx];
        return null;
    }

    FormatBridgePlan currentPlan() const @safe pure nothrow @nogc
    {
        const src = activeSource();
        const dst = activeTarget();
        if (src is null || dst is null)
            return FormatBridgePlan.init;
        return planFormatBridge(src.activeFormat, dst.activeFormat, mixdownMode);
    }

    void appendLog(string line) @safe
    {
        if (!line.length)
            return;
        if (eventLogs.length >= 200)
            eventLogs = eventLogs[50 .. $];
        eventLogs ~= line;
    }

    void loadDevices(DeviceIdentity[] all) @safe
    {
        captureDevices.length = 0;
        renderDevices.length = 0;
        foreach (d; all)
        {
            if (d.flow == EndpointFlow.capture)
                captureDevices ~= d;
            else
                renderDevices ~= d;
        }

        if (selectedCaptureIdx < 0 || selectedCaptureIdx >= captureDevices.length)
        {
            selectedCaptureIdx = captureDevices.length ? 0 : -1;
            foreach (i, ref d; captureDevices)
            {
                if (d.isDefault)
                {
                    selectedCaptureIdx = cast(ptrdiff_t) i;
                    break;
                }
            }
        }

        if (selectedRenderIdx < 0 || selectedRenderIdx >= renderDevices.length)
        {
            selectedRenderIdx = renderDevices.length ? 0 : -1;
            foreach (i, ref d; renderDevices)
            {
                if (d.isVirtualCable)
                {
                    selectedRenderIdx = cast(ptrdiff_t) i;
                    break;
                }
            }
        }
    }
}

string shortFormatTag(const AudioFormat fmt) @safe
{
    if (!fmt.isValid())
        return "unknown";
    return format("%u Hz · %uch · %ub%s",
        fmt.sampleRate, fmt.channels, fmt.bitsPerSample, fmt.isFloat ? "f" : "");
}
