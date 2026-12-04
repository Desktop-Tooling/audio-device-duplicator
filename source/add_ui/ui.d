/// Declarative `dui` + `dew` patchbay UI for Audio Device Duplicator.
module add_ui.ui;

import std.algorithm : max, min;
import std.format : format;

import dew;
import dew.layout;
import dui;
import dui.theme;
import dui.theme_paint;

import add.core;
import add.win;
import add_ui.model;
import add_ui.theme;
import add_ui.versioninfo;

struct AddLayoutHooks
{
    NodeId inputMeterWell;
    NodeId outputMeterWell;
    NodeId logWell;

    void reset() @safe nothrow
    {
        inputMeterWell = NodeId.init;
        outputMeterWell = NodeId.init;
        logWell = NodeId.init;
    }
}

struct AddSession
{
    AddUiModel model;
    AddLayoutHooks hooks;
    State!int tick = State!int(0);

    void delegate() @safe onRefreshDevices;
    void delegate() @safe onToggleBridge;
    void delegate() @safe onToggleWatcher;
    void delegate() @safe onPlanApoDryRun;

    void bump() @safe
    {
        tick = tick.value + 1;
    }
}

void bindAddStates(ref DuiApp app, ref AddSession s) @safe
{
    app.bind(s.tick);
}

private string truncateText(string text, size_t maxChars) @safe
{
    if (text.length <= maxChars || maxChars < 4)
        return text;
    return text[0 .. maxChars - 3] ~ "...";
}

Widget buildAddRoot(ref AddSession s) @trusted
{
    s.hooks.reset();

    auto header = Container().width(Length.percent(100)).height(50);
    auto bodyContent = buildPatchbayBody(s);
    auto footer = buildFooterBar(s);

    return hintSurface(
        VStack(header, bodyContent, footer)
            .width(Length.percent(100))
            .height(Length.percent(100))
            .alignItems(AlignItems.Stretch),
        SurfaceRole.window);
}

private Widget buildFooterBar(ref AddSession s) @trusted
{
    string left = s.model.driverStatus.virtualCablePresent
        ? "Virtual Cable: READY"
        : "Virtual Cable: Using physical/installed endpoints (see driver/AddVirtualCable.inf)";
    string right = s.model.statusMessage.length ? s.model.statusMessage : APP_REPO_URL;

    return hintSurface(
        HStack(
            Label(left, LabelStyle.caption).height(16),
            Spacer(),
            Label(truncateText(right, 64), LabelStyle.caption).height(16)
        ).padding(6).width(Length.percent(100)).height(28).alignItems(AlignItems.Center),
        SurfaceRole.muted);
}

