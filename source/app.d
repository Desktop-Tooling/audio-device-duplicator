/// Audio Device Duplicator — Virtual audio cable, device duplicator,
/// auto-format/mixdown bridge, and self-healing Windows APO controller.
module app;

import core.atomic : atomicLoad, MemoryOrder;
import core.thread : Thread;
import core.time : dur;
import std.algorithm : startsWith;
import std.conv : to;
import std.file : thisExePath;
import std.format : format;
import std.json;
import std.path : dirName;
import std.stdio : stderr, writefln, writeln;
import std.string : strip, toLower;

import prohelp.config : InterceptConfig;
import prohelp.intercept : intercept, interceptHelp;
import tgc.gcobj;

import add.core;
import add.win;
import add_ui;

private immutable string embeddedHelpKdl = import("help.kdl");

version (Windows)
{
    import core.sys.windows.windows : AttachConsole, ATTACH_PARENT_PROCESS,
        GetStdHandle, GetFileType, STD_INPUT_HANDLE, STD_OUTPUT_HANDLE,
        STD_ERROR_HANDLE, FILE_TYPE_UNKNOWN;
    import core.stdc.stdio : freopen, stdout, stderrC = stderr, stdin;

    private void attachParentConsoleIfPresent() @trusted nothrow
    {
        if (AttachConsole(ATTACH_PARENT_PROCESS))
        {
            if (GetFileType(GetStdHandle(STD_OUTPUT_HANDLE)) == FILE_TYPE_UNKNOWN)
                freopen("CONOUT$", "w", stdout);
            if (GetFileType(GetStdHandle(STD_ERROR_HANDLE)) == FILE_TYPE_UNKNOWN)
                freopen("CONOUT$", "w", stderrC);
            if (GetFileType(GetStdHandle(STD_INPUT_HANDLE)) == FILE_TYPE_UNKNOWN)
                freopen("CONIN$", "r", stdin);
        }
    }
}

int main(string[] args)
{
    version (AddWindowed)
    {
        if (args.length < 2)
        {
            runWindowedApp();
            return 0;
        }
        version (Windows)
            attachParentConsoleIfPresent();
    }

    auto helpCfg = InterceptConfig.fromContent(embeddedHelpKdl, "help.kdl");

    // OpenShellOrg CLI Help (CH-n): bare invocation and ?, help, -h, --help render help.kdl via prohelp.
    if (args.length < 2)
    {
        intercept([args[0], "-help"], helpCfg);
        return 0;
    }
    auto helpResult = interceptHelp(args, helpCfg);
    if (helpResult.consumed)
        return helpResult.exitCode;

    string cmd = args[1].strip().toLower();
    string[] rest = args.length > 2 ? args[2 .. $] : [];

    try
    {
        switch (cmd)
        {
            case "--version":
            case "version":
                writeln(appVersionLine());
                return 0;
            case "--headless":
            case "headless":
                runHeadlessSmoke();
                return 0;
            case "devices":
                return runDevicesCommand(rest);
            case "duplicate":
                return runDuplicateCommand(rest);
            case "watch":
                return runWatchCommand(rest);
            case "apo":
                return runApoCommand(rest);
            case "driver":
                return runDriverCommand(rest);
            case "doctor":
                return runDoctorCommand(rest);
            default:
                stderr.writefln("Unknown command '%s'. Run `%s ?` for usage.", cmd, APP_NAME);
                return 2;
        }
    }
    catch (Exception e)
    {
        stderr.writefln("%s error: %s", APP_NAME, e.msg);
        return 1;
    }
}

private JSONValue deviceToJson(const DeviceIdentity d) @safe
{
    JSONValue j = JSONValue.emptyObject;
    j["endpointId"] = d.endpointId;
    j["endpointGuid"] = d.endpointGuid;
    j["friendlyName"] = d.friendlyName;
    j["flow"] = d.flow == EndpointFlow.render ? "render" : "capture";
    j["containerId"] = d.containerId;
    j["instanceId"] = d.instanceId;
    j["hardwareVidPid"] = d.hardwareVidPid;
    j["isDefault"] = d.isDefault;
    j["isActive"] = d.isActive;
    j["isVirtualCable"] = d.isVirtualCable;
    j["apoInstalled"] = d.apoInstalled;

    JSONValue fmt = JSONValue.emptyObject;
    fmt["sampleRate"] = d.activeFormat.sampleRate;
    fmt["channels"] = d.activeFormat.channels;
    fmt["bitsPerSample"] = d.activeFormat.bitsPerSample;
    fmt["isFloat"] = d.activeFormat.isFloat;
    fmt["summary"] = formatSummary(d.activeFormat);
    j["activeFormat"] = fmt;
    return j;
}

