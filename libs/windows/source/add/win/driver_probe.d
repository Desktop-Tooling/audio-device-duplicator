/// Virtual audio cable driver & APO DLL environment probe.
module add.win.driver_probe;

import std.file : exists;
import std.path : buildPath, dirName;
import add.core.identity : DeviceIdentity, EndpointFlow;
import add.win.devices : enumerateAudioDevices;

/// Snapshot of virtual audio cable and APO readiness on the current machine.
struct DriverStatusReport
{
    bool virtualCablePresent;
    bool addDriverActive;
    bool thirdPartyCableActive;
    bool apoDllPresent;
    string apoDllPath;
    string cableRenderName;
    string cableCaptureName;
    string guidance;
}

/// Inspect virtual audio cable endpoints and local `add_apo.dll` availability.
DriverStatusReport probeVirtualCableEnvironment(string exeDir = "") @trusted
{
    DriverStatusReport rep;
    auto devices = enumerateAudioDevices(false);

    foreach (ref d; devices)
    {
        if (!d.isVirtualCable)
            continue;

        rep.virtualCablePresent = true;
        if (d.friendlyName.length >= 23 && d.friendlyName[0 .. 23] == "Audio Device Duplicator")
            rep.addDriverActive = true;
        else
            rep.thirdPartyCableActive = true;

        if (d.flow == EndpointFlow.render && !rep.cableRenderName.length)
            rep.cableRenderName = d.friendlyName;
        if (d.flow == EndpointFlow.capture && !rep.cableCaptureName.length)
            rep.cableCaptureName = d.friendlyName;
    }

    string[] candidates = ["add_apo.dll", buildPath("bin", "add_apo.dll")];
    if (exeDir.length)
    {
        candidates ~= buildPath(exeDir, "add_apo.dll");
        candidates ~= buildPath(dirName(exeDir), "bin", "add_apo.dll");
    }
    foreach (c; candidates)
    {
        if (exists(c))
        {
            rep.apoDllPresent = true;
            rep.apoDllPath = c;
            break;
        }
    }

    if (rep.addDriverActive)
    {
        rep.guidance = "Audio Device Duplicator WaveRT Virtual Cable is active.";
    }
    else if (rep.thirdPartyCableActive)
    {
        rep.guidance = "Compatible virtual audio cable detected ("
            ~ (rep.cableRenderName.length ? rep.cableRenderName : rep.cableCaptureName)
            ~ "). Auto format-sync and mixdown active.";
    }
    else
    {
        rep.guidance = "No virtual audio cable endpoint detected yet. Install the bundled WDK driver (driver/AddVirtualCable.inf) or pair any existing WDM virtual cable.";
    }

    return rep;
}

unittest
{
    auto rep = probeVirtualCableEnvironment();
    assert(rep.guidance.length > 0);
}
