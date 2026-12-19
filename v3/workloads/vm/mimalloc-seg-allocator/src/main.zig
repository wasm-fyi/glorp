const std = @import("std");

extern "env" fn mi_exn_reset() void;
extern "env" fn mi_exn_guard_alloc(heap_id: i32, sz: i64, free_cnt: i32) i32;
extern "env" fn mi_exn_guard_free(magic: i64, exp_magic: i64, is_live: i32, heap_id: i32, blk_id: i32) i32;
extern "env" fn mi_exn_get_stat(which: i32) i64;

const SEGMENT_SIZE: usize = 2 * 1024 * 1024; // 2 MiB segment
const PAGE_SIZE: usize = 64 * 1024; // 64 KiB page
const PAGES_PER_SEG: usize = SEGMENT_SIZE / PAGE_SIZE; // 32 pages/segment
const NUM_SEGMENTS: usize = 4; // 8 MiB total segmented arena in memory64
const TOTAL_PAGES: usize = NUM_SEGMENTS * PAGES_PER_SEG; // 128 pages
const NUM_HEAPS: usize = 4;
const NUM_SIZE_CLASSES: usize = 8;
const SEGMENT_MAGIC: i64 = 0x4d494d414c4c4f43; // "MIMALLOC"

const SIZE_CLASSES = [NUM_SIZE_CLASSES]u32{ 32, 64, 128, 256, 512, 1024, 2048, 4096 };
const PAGE_DATA_OFFSET: usize = 128; // reserve 128B per 64KB page for metadata alignment

const PageMeta = struct {
    block_size: u32,
    capacity: u16,
    used: u16,
    free_head: i32,
    local_free_head: i32,
    thread_free_head: i32,
    free_count: i32,
    owner_heap: u8,
    size_class: u8,
    in_use: bool,
    seg_id: u8,
    live_bitmap: [32]u64, // up to 2048 blocks per 64KB page
};

const SegmentHeader = struct {
    magic: i64,
    seg_id: u32,
    owner_heap: u8,
    used_pages: u16,
    next_free_page: u16,
};

const HeapState = struct {
    id: u8,
    direct_page: [NUM_SIZE_CLASSES]i32,
    allocs: u64,
    frees: u64,
    delayed_frees: u64,
    collections: u64,
    oom_fallbacks: u64,
};

// Large 8 MiB aligned arena in memory64!
var g_arena: [NUM_SEGMENTS * SEGMENT_SIZE]u8 align(4096) = undefined;
var g_segments: [NUM_SEGMENTS]SegmentHeader = undefined;
var g_pages: [TOTAL_PAGES]PageMeta = undefined;
var g_heaps: [NUM_HEAPS]HeapState = undefined;

fn sizeToClass(sz: usize) u8 {
    for (SIZE_CLASSES, 0..) |csz, idx| {
        if (sz <= csz) return @intCast(idx);
    }
    return NUM_SIZE_CLASSES - 1;
}

inline fn pageBase(global_page_idx: usize) usize {
    return global_page_idx * PAGE_SIZE;
}

inline fn blockPtr(global_page_idx: usize, blk_idx: usize, block_size: usize) [*]u8 {
    const off = pageBase(global_page_idx) + PAGE_DATA_OFFSET + blk_idx * block_size;
    return @ptrCast(&g_arena[off]);
}

inline fn readNextSlot(p: [*]const u8) i32 {
    return std.mem.readInt(i32, p[0..4], .little);
}

inline fn writeNextSlot(p: [*]u8, next_idx: i32) void {
    std.mem.writeInt(i32, p[0..4], next_idx, .little);
}

inline fn setLiveBit(pm: *PageMeta, blk: usize, live: bool) void {
    const w = blk >> 6;
    const b: u6 = @intCast(blk & 63);
    const mask = @as(u64, 1) << b;
    if (live) {
        pm.live_bitmap[w] |= mask;
    } else {
        pm.live_bitmap[w] &= ~mask;
    }
}

inline fn getLiveBit(pm: *const PageMeta, blk: usize) bool {
    const w = blk >> 6;
    const b: u6 = @intCast(blk & 63);
    return ((pm.live_bitmap[w] >> b) & 1) != 0;
}