private int runDevicesCommand(string[] args)
{
    bool asJson = false;
    foreach (a; args)
    {
        if (a == "--json")
            asJson = true;
    }

    auto devs = enumerateAudioDevices();
    if (asJson)
    {
        JSONValue[] arr;
        foreach (ref d; devs)
            arr ~= deviceToJson(d);
        JSONValue root = JSONValue.emptyObject;
        root["count"] = devs.length;
        root["devices"] = JSONValue(arr);
        writeln(root.toPrettyString());
        return 0;
    }

    writeln("Audio Endpoints (Capture & Render):");
    foreach (ref d; devs)
    {
        writefln("  [%s%s] %-40s | %s | VID/PID=%s | APO=%s",
            d.flow == EndpointFlow.render ? "REN" : "CAP",
            d.isVirtualCable ? "/VC" : "",
            d.friendlyName,
            formatSummary(d.activeFormat),
            d.hardwareVidPid.length ? d.hardwareVidPid : "-",
            d.apoInstalled ? "yes" : "no");
    }
    return 0;
}

private int runDuplicateCommand(string[] args)
{
    string fromQ;
    string toQ;
    string mixStr = "auto";
    uint seconds = 0;

    for (size_t i = 0; i < args.length; i++)
    {
        const a = args[i];
        if (a == "--from" && i + 1 < args.length)
            fromQ = args[++i];
        else if (a == "--to" && i + 1 < args.length)
            toQ = args[++i];
        else if (a == "--mixdown" && i + 1 < args.length)
            mixStr = args[++i];
        else if (a == "--seconds" && i + 1 < args.length)
            seconds = args[++i].to!uint;
    }

    auto devs = enumerateAudioDevices();
    ptrdiff_t srcIdx = fromQ.length ? findDeviceByQuery(devs, fromQ, EndpointFlow.capture, true) : -1;
    ptrdiff_t dstIdx = toQ.length ? findDeviceByQuery(devs, toQ, EndpointFlow.render, true) : -1;

    if (srcIdx < 0 || dstIdx < 0)
    {
        stderr.writeln("Missing or unmatched --from / --to endpoint. Run `audio-device-duplicator devices` to list endpoints.");
        return 2;
    }

    const src = devs[srcIdx];
    const dst = devs[dstIdx];
    const mode = parseMixdownMode(mixStr);
    const plan = planFormatBridge(src.activeFormat, dst.activeFormat, mode);

    writefln("Bridging: %s (%s) -> %s (%s)",
        src.friendlyName, formatSummary(src.activeFormat),
        dst.friendlyName, formatSummary(dst.activeFormat));
    writefln("Plan: resample=%s (x%.3f) mixdown=%s",
        plan.needsResample ? "yes" : "no", plan.ratio, mixdownModeLabel(plan.resolvedMixdown));

    auto session = new WasapiDuplicatorSession();
    if (!session.start(src.endpointId, dst.endpointId, mode))
    {
        stderr.writefln("Bridge start failed: %s", session.telemetry.errorMessage);
        return 1;
    }
    scope (exit)
        session.stop();

    uint elapsed = 0;
    while (seconds == 0 || elapsed < seconds)
    {
        Thread.sleep(dur!"msecs"(500));
        if (atomicLoad!(MemoryOrder.acq)(session.telemetry.failed))
        {
            stderr.writefln("Bridge stopped with error: %s", session.telemetry.errorMessage);
            return 1;
        }
        elapsed++;
        if (seconds > 0 && elapsed >= seconds * 2)
            break;
    }

    writefln("Processed %u frames (inPeak=%.3f, outPeak=%.3f)",
        atomicLoad!(MemoryOrder.acq)(session.telemetry.framesProcessed),
        atomicLoad!(MemoryOrder.acq)(session.telemetry.inputPeak),
        atomicLoad!(MemoryOrder.acq)(session.telemetry.outputPeak));
    return 0;
}

private int runWatchCommand(string[] args)
{
    bool dryRun = false;
    string cfgPath;
    uint seconds = 0;

    for (size_t i = 0; i < args.length; i++)
    {
        const a = args[i];
        if (a == "--dry-run")
            dryRun = true;
        else if (a == "--config" && i + 1 < args.length)
            cfgPath = args[++i];
        else if (a == "--seconds" && i + 1 < args.length)
            seconds = args[++i].to!uint;
    }

    auto cfg = loadConfigFile(cfgPath);
    auto initialEvents = evaluateWatchRules(cfg, dryRun);
    foreach (ref ev; initialEvents)
        writeln(ev.summary);

    version (Windows)
    {
        auto watcher = new EndpointWatcherHandle();
        if (!watcher.start())
        {
            stderr.writeln("Failed to start IMMNotificationClient watcher.");
            return 1;
        }
        scope (exit)
            watcher.stop();

        writeln(dryRun
            ? "Endpoint watcher active (dry-run mode; Registry unchanged). Press Ctrl+C to exit."
            : "Endpoint watcher active. Listening for device arrivals & GUID churn...");

        uint ticks = 0;
        while (seconds == 0 || ticks < seconds * 2)
        {
            Thread.sleep(dur!"msecs"(500));
            if (watcher.hasPendingChanges())
            {
                foreach (note; watcher.drainRawNotifications())
                    writeln("[notify] ", note);
                foreach (ref ev; evaluateWatchRules(cfg, dryRun))
                    writeln("[heal] ", ev.summary);
            }
            ticks++;
        }
    }
    return 0;
}

