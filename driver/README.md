# Audio Device Duplicator Virtual Audio Cable (WaveRT Driver)

This directory contains the WDM / PortCls WaveRT kernel virtual audio cable driver (`AddVirtualCable.inf` + `src/`).

## How It Works

* Exposes paired **Render** (*Cable Input*) and **Capture** (*Cable Output*) endpoints backed by a lock-free cyclic kernel loopback ring buffer (`src/ringbuffer.h`).
* Supports 44.1 kHz, 48 kHz, and 96 kHz across 1–8 channels (16/24/32-bit PCM & IEEE Float) so the user-mode bridge (`audio-device-duplicator`) and `add_apo.dll` can align formats automatically without manual Windows Sound Control Panel tinkering.

## Kernel Driver Signing Notes (Windows 10/11 Secure Boot)

* **Local Development:** Requires Windows Driver Kit (WDK) + Test Signing (`bcdedit /set testsigning on`) and `Inf2Cat` / `SignTool`.
* **Production Distribution:** Windows 10/11 with Secure Boot enabled requires Microsoft Attestation Signing (EV Code Signing Certificate + Microsoft Partner Center Hardware Dashboard) for kernel `.sys` drivers.
* **Zero-Driver Fallback:** Even without installing the kernel `.sys` driver, `audio-device-duplicator` works immediately with any already-installed virtual cable (e.g., `VirtualDrivers/Virtual-Audio-Driver` or VB-CABLE) or physical hardware endpoints, and `add_apo.dll` operates purely in user-mode COM (`audiodg.exe`).
