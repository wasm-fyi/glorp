module snapshot;

import simd_diff;
import rle_xor;

@nogc nothrow:

extern(C) void* memcpy(void* dst, const(void)* src, size_t n);
extern(C) void* memset(void* dst, int c, size_t n);

enum size_t NUM_PAGES = 8;
enum size_t MEM_BYTES = NUM_PAGES * WASM_PAGE_BYTES;
enum size_t MAX_RLE_PAGE = WASM_PAGE_BYTES + (CHUNKS_PER_PAGE / 16) + 256;
enum size_t DELTA_ARENA_BYTES = 256 * 1024;

struct PageDiffEntry {
    uint pageIdx;
    uint rleOffset;
    uint rleLen;
    ulong prevHash;
    ulong newHash;
}

struct Checkpoint {
    uint numDirty;
    PageDiffEntry[NUM_PAGES] entries;
    ulong[NUM_PAGES] pageHashes;
}

__gshared ubyte[MEM_BYTES] g_guestMem;
__gshared ubyte[MEM_BYTES] g_shadowMem;
__gshared ubyte[WASM_PAGE_BYTES] g_xorScratch;
__gshared ubyte[DELTA_ARENA_BYTES] g_deltaArena;
__gshared uint g_deltaCursor;
__gshared Checkpoint[4] g_checkpoints;
__gshared ulong[NUM_PAGES] g_shadowHashes;

void resetGuestMemory(ulong seed) {
    g_deltaCursor = 0;
    ulong s = seed;
    // Deterministically populate 512KB guest memory with structured patterns + zero regions
    for (size_t p = 0; p < NUM_PAGES; p++) {
        ubyte* page = g_guestMem.ptr + p * WASM_PAGE_BYTES;
        if (p == 3 || p == 6) {
            memset(page, 0, WASM_PAGE_BYTES);
            for (size_t j = 0; j < 256; j++) {
                s = s * 6364136223846793005UL + 1442695040888963407UL;
                page[j * 128] = cast(ubyte)(s >> 56);
            }
        } else {
            uint* wptr = cast(uint*)page;
            for (size_t w = 0; w < WASM_PAGE_BYTES / 4; w++) {
                s = s * 6364136223846793005UL + 1442695040888963407UL;
                wptr[w] = cast(uint)(s >> 32) ^ cast(uint)(p * 0x9E3779B9U + w);
            }
        }
    }
    memcpy(g_shadowMem.ptr, g_guestMem.ptr, MEM_BYTES);
    for (size_t p = 0; p < NUM_PAGES; p++) {
        g_shadowHashes[p] = hashPage64kSimd(g_shadowMem.ptr + p * WASM_PAGE_BYTES);
    }
}

void mutateGuestStep(uint stepIdx, ulong seed) {
    ulong s = seed ^ (cast(ulong)stepIdx * 0x9E3779B97F4A7C15UL);
    // Sparse writes across 4 pages while leaving other 4 pages untouched
    uint[4] targetPages = [
        (stepIdx * 3) % NUM_PAGES,
        (stepIdx * 3 + 1) % NUM_PAGES,
        (stepIdx * 3 + 4) % NUM_PAGES,
        (stepIdx * 3 + 5) % NUM_PAGES
    ];
    for (size_t ti = 0; ti < 4; ti++) {
        ubyte* page = g_guestMem.ptr + targetPages[ti] * WASM_PAGE_BYTES;
        size_t numSpans = 6 + ti * 3;
        for (size_t k = 0; k < numSpans; k++) {
            s = s * 6364136223846793005UL + 1442695040888963407UL;
            size_t off = (cast(size_t)(s >> 40) % (WASM_PAGE_BYTES - 256)) & ~15UL;
            size_t len = 32 + (cast(size_t)(s >> 24) & 0x70);
            if ((k & 1) == 0) {
                memset(page + off, cast(ubyte)(s & 0xFF), len);
            } else {
                for (size_t b = 0; b < len; b++) {
                    page[off + b] ^= cast(ubyte)((s >> ((b & 7) * 8)) & 0xFF);
                }
            }
        }
    }
}

bool captureCheckpoint(uint slot) {
    if (slot >= 4) return false;
    Checkpoint* cp = &g_checkpoints[slot];
    cp.numDirty = 0;

    for (uint p = 0; p < NUM_PAGES; p++) {
        const(ubyte)* cur = g_guestMem.ptr + p * WASM_PAGE_BYTES;
        ulong hCur = hashPage64kSimd(cur);
        cp.pageHashes[p] = hCur;

        if (hCur == g_shadowHashes[p]) {
            continue;
        }

        ubyte* sh = g_shadowMem.ptr + p * WASM_PAGE_BYTES;
        if (!xorPage64kSimd(sh, cur, g_xorScratch.ptr)) {
            continue;
        }

        size_t avail = DELTA_ARENA_BYTES - g_deltaCursor;
        size_t rleLen = compressXorPageRle(g_xorScratch.ptr, g_deltaArena.ptr + g_deltaCursor, avail);
        if (rleLen == 0) return false;

        PageDiffEntry* ent = &cp.entries[cp.numDirty++];
        ent.pageIdx = p;
        ent.rleOffset = g_deltaCursor;
        ent.rleLen = cast(uint)rleLen;
        ent.prevHash = g_shadowHashes[p];
        ent.newHash = hCur;

        g_deltaCursor += cast(uint)rleLen;
        memcpy(sh, cur, WASM_PAGE_BYTES);
        g_shadowHashes[p] = hCur;
    }
    return true;
}

bool rollbackCheckpoint(uint slot) {
    if (slot >= 4) return false;
    const Checkpoint* cp = &g_checkpoints[slot];
    for (uint i = 0; i < cp.numDirty; i++) {
        const PageDiffEntry* ent = &cp.entries[i];
        ubyte* dst = g_guestMem.ptr + ent.pageIdx * WASM_PAGE_BYTES;
        ubyte* sh = g_shadowMem.ptr + ent.pageIdx * WASM_PAGE_BYTES;
        if (!applyRleXorRollback(g_deltaArena.ptr + ent.rleOffset, ent.rleLen, dst)) {
            return false;
        }
        ulong restoredHash = hashPage64kSimd(dst);
        if (restoredHash != ent.prevHash) return false;
        memcpy(sh, dst, WASM_PAGE_BYTES);
        g_shadowHashes[ent.pageIdx] = restoredHash;
    }
    return true;
}
