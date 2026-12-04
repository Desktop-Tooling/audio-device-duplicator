#pragma once
// Lock-free WaveRT loopback ring buffer shared between the Virtual Cable
// Render pin (Cable Input) and Capture pin (Cable Output).

#include <ntddk.h>

namespace AddCable {

static constexpr ULONG kRingBytes = 256 * 1024; // 256 KiB (~680 ms at 48kHz stereo float)

struct LoopbackRing {
    UCHAR  Buffer[kRingBytes];
    volatile LONG WriteOffset;
    volatile LONG ReadOffset;
    volatile LONG ActiveWriters;
    KSPIN_LOCK Lock;

    void Initialize() {
        RtlZeroMemory(Buffer, sizeof(Buffer));
        WriteOffset = 0;
        ReadOffset = 0;
        ActiveWriters = 0;
        KeInitializeSpinLock(&Lock);
    }

    void Write(const UCHAR* Src, ULONG Bytes) {
        if (!Src || Bytes == 0) return;
        KLOCK_QUEUE_HANDLE qh;
        KeAcquireInStackQueuedSpinLock(&Lock, &qh);
        ULONG w = static_cast<ULONG>(WriteOffset) % kRingBytes;
        ULONG first = min(Bytes, kRingBytes - w);
        RtlCopyMemory(Buffer + w, Src, first);
        if (Bytes > first) {
            RtlCopyMemory(Buffer, Src + first, Bytes - first);
        }
        WriteOffset = static_cast<LONG>((w + Bytes) % kRingBytes);
        KeReleaseInStackQueuedSpinLock(&qh);
    }

    void Read(UCHAR* Dst, ULONG Bytes) {
        if (!Dst || Bytes == 0) return;
        KLOCK_QUEUE_HANDLE qh;
        KeAcquireInStackQueuedSpinLock(&Lock, &qh);
        if (ActiveWriters <= 0) {
            RtlZeroMemory(Dst, Bytes);
            KeReleaseInStackQueuedSpinLock(&qh);
            return;
        }
        ULONG r = static_cast<ULONG>(ReadOffset) % kRingBytes;
        ULONG first = min(Bytes, kRingBytes - r);
        RtlCopyMemory(Dst, Buffer + r, first);
        if (Bytes > first) {
            RtlCopyMemory(Dst + first, Buffer, Bytes - first);
        }
        ReadOffset = static_cast<LONG>((r + Bytes) % kRingBytes);
        KeReleaseInStackQueuedSpinLock(&qh);
    }
};

} // namespace AddCable