private int runApoCommand(string[] args)
{
    string verb = args.length > 0 && !args[0].startsWith("-") ? args[0].toLower() : "status";
    string devQuery;
    bool dryRun = verb != "apply";
    bool asJson = false;

    for (size_t i = 0; i < args.length; i++)
    {
        const a = args[i];
        if (a == "--device" && i + 1 < args.length)
            devQuery = args[++i];
        else if (a == "--dry-run")
            dryRun = true;
        else if (a == "--json")
            asJson = true;
    }

    auto devs = enumerateAudioDevices();
    if (verb == "status")
    {
        if (asJson)
        {
            JSONValue[] arr;
            foreach (ref d; devs)
            {
                JSONValue item = JSONValue.emptyObject;
                item["friendlyName"] = d.friendlyName;
                item["endpointGuid"] = d.endpointGuid;
                item["flow"] = d.flow == EndpointFlow.render ? "render" : "capture";
                item["apoInstalled"] = d.apoInstalled;
                arr ~= item;
            }
            JSONValue root = JSONValue.emptyObject;
            root["clsid"] = ADD_APO_CLSID;
            root["endpoints"] = JSONValue(arr);
            writeln(root.toPrettyString());
            return 0;
        }
        writefln("APO CLSID: %s (%s)", ADD_APO_CLSID, ADD_APO_FRIENDLY_NAME);
        foreach (ref d; devs)
            writefln("  %-40s %s -> APO=%s", d.friendlyName, d.endpointGuid, d.apoInstalled ? "installed" : "none");
        return 0;
    }

    ptrdiff_t idx = devQuery.length
        ? findDeviceByQuery(devs, devQuery, EndpointFlow.capture, false)
        : (devs.length ? 0 : -1);
    if (idx < 0)
    {
        stderr.writeln("No matching endpoint found for APO planning.");
        return 2;
    }

    auto plan = planApoRegistration(devs[idx], verb == "remove");
    auto res = applyApoPlan(plan, dryRun || verb == "plan");
    if (asJson)
    {
        JSONValue j = JSONValue.emptyObject;
        j["endpointGuid"] = plan.endpointGuid;
        j["friendlyName"] = plan.friendlyName;
        j["dryRun"] = res.dryRun;
        j["success"] = res.success;
        j["message"] = res.message;
        writeln(j.toPrettyString());
        return res.success ? 0 : 1;
    }
    writeln(res.message);
    foreach (ref op; plan.operations)
        writefln("  [%s] %s\\%s = %s", op.action, op.hiveKey, op.valueName, op.plannedValue);
    return res.success ? 0 : 1;
}

private int runDriverCommand(string[] args)
{
    bool asJson = false;
    foreach (a; args)
        if (a == "--json")
            asJson = true;

    auto rep = probeVirtualCableEnvironment(dirName(thisExePath()));
    if (asJson)
    {
        JSONValue j = JSONValue.emptyObject;
        j["virtualCablePresent"] = rep.virtualCablePresent;
        j["addDriverActive"] = rep.addDriverActive;
        j["thirdPartyCableActive"] = rep.thirdPartyCableActive;
        j["apoDllPresent"] = rep.apoDllPresent;
        j["apoDllPath"] = rep.apoDllPath;
        j["cableRenderName"] = rep.cableRenderName;
        j["cableCaptureName"] = rep.cableCaptureName;
        j["guidance"] = rep.guidance;
        writeln(j.toPrettyString());
        return 0;
    }

    writeln("Virtual Cable Driver Status:");
    writeln("  Virtual Cable Present : ", rep.virtualCablePresent ? "yes" : "no");
    writeln("  ADD WaveRT Active     : ", rep.addDriverActive ? "yes" : "no");
    writeln("  add_apo.dll Present   : ", rep.apoDllPresent ? rep.apoDllPath : "no");
    writeln("  Guidance              : ", rep.guidance);
    return 0;
}

private int runDoctorCommand(string[] args)
{
    bool asJson = false;
    foreach (a; args)
        if (a == "--json")
            asJson = true;

    auto devs = enumerateAudioDevices();
    auto rep = probeVirtualCableEnvironment(dirName(thisExePath()));

    if (asJson)
    {
        JSONValue j = JSONValue.emptyObject;
        j["app"] = APP_NAME;
        j["version"] = APP_VERSION;
        j["endpointCount"] = devs.length;
        j["virtualCablePresent"] = rep.virtualCablePresent;
        j["apoDllPresent"] = rep.apoDllPresent;
        j["apoDllPath"] = rep.apoDllPath;
        j["guidance"] = rep.guidance;
        writeln(j.toPrettyString());
        return 0;
    }

    writeln(appVersionLine(), " — Doctor Report");
    writeln("  Endpoints detected : ", devs.length);
    writeln("  Virtual cable      : ", rep.virtualCablePresent ? "ready" : "not installed (fallback active)");
    writeln("  COM APO DLL        : ", rep.apoDllPresent ? rep.apoDllPath : "missing");
    writeln("  Note               : ", rep.guidance);
    return 0;
}
