/// SDL configuration persistence for Audio Device Duplicator (`add-config.sdl`).
module add.core.config;

import std.algorithm : startsWith;
import std.array : appender;
import std.conv : to;
import std.file : exists, mkdirRecurse, readText, write;
import std.format : format;
import std.path : dirName;
import std.string : indexOf, splitLines, strip;
import add.core.format : MixdownMode, mixdownModeLabel, parseMixdownMode;
import add.core.identity : DeviceMatchRule, EndpointFlow;

/// Complete persisted configuration for Audio Device Duplicator.
struct DuplicatorConfig
{
    string defaultSourceQuery;
    string defaultTargetQuery = "Audio Device Duplicator";
    MixdownMode mixdownMode = MixdownMode.autoMatch;
    bool autoSyncFormat = true;
    bool autoHealApo = true;
    bool autoRestartAudiosrv = true;
    uint pollIntervalMs = 2000;
    DeviceMatchRule[] watchRules;
}

private string escapeSdlString(string s) @safe pure
{
    auto app = appender!string();
    foreach (char c; s)
    {
        if (c == '\\')
            app.put(`\\`);
        else if (c == '"')
            app.put(`\"`);
        else
            app.put(c);
    }
    return app.data;
}

private string extractQuoted(string line) @safe pure
{
    auto first = line.indexOf('"');
    if (first < 0)
        return "";
    auto app = appender!string();
    bool escaped = false;
    foreach (i; first + 1 .. line.length)
    {
        const char c = line[i];
        if (escaped)
        {
            app.put(c);
            escaped = false;
        }
        else if (c == '\\')
        {
            escaped = true;
        }
        else if (c == '"')
        {
            return app.data;
        }
        else
        {
            app.put(c);
        }
    }
    return app.data;
}

/// Serialize `DuplicatorConfig` to clean SDL text.
string serializeConfigSdl(const DuplicatorConfig cfg) @safe
{
    auto app = appender!string();
    app.put("# Audio Device Duplicator configuration (SDL)\n\n");
    app.put("duplicator {\n");
    app.put(format("    default_source \"%s\"\n", escapeSdlString(cfg.defaultSourceQuery)));
    app.put(format("    default_target \"%s\"\n", escapeSdlString(cfg.defaultTargetQuery)));
    app.put(format("    mixdown \"%s\"\n", mixdownModeLabel(cfg.mixdownMode)));
    app.put(format("    auto_sync_format %s\n", cfg.autoSyncFormat ? "true" : "false"));
    app.put(format("    auto_heal_apo %s\n", cfg.autoHealApo ? "true" : "false"));
    app.put(format("    auto_restart_audiosrv %s\n", cfg.autoRestartAudiosrv ? "true" : "false"));
    app.put(format("    poll_interval_ms %u\n", cfg.pollIntervalMs));

    foreach (ref r; cfg.watchRules)
    {
        app.put("\n    watch_rule {\n");
        app.put(format("        id \"%s\"\n", escapeSdlString(r.ruleId)));
        app.put(format("        friendly_name \"%s\"\n", escapeSdlString(r.friendlyName)));
        app.put(format("        vid_pid \"%s\"\n", escapeSdlString(r.hardwareVidPid)));
        app.put(format("        container_id \"%s\"\n", escapeSdlString(r.containerId)));
        app.put(format("        last_guid \"%s\"\n", escapeSdlString(r.lastKnownGuid)));
        app.put(format("        flow \"%s\"\n", r.flow == EndpointFlow.render ? "render" : "capture"));
        app.put(format("        auto_heal_apo %s\n", r.autoHealApo ? "true" : "false"));
        app.put(format("        auto_sync_format %s\n", r.autoSyncFormat ? "true" : "false"));
        app.put("    }\n");
    }
    app.put("}\n");
    return app.data;
}