fn resetAllocator() void {
    mi_exn_reset();
    // Bulk-memory zeroing of segment headers & initial page metadata
    @memset(std.mem.asBytes(&g_segments), 0);
    @memset(std.mem.asBytes(&g_pages), 0);
    @memset(std.mem.asBytes(&g_heaps), 0);

    // Seed each 2 MiB segment header
    for (0..NUM_SEGMENTS) |s| {
        g_segments[s] = .{
            .magic = SEGMENT_MAGIC,
            .seg_id = @intCast(s),
            .owner_heap = @intCast(s % NUM_HEAPS),
            .used_pages = 0,
            .next_free_page = 0,
        };
        // Reserve page 0..0 header scratch inside segment arena using bulk-memory fill
        const seg_off = s * SEGMENT_SIZE;
        @memset(g_arena[seg_off .. seg_off + 256], 0xAA);
    }

    for (0..NUM_HEAPS) |h| {
        g_heaps[h].id = @intCast(h);
        for (0..NUM_SIZE_CLASSES) |c| {
            g_heaps[h].direct_page[c] = -1;
        }
    }
}

fn initPage(global_page_idx: usize, heap_id: u8, sc: u8) void {
    const bsz = SIZE_CLASSES[sc];
    const usable = PAGE_SIZE - PAGE_DATA_OFFSET;
    const cap: u16 = @intCast(@min(usable / bsz, 2048));

    const pm = &g_pages[global_page_idx];
    pm.* = .{
        .block_size = bsz,
        .capacity = cap,
        .used = 0,
        .free_head = 0,
        .local_free_head = -1,
        .thread_free_head = -1,
        .free_count = @intCast(cap),
        .owner_heap = heap_id,
        .size_class = sc,
        .in_use = true,
        .seg_id = @intCast(global_page_idx / PAGES_PER_SEG),
        .live_bitmap = @splat(0),
    };

    // Thread intrusive singly-linked free list through 64KB page blocks
    var i: usize = 0;
    while (i < cap) : (i += 1) {
        const ptr = blockPtr(global_page_idx, i, bsz);
        const nxt: i32 = if (i + 1 < cap) @intCast(i + 1) else -1;
        writeNextSlot(ptr, nxt);
    }
}

fn allocFreshPage(heap_id: u8, sc: u8) i32 {
    // Prefer segment owned by heap_id first, then steal from any segment with free 64KB pages
    for (0..NUM_SEGMENTS) |pass| {
        const s = (heap_id + pass) % NUM_SEGMENTS;
        if (g_segments[s].used_pages < PAGES_PER_SEG) {
            const local_p = g_segments[s].used_pages;
            g_segments[s].used_pages += 1;
            const global_p = s * PAGES_PER_SEG + local_p;
            initPage(global_p, heap_id, sc);
            return @intCast(global_p);
        }
    }
    // Reclaim any empty page across segments!
    for (0..TOTAL_PAGES) |p| {
        if (g_pages[p].in_use and g_pages[p].used == 0) {
            initPage(p, heap_id, sc);
            return @intCast(p);
        }
    }
    return -1;
}

fn collectPage(global_page_idx: usize) void {
    const pm = &g_pages[global_page_idx];
    // Drain local_free list into free_head
    while (pm.local_free_head >= 0) {
        const idx: usize = @intCast(pm.local_free_head);
        const p = blockPtr(global_page_idx, idx, pm.block_size);
        pm.local_free_head = readNextSlot(p);
        writeNextSlot(p, pm.free_head);
        pm.free_head = @intCast(idx);
        pm.free_count += 1;
        if (pm.used > 0) pm.used -= 1;
    }
    // Drain cross-thread delayed thread_free list into free_head
    while (pm.thread_free_head >= 0) {
        const idx: usize = @intCast(pm.thread_free_head);
        const p = blockPtr(global_page_idx, idx, pm.block_size);
        pm.thread_free_head = readNextSlot(p);
        writeNextSlot(p, pm.free_head);
        pm.free_head = @intCast(idx);
        pm.free_count += 1;
        if (pm.used > 0) pm.used -= 1;
    }
}

