/// Windows Core Audio enumeration, WASAPI low-latency bridge, self-healing
/// IMMNotificationClient endpoint watcher, FxProperties APO registry manager,
/// and WaveRT virtual audio cable driver probe.
module add.win;

public import add.win.com_audio;
public import add.win.devices;
public import add.win.wasapi_bridge;
public import add.win.watcher;
public import add.win.apo_registry;
public import add.win.driver_probe;
