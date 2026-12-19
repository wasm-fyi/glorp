module slab_pool;

import types;

enum size_t NUM_CLASSES = 8;
enum size_t SLAB_PAGE_SIZE = 8192;
enum size_t ARENA_CAPACITY = 1024 * 1024; // 1 MiB wasm64 backing arena

private immutable size_t[NUM_CLASSES] kClassSizes = [
    32, 64, 128, 256, 512, 1024, 2048, 4096
];

struct FreeSlot {
    FreeSlot* next;
    ulong tag;
}

struct SlabPool {
    ubyte* arenaBase;
    size_t arenaUsed;
    FreeSlot*[NUM_CLASSES] freeHeads;
    uint[NUM_CLASSES] classLive;
    PoolStats* stats;

    void init(PoolStats* st) nothrow @nogc {
        stats = st;
        arenaBase = cast(ubyte*) glorp_malloc(ARENA_CAPACITY);
        arenaUsed = 0;
        for (size_t i = 0; i < NUM_CLASSES; i++) {
            freeHeads[i] = null;
            classLive[i] = 0;
        }
    }

    int classForSize(size_t sz) const nothrow @nogc {
        for (int i = 0; i < cast(int) NUM_CLASSES; i++) {
            if (sz <= kClassSizes[i]) return i;
        }
        return -1;
    }

    private bool refillClass(int cls) nothrow @nogc {
        size_t objSz = kClassSizes[cls];
        size_t alignUsed = (arenaUsed + 15UL) & ~15UL;
        if (alignUsed + SLAB_PAGE_SIZE > ARENA_CAPACITY) {
            return false;
        }
        ubyte* page = arenaBase + alignUsed;
        arenaUsed = alignUsed + SLAB_PAGE_SIZE;
        size_t count = SLAB_PAGE_SIZE / objSz;
        for (size_t i = 0; i < count; i++) {
            FreeSlot* s = cast(FreeSlot*)(page + i * objSz);
            s.next = freeHeads[cls];
            s.tag = 0x51AB_0000UL | cast(ulong) cls;
            freeHeads[cls] = s;
        }
        return true;
    }

    void* allocClass(int cls) nothrow @nogc {
        if (cls < 0 || cls >= cast(int) NUM_CLASSES) return null;
        if (freeHeads[cls] is null) {
            if (!refillClass(cls)) return null;
        }
        FreeSlot* s = freeHeads[cls];
        freeHeads[cls] = s.next;
        classLive[cls]++;
        stats.slabAllocs++;
        stats.activeObjects++;
        size_t b = kClassSizes[cls];
        stats.liveBytes += b;
        if (stats.liveBytes > stats.peakBytes) {
            stats.peakBytes = stats.liveBytes;
        }
        // Zero initialize slab slot using 64-bit stores
        ulong* w = cast(ulong*) s;
        size_t words = b / 8;
        for (size_t i = 0; i < words; i++) {
            w[i] = 0;
        }
        return cast(void*) s;
    }

    void freeClass(void* ptr, int cls) nothrow @nogc {
        if (ptr is null || cls < 0 || cls >= cast(int) NUM_CLASSES) return;
        FreeSlot* s = cast(FreeSlot*) ptr;
        s.next = freeHeads[cls];
        s.tag = 0xF4EE_0000UL | cast(ulong) cls;
        freeHeads[cls] = s;
        if (classLive[cls] > 0) classLive[cls]--;
        if (stats.activeObjects > 0) stats.activeObjects--;
        size_t b = kClassSizes[cls];
        if (stats.liveBytes >= b) stats.liveBytes -= b;
        stats.slabFrees++;
    }

    void* allocBytes(size_t sz, out int outCls) nothrow @nogc {
        outCls = classForSize(sz);
        if (outCls < 0) return null;
        return allocClass(outCls);
    }

    ulong digest() const nothrow @nogc {
        ulong h = 0xcbf29ce484222325UL;
        h = mix64(h, cast(ulong) arenaUsed);
        for (size_t i = 0; i < NUM_CLASSES; i++) {
            h = mix64(h, cast(ulong) classLive[i]);
        }
        if (arenaBase !is null && arenaUsed > 0) {
            size_t sampleLen = arenaUsed < 4096 ? arenaUsed : 4096;
            h = mix64(h, XXH64(arenaBase, sampleLen, h));
        }
        return h;
    }
}