// Encoded handle: (page_idx << 16) | blk_idx, or -1 on OOM
fn miMalloc(heap_id: u8, size: usize) i64 {
    const sc = sizeToClass(size);
    const heap = &g_heaps[heap_id];
    var p_idx = heap.direct_page[sc];

    if (p_idx < 0) {
        p_idx = allocFreshPage(heap_id, sc);
        if (p_idx < 0) return -1;
        heap.direct_page[sc] = p_idx;
    }

    var pm = &g_pages[@intCast(p_idx)];
    // Check via Wasm exception guard whether free_head is available
    if (mi_exn_guard_alloc(heap_id, @intCast(size), pm.free_count) < 0) {
        heap.oom_fallbacks += 1;
        collectPage(@intCast(p_idx));
        if (pm.free_head < 0) {
            // Find another existing page of same size class with free slots or allocate new page
            var found: i32 = -1;
            for (0..TOTAL_PAGES) |cand| {
                if (g_pages[cand].in_use and g_pages[cand].owner_heap == heap_id and g_pages[cand].size_class == sc) {
                    collectPage(cand);
                    if (g_pages[cand].free_head >= 0) {
                        found = @intCast(cand);
                        break;
                    }
                }
            }
            if (found < 0) {
                found = allocFreshPage(heap_id, sc);
            }
            if (found < 0) return -1;
            p_idx = found;
            heap.direct_page[sc] = p_idx;
            pm = &g_pages[@intCast(p_idx)];
        }
    }

    const blk = pm.free_head;
    if (blk < 0) return -1;
    const b_usize: usize = @intCast(blk);
    const ptr = blockPtr(@intCast(p_idx), b_usize, pm.block_size);
    pm.free_head = readNextSlot(ptr);
    pm.free_count -= 1;
    pm.used += 1;
    setLiveBit(pm, b_usize, true);
    heap.allocs += 1;

    // Bulk-memory zero/tag initialize user payload
    @memset(ptr[0..pm.block_size], @intCast((heap_id * 37 + sc * 13 + 5) & 0xff));

    return (@as(i64, p_idx) << 16) | @as(i64, blk);
}

fn miFree(caller_heap: u8, handle: i64, magic_override: i64) void {
    if (handle < 0) return;
    const p_idx: usize = @intCast((handle >> 16) & 0xffff);
    const blk_idx: usize = @intCast(handle & 0xffff);
    if (p_idx >= TOTAL_PAGES) return;

    const pm = &g_pages[p_idx];
    if (blk_idx >= pm.capacity) return;

    const seg_magic = if (magic_override != 0) magic_override else g_segments[pm.seg_id].magic;
    const is_live: i32 = if (getLiveBit(pm, blk_idx)) 1 else 0;
    if (mi_exn_guard_free(seg_magic, SEGMENT_MAGIC, is_live, caller_heap, @intCast(blk_idx)) < 0) {
        return;
    }

    setLiveBit(pm, blk_idx, false);
    const ptr = blockPtr(p_idx, blk_idx, pm.block_size);
    g_heaps[caller_heap].frees += 1;

    if (caller_heap == pm.owner_heap) {
        writeNextSlot(ptr, pm.local_free_head);
        pm.local_free_head = @intCast(blk_idx);
    } else {
        // Cross-thread delayed free!
        writeNextSlot(ptr, pm.thread_free_head);
        pm.thread_free_head = @intCast(blk_idx);
        g_heaps[caller_heap].delayed_frees += 1;
    }
}

fn miReallocCopy(heap_id: u8, old_handle: i64, new_size: usize) i64 {
    const new_handle = miMalloc(heap_id, new_size);
    if (new_handle < 0 or old_handle < 0) return new_handle;
    const op: usize = @intCast((old_handle >> 16) & 0xffff);
    const ob: usize = @intCast(old_handle & 0xffff);
    const np: usize = @intCast((new_handle >> 16) & 0xffff);
    const nb: usize = @intCast(new_handle & 0xffff);
    const copy_len = @min(g_pages[op].block_size, g_pages[np].block_size);
    const src = blockPtr(op, ob, g_pages[op].block_size);
    const dst = blockPtr(np, nb, g_pages[np].block_size);
    // Bulk-memory copy!
    @memcpy(dst[0..copy_len], src[0..copy_len]);
    miFree(heap_id, old_handle, 0);
    return new_handle;
}

