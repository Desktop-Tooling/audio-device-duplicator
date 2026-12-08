/// Headless (CI/smoke) and GPU windowed (GLFW + Vello) host for Audio Device Duplicator.
module add_ui.host;

import core.atomic : atomicLoad, MemoryOrder;
import std.stdio : stderr, writeln;
import std.string : format;

import dew;
import dui;

import add.core;
import add.win;
import add_ui.model;
import add_ui.theme;
import add_ui.ui;
import add_ui.versioninfo;

void initAddSession(ref AddSession s) @trusted
{
    s.model.loadDevices(enumerateAudioDevices());
    s.model.driverStatus = probeVirtualCableEnvironment();
    s.model.appendLog("[add] Loaded " ~ format("%u capture, %u render endpoints",
        s.model.captureDevices.length, s.model.renderDevices.length));
    s.model.appendLog("[add] " ~ s.model.driverStatus.guidance);
}

void runHeadlessSmoke() @trusted
{
    writeln(appVersionLine());
    AddSession s;
    initAddSession(s);

    DuiApp app;
    app.theme.current = patchbayStudioTokens();
    bindAddStates(app, s);
    app.init((ref UiBuilder ui) { return buildAddRoot(s); }, new SoftwareBackend(1120, 720));
    app.theme.current = patchbayStudioTokens();
    app.dew.resize(1120, 720);
    renderAddFrame(app, s);
    writeln("headless OK; capture=", s.model.captureDevices.length,
        " render=", s.model.renderDevices.length,
        " cmds=", app.dew.list.cmds.length);
}