private Widget buildPatchbayBody(ref AddSession s) @trusted
{
    auto sPtr = &s;

    // Column 1: Source Capture Endpoints
    Widget[] capRows = [
        Label("1. SOURCE CAPTURE DEVICE", LabelStyle.caption).height(16),
        Separator(false),
    ];
    foreach (i, ref dev; s.model.captureDevices)
    {
        if (i >= 6) break;
        const idx = i;
        const selected = s.model.selectedCaptureIdx == cast(ptrdiff_t) i;
        capRows ~= StyledButton(
            truncateText(dev.friendlyName, 30) ~ "  [" ~ shortFormatTag(dev.activeFormat) ~ "]",
            selected ? ButtonVariant.accent : ButtonVariant.bordered,
            () @trusted {
                sPtr.model.selectedCaptureIdx = cast(ptrdiff_t) idx;
                sPtr.bump();
            }
        ).width(Length.percent(100)).height(30);
    }
    if (s.model.captureDevices.length == 0)
        capRows ~= Label("No active capture endpoints found.", LabelStyle.secondary).height(20);
    capRows ~= Spacer();

    auto srcInfo = s.model.activeSource();
    if (srcInfo !is null)
    {
        capRows ~= Label("VID/PID: " ~ (srcInfo.hardwareVidPid.length ? srcInfo.hardwareVidPid : "integrated/virtual"),
            LabelStyle.tertiary).height(16);
        capRows ~= Label("GUID: " ~ truncateText(srcInfo.endpointGuid, 28), LabelStyle.tertiary).height(16);
    }

    auto capCard = hintSurface(
        VStack(capRows).spacing(6).padding(14).width(350).height(Length.percent(100)).alignItems(AlignItems.Stretch),
        SurfaceRole.card, true);

    // Column 2: Format Engine, Mixdown, Bridge & APO Watcher
    auto plan = s.model.currentPlan();
    auto inWell = Container().width(Length.percent(100)).height(16);
    auto outWell = Container().width(Length.percent(100)).height(16);
    s.hooks.inputMeterWell = inWell.id;
    s.hooks.outputMeterWell = outWell.id;

    string planText = "Select both endpoints";
    if (s.model.activeSource() !is null && s.model.activeTarget() !is null)
    {
        planText = plan.isBitTransparent()
            ? "Bit-transparent (rates & channels match)"
            : format("Resample x%.3f · Mixdown: %s", plan.ratio, mixdownModeLabel(plan.resolvedMixdown));
    }

    Widget[] midRows = [
        Label("2. AUTO FORMAT & MIXDOWN ENGINE", LabelStyle.caption).height(16),
        Separator(false),
        Label(planText, LabelStyle.headline).height(20),
        Label("Input Level", LabelStyle.tertiary).height(15),
        inWell,
        Label("Output Level", LabelStyle.tertiary).height(15),
        outWell,
        HStack(
            StyledButton(
                s.model.bridgeRunning ? "Stop Duplicator Bridge" : "Start Duplicator Bridge",
                s.model.bridgeRunning ? ButtonVariant.destructive : ButtonVariant.accent,
                () @trusted {
                    if (sPtr.onToggleBridge !is null) sPtr.onToggleBridge();
                }
            ).width(210).height(34),
            StyledButton("Refresh", ButtonVariant.bordered, () @trusted {
                if (sPtr.onRefreshDevices !is null) sPtr.onRefreshDevices();
            }).width(96).height(34)
        ).spacing(8).width(Length.percent(100)).height(36).alignItems(AlignItems.Center),
        Separator(false),
        Label("SELF-HEALING APO & GUID WATCHER", LabelStyle.caption).height(16),
        HStack(
            StyledButton(
                s.model.watcherActive ? "Watcher: ON" : "Watcher: OFF",
                s.model.watcherActive ? ButtonVariant.accent : ButtonVariant.bordered,
                () @trusted {
                    if (sPtr.onToggleWatcher !is null) sPtr.onToggleWatcher();
                }
            ).width(150).height(30),
            StyledButton("Plan APO (Dry-Run)", ButtonVariant.bordered, () @trusted {
                if (sPtr.onPlanApoDryRun !is null) sPtr.onPlanApoDryRun();
            }).width(160).height(30)
        ).spacing(8).width(Length.percent(100)).height(32).alignItems(AlignItems.Center),
    ];

    auto logWell = Container().width(Length.percent(100)).flexGrow(1);
    s.hooks.logWell = logWell.id;
    midRows ~= logWell;

    auto midCard = hintSurface(
        VStack(midRows).spacing(8).padding(14).flexGrow(1).height(Length.percent(100)).alignItems(AlignItems.Stretch),
        SurfaceRole.card, true);

    // Column 3: Target Virtual Cable / Render Endpoints
    Widget[] renRows = [
        Label("3. TARGET / VIRTUAL CABLE", LabelStyle.caption).height(16),
        Separator(false),
    ];
    foreach (i, ref dev; s.model.renderDevices)
    {
        if (i >= 6) break;
        const idx = i;
        const selected = s.model.selectedRenderIdx == cast(ptrdiff_t) i;
        const tag = dev.isVirtualCable ? "[VC] " : "";
        renRows ~= StyledButton(
            tag ~ truncateText(dev.friendlyName, 26) ~ "  [" ~ shortFormatTag(dev.activeFormat) ~ "]",
            selected ? ButtonVariant.accent : ButtonVariant.bordered,
            () @trusted {
                sPtr.model.selectedRenderIdx = cast(ptrdiff_t) idx;
                sPtr.bump();
            }
        ).width(Length.percent(100)).height(30);
    }
    if (s.model.renderDevices.length == 0)
        renRows ~= Label("No active render endpoints found.", LabelStyle.secondary).height(20);
    renRows ~= Spacer();

    renRows ~= Label(s.model.driverStatus.apoDllPresent
        ? "APO DLL: add_apo.dll ready"
        : "APO DLL: run dub build :apo", LabelStyle.tertiary).height(16);

    auto renCard = hintSurface(
        VStack(renRows).spacing(6).padding(14).width(350).height(Length.percent(100)).alignItems(AlignItems.Stretch),
        SurfaceRole.card, true);

    return HStack(capCard, midCard, renCard)
        .spacing(12)
        .padding(14)
        .width(Length.percent(100))
        .flexGrow(1)
        .alignItems(AlignItems.Stretch);
}