export fn benchmark() u64 {
    resetAllocator();

    var prng = std.Random.DefaultPrng.init(0x9e3779b97f4a7c15);
    const rng = prng.random();

    const RING_CAP: usize = 256;
    var ring: [RING_CAP]i64 = @splat(-1);
    var owner_ring: [RING_CAP]u8 = @splat(0);
    var payload_acc: u64 = 0x517cc1b727220a95;

    // Phase 1 & 2: High-churn small/medium allocations & cross-thread delayed frees
    var step: usize = 0;
    while (step < 4800) : (step += 1) {
        const slot = step % RING_CAP;
        const h: u8 = @intCast(step % NUM_HEAPS);
        if (ring[slot] >= 0) {
            // 75% cross-thread free, 25% realloc-copy
            const free_heap: u8 = @intCast((owner_ring[slot] + (step % 3) + 1) % NUM_HEAPS);
            if ((step & 3) == 0) {
                const new_sz = SIZE_CLASSES[(step >> 2) % NUM_SIZE_CLASSES];
                ring[slot] = miReallocCopy(h, ring[slot], new_sz);
                owner_ring[slot] = h;
            } else {
                miFree(free_heap, ring[slot], 0);
                ring[slot] = -1;
            }
        }
        const req_sc = (rng.int(u8)) % NUM_SIZE_CLASSES;
        const sz = SIZE_CLASSES[req_sc] - 4;
        const handle = miMalloc(h, sz);
        ring[slot] = handle;
        owner_ring[slot] = h;
        if (handle >= 0) {
            const p_idx: usize = @intCast((handle >> 16) & 0xffff);
            const b_idx: usize = @intCast(handle & 0xffff);
            const ptr = blockPtr(p_idx, b_idx, g_pages[p_idx].block_size);
            // Stamp deterministic payload and hash sample
            std.mem.writeInt(u64, ptr[0..8], @as(u64, step) ^ @as(u64, @intCast(handle)), .little);
            payload_acc = std.hash.Wyhash.hash(payload_acc, ptr[0..16]);
        }
    }

    // Phase 3: Deliberate double-free & bad-magic probes caught by Wasm exceptions
    for (0..8) |k| {
        const slot = k * 7;
        if (ring[slot] >= 0) {
            const hnd = ring[slot];
            miFree(0, hnd, 0);
            miFree(0, hnd, 0); // deliberate double-free -> $exn_double_free
            miFree(1, hnd, 0xdeadbeef); // deliberate bad magic -> $exn_bad_magic
            ring[slot] = -1;
        }
    }

    // Drain remaining live allocations across all heaps and collect all pages
    for (0..RING_CAP) |i| {
        if (ring[i] >= 0) {
            miFree(@intCast((i + 1) % NUM_HEAPS), ring[i], 0);
            ring[i] = -1;
        }
    }
    for (0..TOTAL_PAGES) |p| {
        if (g_pages[p].in_use) {
            collectPage(p);
        }
    }

    // Combine allocator telemetry + Wyhash payload digest + Wasm exception stats
    var summary: [16]u64 = undefined;
    for (0..NUM_HEAPS) |h| {
        summary[h * 3 + 0] = g_heaps[h].allocs;
        summary[h * 3 + 1] = g_heaps[h].frees;
        summary[h * 3 + 2] = g_heaps[h].delayed_frees ^ (g_heaps[h].oom_fallbacks << 16);
    }
    summary[12] = @bitCast(mi_exn_get_stat(0));
    summary[13] = @bitCast(mi_exn_get_stat(1));
    summary[14] = @bitCast(mi_exn_get_stat(2));
    summary[15] = @bitCast(mi_exn_get_stat(3));

    return std.hash.Wyhash.hash(payload_acc, std.mem.asBytes(&summary));
}
