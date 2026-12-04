// WaveRT Miniport skeleton for Audio Device Duplicator Virtual Audio Cable.
// Supports paired Render ("Cable Input") and Capture ("Cable Output") pins
// across 44.1 kHz, 48 kHz, and 96 kHz, 1-8 channels, 16/24/32-bit PCM & IEEE Float.

#include <portcls.h>
#include <stdunk.h>
#include "ringbuffer.h"

namespace AddCable {

static LoopbackRing gSharedCableRing;

// WaveRT cyclic buffer descriptor helper used by PortCls IMiniportWaveRTStream
struct CableStreamContext {
    BOOLEAN IsCapture;
    ULONG   SampleRate;
    USHORT  Channels;
    USHORT  BitsPerSample;
    PUCHAR  DmaBuffer;
    ULONG   DmaBufferSize;
    ULONG   LastPosition;

    void TransferStep(ULONG currentOffset) {
        if (!DmaBuffer || DmaBufferSize == 0) return;
        ULONG delta = (currentOffset >= LastPosition)
            ? (currentOffset - LastPosition)
            : (DmaBufferSize - LastPosition + currentOffset);
        if (delta == 0) return;

        ULONG pos = LastPosition;
        ULONG remaining = delta;
        while (remaining > 0) {
            ULONG chunk = min(remaining, DmaBufferSize - pos);
            if (IsCapture) {
                gSharedCableRing.Read(DmaBuffer + pos, chunk);
            } else {
                gSharedCableRing.Write(DmaBuffer + pos, chunk);
            }
            pos = (pos + chunk) % DmaBufferSize;
            remaining -= chunk;
        }
        LastPosition = currentOffset;
    }
};

} // namespace AddCable