void renderAddFrame(ref DuiApp app, ref AddSession s) @trusted
{
    if (app.needsRebuild)
        app.rebuild();

    if (app.dew.scaleSource !is null)
        app.dew.contentScale = app.dew.scaleSource.contentScale();

    layoutTree(app.dew.ui.store, app.dew.root, app.dew.width, app.dew.height);
    app.dew.list.clear();

    auto interaction = PaintInteractionState(app.dew.focused, app.hoveredNode, app.pressedNode);
    paintThemedTree(app.dew.ui.store, app.dew.root, app.dew.list, app.theme.current, app.paintHints, interaction);

    paintAddOverlays(app.dew.ui.store, app.dew.list, s);

    app.dew.list.applyContentScale(app.dew.contentScale);
    if (app.dew.backend !is null)
        app.dew.backend.present(app.dew.list, cast(uint) app.dew.physicalWidth, cast(uint) app.dew.physicalHeight);
}

private void paintAddOverlays(ref NodeStore store, ref DisplayList list, ref AddSession s) @trusted
{
    const float w = store[NodeId(0)].w;

    // Header dark toolbar
    list.fillRect(0, 0, w, 50, ColorRgba.rgb(20, 24, 30));
    list.fillRect(0, 49, w, 1.5f, ColorRgba.rgb(10, 12, 16));
    paintStatusLed(list, 24, 25, 4.5f, s.model.bridgeRunning || s.model.driverStatus.virtualCablePresent,
        ColorRgba.rgb(16, 185, 129), ColorRgba.rgb(245, 158, 11));
    list.textRun(40, 30, 14, true, "AUDIO DEVICE DUPLICATOR", ColorRgba.rgb(244, 247, 250));
    list.textRun(265, 29, 11, false, "//  Virtual Cable & Self-Healing APO", ColorRgba.rgb(148, 160, 174));
    if (w > 540)
        list.textRun(w - 175, 29, 11, false, "v" ~ APP_VERSION ~ "  |  D + tgc", ColorRgba.rgb(140, 152, 164));

    if (s.hooks.inputMeterWell.valid)
    {
        ref Node n = store[s.hooks.inputMeterWell];
        paintHorizontalMeter(list, n.x, n.y, n.w, n.h, s.model.inputPeak, ColorRgba.rgb(16, 185, 129));
    }
    if (s.hooks.outputMeterWell.valid)
    {
        ref Node n = store[s.hooks.outputMeterWell];
        paintHorizontalMeter(list, n.x, n.y, n.w, n.h, s.model.outputPeak, ColorRgba.rgb(13, 148, 136));
    }
    if (s.hooks.logWell.valid)
    {
        ref Node ln = store[s.hooks.logWell];
        paintRecessedWell(list, ln.x, ln.y, ln.w, ln.h, 4, ColorRgba.rgb(12, 16, 22));
        list.clipPush(ln.x + 8, ln.y + 8, ln.w - 16, ln.h - 16);
        const float lineH = 15.0f;
        const size_t maxVis = ln.h > 24 ? cast(size_t) ((ln.h - 16) / lineH) : 6;
        const size_t start = s.model.eventLogs.length > maxVis ? s.model.eventLogs.length - maxVis : 0;
        float ly = ln.y + 20.0f;
        foreach (line; s.model.eventLogs[start .. $])
        {
            list.textRun(ln.x + 10, ly, 10.5f, false, line, ColorRgba.rgb(110, 231, 183));
            ly += lineH;
        }
        list.clipPop();
    }
}

unittest
{
    AddSession s;
    s.model.loadDevices(enumerateAudioDevices());
    s.model.driverStatus = probeVirtualCableEnvironment();
    s.model.appendLog("[add] Headless UI check initialized");

    DuiApp app;
    app.theme.current = patchbayStudioTokens();
    bindAddStates(app, s);
    app.init((ref UiBuilder ui) { return buildAddRoot(s); }, new SoftwareBackend(1120, 720));
    app.theme.current = patchbayStudioTokens();
    app.dew.resize(1120, 720);
    renderAddFrame(app, s);
    assert(app.dew.list.cmds.length > 0);
    assert(s.hooks.inputMeterWell.valid);
    assert(s.hooks.outputMeterWell.valid);
    assert(s.hooks.logWell.valid);
}