/// Parse `DuplicatorConfig` from SDL text.
DuplicatorConfig parseConfigSdl(string content) @safe
{
    DuplicatorConfig cfg;
    bool inRule = false;
    DeviceMatchRule current;

    foreach (rawLine; content.splitLines())
    {
        auto line = rawLine.strip();
        if (!line.length || line.startsWith("#") || line.startsWith("//"))
            continue;

        if (line.startsWith("watch_rule"))
        {
            inRule = true;
            current = DeviceMatchRule.init;
            continue;
        }
        if (line == "}")
        {
            if (inRule)
            {
                cfg.watchRules ~= current;
                inRule = false;
            }
            continue;
        }

        if (!inRule)
        {
            if (line.startsWith("default_source "))
                cfg.defaultSourceQuery = extractQuoted(line);
            else if (line.startsWith("default_target "))
                cfg.defaultTargetQuery = extractQuoted(line);
            else if (line.startsWith("mixdown "))
                cfg.mixdownMode = parseMixdownMode(extractQuoted(line));
            else if (line.startsWith("auto_sync_format "))
                cfg.autoSyncFormat = line.indexOf("true") >= 0;
            else if (line.startsWith("auto_heal_apo "))
                cfg.autoHealApo = line.indexOf("true") >= 0;
            else if (line.startsWith("auto_restart_audiosrv "))
                cfg.autoRestartAudiosrv = line.indexOf("true") >= 0;
            else if (line.startsWith("poll_interval_ms "))
            {
                auto val = line["poll_interval_ms ".length .. $].strip();
                try
                    cfg.pollIntervalMs = val.to!uint;
                catch (Exception) {}
            }
        }
        else
        {
            if (line.startsWith("id "))
                current.ruleId = extractQuoted(line);
            else if (line.startsWith("friendly_name "))
                current.friendlyName = extractQuoted(line);
            else if (line.startsWith("vid_pid "))
                current.hardwareVidPid = extractQuoted(line);
            else if (line.startsWith("container_id "))
                current.containerId = extractQuoted(line);
            else if (line.startsWith("last_guid "))
                current.lastKnownGuid = extractQuoted(line);
            else if (line.startsWith("flow "))
                current.flow = extractQuoted(line) == "render" ? EndpointFlow.render : EndpointFlow.capture;
            else if (line.startsWith("auto_heal_apo "))
                current.autoHealApo = line.indexOf("true") >= 0;
            else if (line.startsWith("auto_sync_format "))
                current.autoSyncFormat = line.indexOf("true") >= 0;
        }
    }

    return cfg;
}

/// Load `DuplicatorConfig` from `path` if it exists, otherwise return defaults.
DuplicatorConfig loadConfigFile(string path) @safe
{
    if (!path.length || !exists(path))
        return DuplicatorConfig.init;
    return parseConfigSdl(readText(path));
}

/// Persist `DuplicatorConfig` to `path`, creating parent directories as needed.
void saveConfigFile(string path, const DuplicatorConfig cfg) @safe
{
    auto parent = dirName(path);
    if (parent.length && !exists(parent))
        mkdirRecurse(parent);
    write(path, serializeConfigSdl(cfg));
}

unittest
{
    DuplicatorConfig cfg;
    cfg.defaultSourceQuery = `Blue Yeti "Pro"`;
    cfg.defaultTargetQuery = "Audio Device Duplicator (Cable Input)";
    cfg.mixdownMode = MixdownMode.monoToStereo;
    cfg.autoSyncFormat = true;
    cfg.pollIntervalMs = 1500;
    cfg.watchRules ~= DeviceMatchRule(
        "mic1", "Blue Yeti", "VID_B58E&PID_9E84", "{CONT-1}", "{GUID-1}",
        EndpointFlow.capture, true, true
    );

    auto sdl = serializeConfigSdl(cfg);
    auto parsed = parseConfigSdl(sdl);
    assert(parsed.defaultSourceQuery == `Blue Yeti "Pro"`);
    assert(parsed.defaultTargetQuery == "Audio Device Duplicator (Cable Input)");
    assert(parsed.mixdownMode == MixdownMode.monoToStereo);
    assert(parsed.pollIntervalMs == 1500);
    assert(parsed.watchRules.length == 1);
    assert(parsed.watchRules[0].hardwareVidPid == "VID_B58E&PID_9E84");
    assert(parsed.watchRules[0].lastKnownGuid == "{GUID-1}");
}
