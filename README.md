# Audio Device Duplicator — Virtual Audio Cable & Self-Healing Windows APO

**Audio Device Duplicator** is an open-source **virtual audio cable**, real-time **WASAPI device duplicator**, and **self-healing Windows Audio Processing Object (APO) bridge** written in **D** (`ldc2` + `tgc` + `dui` + `dew` + `vello-d`).

It solves the three hardest reliability problems in Windows virtual audio routing:

1. **Zero manual sample-rate or channel-width tinkering:** Automatically detects endpoint formats (`PKEY_AudioEngine_DeviceFormat`), duplicates mono microphones onto stereo virtual cables (eliminating the left-channel-only bug), folds down 5.1/7.1 sources, and resamples between mismatched clock rates (`44.1 kHz` ↔ `48 kHz` ↔ `96 kHz`) in a `@nogc nothrow` cubic Hermite pipeline.
2. **Self-healing across slow boots & USB/Bluetooth GUID churn:** Instead of binding permanently to volatile Windows Endpoint GUIDs like Equalizer APO does, `IMMNotificationClient` matches hardware by `ContainerId`, `VID/PID`, and friendly name, automatically healing APO registrations (`HKLM\...\FxProperties`) when devices reconnect.
3. **Real-time safety (`tgc` + `@nogc`):** The `audiodg.exe` COM APO (`add_apo.dll`) and MMCSS `Pro Audio` WASAPI bridge run strictly `@nogc nothrow` with lock-free SPSC ring buffers, while the desktop patchbay UI runs on `tgc` (non-blocking thread-local GC) + GPU-accelerated `vello-d`.

---

## Distribution: Solo or Bundled

* **Solo:** Install `AudioDeviceDuplicator-<version>-x64.msi` for clean virtual audio cable routing, device duplication, and self-healing APO management.
* **Bundled (Default with Secure Voice Changer):** Ships pre-bundled inside [Secure Voice Changer](https://github.com/Desktop-Tooling/secure-voice-changer) so journalists and anonymous sources get a working virtual audio cable out of the box.

---

## Architecture

```text
audio-device-duplicator/
├── dub.sdl                 # Root CLI + pure-D GPU desktop UI (tgc + dui + dew + vello-d)
├── help.sdl                # Canonical OpenShellOrg CLI help schema (rendered by prohelp)
├── source/                 # CLI entrypoint (`app.d`) and patchbay UI (`add_ui/`)
├── libs/
│   ├── core/               # `audio-device-duplicator:core` — @nogc SPSC ring, mixer, resampler, identity matcher
│   ├── windows/            # `audio-device-duplicator:windows` — WASAPI bridge, IMMNotificationClient watcher, APO planner
│   └── apo/                # `audio-device-duplicator:apo` -> `add_apo.dll` COM Audio Processing Object
├── driver/                 # WaveRT Virtual Audio Cable WDK driver (`AddVirtualCable.inf` + `src/`)
└── packaging/wix/          # WiX v5 MSI installer definition
```

---

## Quick Start

### Library Usage (DUB)

```sdl
dependency "audio-device-duplicator:core" version="~>0.1.0"
dependency "audio-device-duplicator:windows" version="~>0.1.0"
```

### Build & Test (LDC2)

```powershell
dub test :core --compiler=ldc2
dub test :windows --compiler=ldc2
dub test :apo --compiler=ldc2
dub build :apo --compiler=ldc2 --build=release
dub build --compiler=ldc2 --build=release
```

### CLI Usage

```powershell
.\bin\audio-device-duplicator.exe ?
.\bin\audio-device-duplicator.exe devices --json
.\bin\audio-device-duplicator.exe duplicate --from "Microphone" --to "Cable Input"
.\bin\audio-device-duplicator.exe watch --dry-run
.\bin\audio-device-duplicator.exe apo plan --device "Microphone" --dry-run
.\bin\audio-device-duplicator.exe driver --json
.\bin\audio-device-duplicator.exe doctor
```

---

## Changelog

See [CHANGELOG.adoc](CHANGELOG.adoc).

## License

MIT — see [LICENSE](LICENSE).