version (AddWindowed)
{
    import glfw3.api;

    version (Windows)
    {
        import core.sys.windows.windows;
        extern (C) HWND glfwGetWin32Window(GLFWwindow* window);
    }

    private bool attachVelloBackend(VelloRenderBackend gpu, GLFWwindow* window, uint w, uint h) @trusted
    {
        version (Windows)
        {
            HWND hwnd = glfwGetWin32Window(window);
            HINSTANCE hinstance = GetModuleHandleA(null);
            gpu.attach(cast(void*) hwnd, cast(void*) hinstance, w, h);
            return gpu.attached;
        }
        else
        {
            return false;
        }
    }

    void runWindowedApp() @trusted
    {
        if (!glfwInit())
        {
            stderr.writeln("glfwInit failed");
            return;
        }
        scope (exit)
            glfwTerminate();

        glfwWindowHint(GLFW_CLIENT_API, GLFW_NO_API);
        enum int winW = 1160;
        enum int winH = 740;
        auto window = glfwCreateWindow(winW, winH, "Audio Device Duplicator", null, null);
        if (window is null)
        {
            stderr.writeln("glfwCreateWindow failed");
            return;
        }
        scope (exit)
            glfwDestroyWindow(window);

        auto gpu = new VelloRenderBackend();
        if (!attachVelloBackend(gpu, window, winW, winH))
        {
            stderr.writeln("Vello GPU surface attach failed on this platform.");
            return;
        }
        scope (exit)
            gpu.shutdown();

        auto bridge = new WasapiDuplicatorSession();
        scope (exit)
            bridge.stop();

        version (Windows)
        {
            auto watcher = new EndpointWatcherHandle();
            scope (exit)
                watcher.stop();
        }

        AddSession session;
        initAddSession(session);
        auto sPtr = &session;

        session.onRefreshDevices = () @trusted {
            sPtr.model.loadDevices(enumerateAudioDevices());
            sPtr.model.driverStatus = probeVirtualCableEnvironment();
            sPtr.model.appendLog("[add] Refreshed endpoints.");
            sPtr.bump();
        };

        session.onToggleBridge = () @trusted {
            if (bridge.isRunning())
            {
                bridge.stop();
                sPtr.model.bridgeRunning = false;
                sPtr.model.statusMessage = "Bridge stopped";
                sPtr.model.appendLog("[bridge] Stopped.");
            }
            else
            {
                const src = sPtr.model.activeSource();
                const dst = sPtr.model.activeTarget();
                if (src is null || dst is null)
                {
                    sPtr.model.appendLog("[bridge] Select both source and target endpoints first.");
                }
                else if (bridge.start(src.endpointId, dst.endpointId, sPtr.model.mixdownMode))
                {
                    sPtr.model.bridgeRunning = true;
                    sPtr.model.statusMessage = "Bridging " ~ src.friendlyName ~ " -> " ~ dst.friendlyName;
                    sPtr.model.appendLog("[bridge] Started: " ~ src.friendlyName ~ " -> " ~ dst.friendlyName);
                }
                else
                {
                    sPtr.model.appendLog("[bridge] Failed: " ~ bridge.telemetry.errorMessage);
                }
            }
            sPtr.bump();
        };

        session.onToggleWatcher = () @trusted {
            version (Windows)
            {
                if (sPtr.model.watcherActive)
                {
                    watcher.stop();
                    sPtr.model.watcherActive = false;
                    sPtr.model.appendLog("[watcher] Stopped IMMNotificationClient.");
                }
                else if (watcher.start())
                {
                    sPtr.model.watcherActive = true;
                    sPtr.model.appendLog("[watcher] Listening for USB/BT GUID churn & slow boots.");
                }
                else
                {
                    sPtr.model.appendLog("[watcher] Failed to register IMMNotificationClient.");
                }
                sPtr.bump();
            }
        };

        session.onPlanApoDryRun = () @trusted {
            const src = sPtr.model.activeSource();
            if (src is null)
                return;
            auto plan = planApoRegistration(*src, false);
            auto res = applyApoPlan(plan, true);
            sPtr.model.appendLog("[apo] " ~ res.message);
            sPtr.bump();
        };

        DuiApp app;
        app.theme.current = patchbayStudioTokens();
        bindAddStates(app, session);
        session.essentials.onBeforeApplyUpdate = () @trusted {
            bridge.stop();
            version (Windows)
                watcher.stop();
        };
        session.essentials.onRequestQuit = () @trusted {
            glfwSetWindowShouldClose(window, 1);
        };
        app.init((ref UiBuilder ui) { return buildAddRoot(session); }, gpu);
        app.theme.current = patchbayStudioTokens();

        extern (C) void scaleThunk(void* win, float* sx, float* sy) nothrow @nogc
        {
            glfwGetWindowContentScale(cast(GLFWwindow*) win, sx, sy);
        }

        {
            int fbW, fbH;
            glfwGetFramebufferSize(window, &fbW, &fbH);
            auto scale = contentScaleFromGlfw(cast(void*) window, cast(GlfwContentScaleFn) &scaleThunk);
            app.dew.syncFromFramebuffer(fbW, fbH, scale);
        }
        renderAddFrame(app, session);

        bool mouseWasDown;
        double lastMx = -1, lastMy = -1;
        while (!glfwWindowShouldClose(window))
        {
            glfwWaitEventsTimeout(0.033);

            if (bridge.isRunning())
            {
                session.model.inputPeak = atomicLoad!(MemoryOrder.acq)(bridge.telemetry.inputPeak);
                session.model.outputPeak = atomicLoad!(MemoryOrder.acq)(bridge.telemetry.outputPeak);
                session.model.framesProcessed = atomicLoad!(MemoryOrder.acq)(bridge.telemetry.framesProcessed);
                app.requestRebuild();
            }

            version (Windows)
            {
                if (session.model.watcherActive && watcher.hasPendingChanges())
                {
                    foreach (note; watcher.drainRawNotifications())
                        session.model.appendLog("[notify] " ~ note);
                    session.model.loadDevices(enumerateAudioDevices());
                    app.requestRebuild();
                }
            }

            int fbW, fbH;
            glfwGetFramebufferSize(window, &fbW, &fbH);
            if (fbW <= 0 || fbH <= 0)
                continue;
            float sx, sy;
            glfwGetWindowContentScale(window, &sx, &sy);
            app.dew.syncFromFramebuffer(fbW, fbH, ScaleFactor(sx, sy));

            double mx, my;
            glfwGetCursorPos(window, &mx, &my);
            const down = glfwGetMouseButton(window, GLFW_MOUSE_BUTTON_LEFT) == GLFW_PRESS;
            if (down != mouseWasDown || mx != lastMx || my != lastMy)
            {
                PointerEvent ev;
                ev.x = cast(float) mx;
                ev.y = cast(float) my;
                ev.kind = PointerKind.Mouse;
                ev.phase = (down != mouseWasDown)
                    ? (down ? PointerPhase.Down : PointerPhase.Up)
                    : PointerPhase.Move;
                ev.button = PointerButton.Left;
                ev.pressed = down;
                ev.primary = true;
                app.pointer(ev);
                if (down != mouseWasDown)
                    app.requestRebuild();
            }
            mouseWasDown = down;
            lastMx = mx;
            lastMy = my;

            renderAddFrame(app, session);
        }
    }
}
else
{
    void runWindowedApp() @trusted
    {
        stderr.writeln("Built without GPU windowing (use `-c windowed`). Running headless check.");
        runHeadlessSmoke();
    }
}
