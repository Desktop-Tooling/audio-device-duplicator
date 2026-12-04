/// Strictly `@nogc nothrow` lock-free Single-Producer Single-Consumer (SPSC)
/// audio ring buffer and shared-memory header layout for APO / WASAPI IPC.
module add.core.ringbuffer;

import core.atomic : atomicLoad, atomicStore, MemoryOrder;

/// Header placed at the front of shared memory mapped between `add_apo.dll`
/// (running inside `audiodg.exe`) and the user-mode controller.
struct SharedAudioBlock
{
    align(64):
    uint magic = 0x4144_4431; // 'ADD1'
    uint versionTag = 1;
    uint sampleRate = 48_000;
    uint channels = 2;
    uint capacitySamples = 32_768; // Must be power of 2
    shared uint writePos;
    shared uint readPos;
    shared uint underrunCount;
    shared uint overrunCount;
    shared uint activeFlag;
}

/// Lock-free SPSC float ring buffer backed by a fixed or caller-owned slice.
/// Capacity must be a power of 2 (`cap & (cap - 1) == 0`).
struct SpscAudioRing
{
    private float[] storage;
    private size_t mask;
    private shared size_t writeIdx;
    private shared size_t readIdx;
    private shared uint underruns;
    private shared uint overruns;

    /// Initialize over a caller-supplied power-of-2 buffer (can be static or Region/C-malloc backed).
    void initWithBuffer(float[] backing) @trusted pure nothrow @nogc
    in
    {
        assert(backing.length >= 2);
        assert((backing.length & (backing.length - 1)) == 0, "Ring capacity must be power of two");
    }
    do
    {
        storage = backing;
        mask = backing.length - 1;
        atomicStore!(MemoryOrder.rel)(writeIdx, 0);
        atomicStore!(MemoryOrder.rel)(readIdx, 0);
        atomicStore!(MemoryOrder.rel)(underruns, 0);
        atomicStore!(MemoryOrder.rel)(overruns, 0);
    }

    size_t capacity() const @safe pure nothrow @nogc
    {
        return storage.length;
    }

    /// Number of float samples currently available to read.
    size_t availableRead() const @trusted nothrow @nogc
    {
        const w = atomicLoad!(MemoryOrder.acq)(writeIdx);
        const r = atomicLoad!(MemoryOrder.acq)(readIdx);
        return w - r;
    }

    /// Free space (in float samples) available to write (reserves 1 slot to distinguish full/empty).
    size_t availableWrite() const @trusted nothrow @nogc
    {
        if (storage.length == 0)
            return 0;
        return (storage.length - 1) - availableRead();
    }

    /// Producer-side non-blocking push. Returns number of samples written.
    size_t push(const(float)[] src) @trusted nothrow @nogc
    {
        if (storage.length == 0 || src.length == 0)
            return 0;

        const w = atomicLoad!(MemoryOrder.raw)(writeIdx);
        const r = atomicLoad!(MemoryOrder.acq)(readIdx);
        const free = (storage.length - 1) - (w - r);
        const count = src.length <= free ? src.length : free;
        if (count < src.length)
        {
            const prev = atomicLoad!(MemoryOrder.raw)(overruns);
            atomicStore!(MemoryOrder.raw)(overruns, prev + 1);
        }

        foreach (i; 0 .. count)
        {
            storage[(w + i) & mask] = src[i];
        }
        atomicStore!(MemoryOrder.rel)(writeIdx, w + count);
        return count;
    }

    /// Consumer-side non-blocking pop. Returns number of samples read.
    size_t pop(float[] dst) @trusted nothrow @nogc
    {
        if (storage.length == 0 || dst.length == 0)
            return 0;

        const r = atomicLoad!(MemoryOrder.raw)(readIdx);
        const w = atomicLoad!(MemoryOrder.acq)(writeIdx);
        const avail = w - r;
        const count = dst.length <= avail ? dst.length : avail;
        if (count < dst.length)
        {
            const prev = atomicLoad!(MemoryOrder.raw)(underruns);
            atomicStore!(MemoryOrder.raw)(underruns, prev + 1);
        }

        foreach (i; 0 .. count)
        {
            dst[i] = storage[(r + i) & mask];
        }
        atomicStore!(MemoryOrder.rel)(readIdx, r + count);
        return count;
    }

    void reset() @trusted nothrow @nogc
    {
        atomicStore!(MemoryOrder.rel)(readIdx, atomicLoad!(MemoryOrder.acq)(writeIdx));
    }

    uint overrunCount() const @trusted nothrow @nogc
    {
        return atomicLoad!(MemoryOrder.acq)(overruns);
    }

    uint underrunCount() const @trusted nothrow @nogc
    {
        return atomicLoad!(MemoryOrder.acq)(underruns);
    }
}

unittest
{
    float[64] backing = 0.0f;
    SpscAudioRing ring;
    ring.initWithBuffer(backing[]);
    assert(ring.capacity() == 64);
    assert(ring.availableRead() == 0);
    assert(ring.availableWrite() == 63);

    float[40] inp;
    foreach (i; 0 .. 40)
        inp[i] = cast(float) (i + 1);

    assert(ring.push(inp[]) == 40);
    assert(ring.availableRead() == 40);

    float[25] out1;
    assert(ring.pop(out1[]) == 25);
    assert(out1[0] == 1.0f && out1[24] == 25.0f);

    // Push again to force index wrap-around
    float[40] inp2;
    foreach (i; 0 .. 40)
        inp2[i] = cast(float) (100 + i);
    assert(ring.push(inp2[]) == 40);

    float[55] out2;
    assert(ring.pop(out2[]) == 55);
    assert(out2[0] == 26.0f && out2[14] == 40.0f);
    assert(out2[15] == 100.0f && out2[54] == 139.0f);
    assert(ring.availableRead() == 0);
}
