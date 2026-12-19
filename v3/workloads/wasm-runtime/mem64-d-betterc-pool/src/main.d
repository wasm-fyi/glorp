module main;

import types;
import slab_pool;
import interval_tree;

extern (C) nothrow @nogc ulong benchmark() {
    glorp_heap_reset();

    ulong digest = 0xcbf29ce484222325UL;
    PoolStats stats;
    SlabPool pool;
    pool.init(&stats);

    // 512 GiB simulated 64-bit virtual address space starting at 4 GiB boundary
    enum ulong VA_BASE = 0x0000_0001_0000_0000UL;
    enum ulong VA_SIZE = 0x0000_0080_0000_0000UL;

    VirtualSpanManager vm;
    vm.init(&pool, VA_BASE, VA_SIZE);

    ulong rng = 0x517cc1b727220a95UL;

    for (uint round = 0; round < 3; round++) {
        // Phase 1: Map 600 multi-megabyte/gigabyte virtual spans
        for (uint i = 0; i < 600; i++) {
            ulong r = splitmix64(rng);
            ulong pages = 1UL + (r & 0x3fffUL); // 4 MiB .. 64 GiB spans
            ulong sz = pages * 65536UL;
            ulong alignMask = ((r >> 16) & 1UL) != 0 ? 0xfffffUL : 0xffffUL;
            IntervalNode* n = vm.mapSpan(sz, alignMask, round);
            if (n !is null) {
                digest = mix64(digest, n.start ^ n.end);
            }
        }

        // Verify full RB-tree + maxEnd augmentation invariants
        ulong treeH = 0x9e3779b97f4a7c15UL;
        int bh = vm.allocTree.verify(treeH);
        if (bh <= 0) return 0xDEAD_0001_0000_0000UL | cast(ulong)(-bh);
        digest = mix64(digest, treeH);
        digest = mix64(digest, cast(ulong) bh);

        // Phase 2: Range-overlap & point-stabbing queries across 64-bit virtual window
        for (uint q = 0; q < 120; q++) {
            ulong r = splitmix64(rng);
            ulong lo = VA_BASE + (r % (VA_SIZE / 2));
            ulong hi = lo + 0x0000_0004_0000_0000UL;
            ulong qh = 0xcbf29ce484222325UL;
            ulong cnt = vm.allocTree.queryOverlaps(vm.allocTree.root, lo, hi, qh);
            digest = mix64(digest, cnt);
            digest = mix64(digest, qh);
        }

        // Phase 3: Unmap half of active spans (triggers RB delete fixups + free-span coalescing)
        size_t keep = 0;
        for (size_t i = 0; i < vm.handleCount; i++) {
            IntervalNode* h = vm.activeHandles[i];
            if ((i & 1) == 0) {
                vm.unmapNode(h);
            } else {
                vm.activeHandles[keep++] = h;
            }
        }
        vm.handleCount = keep;

        ulong postTreeH = 0x517cc1b727220a95UL;
        int postBh = vm.allocTree.verify(postTreeH);
        if (postBh <= 0) return 0xDEAD_0002_0000_0000UL | cast(ulong)(-postBh);
        digest = mix64(digest, postTreeH);

        // Phase 4: Mixed slab-class allocation churn exercising all 8 wasm64 slab classes
        void*[64] tempPtrs;
        int[64] tempCls;
        for (size_t i = 0; i < 64; i++) {
            size_t sz = 24 + ((i * 61) & 2047);
            tempPtrs[i] = pool.allocBytes(sz, tempCls[i]);
            if (tempPtrs[i] !is null) {
                ulong* p64 = cast(ulong*) tempPtrs[i];
                *p64 = 0xCAFE_BABE_0000_0000UL | cast(ulong) i;
                digest = mix64(digest, cast(ulong) p64);
            }
        }
        for (size_t i = 0; i < 64; i++) {
            pool.freeClass(tempPtrs[i], tempCls[i]);
        }
    }

    // Drain all remaining spans and verify zero leaked interval tree nodes
    for (size_t i = 0; i < vm.handleCount; i++) {
        vm.unmapNode(vm.activeHandles[i]);
    }
    vm.handleCount = 0;

    ulong emptyH = 0;
    if (vm.allocTree.verify(emptyH) != 0 || vm.allocTree.count != 0) {
        return 0xDEAD_0003_0000_0000UL;
    }

    digest = mix64(digest, pool.digest());
    digest = mix64(digest, stats.slabAllocs);
    digest = mix64(digest, stats.slabFrees);
    digest = mix64(digest, stats.rotations);
    digest = mix64(digest, stats.overlapsFound);
    digest = mix64(digest, stats.splits);
    digest = mix64(digest, stats.coalesces);
    digest = mix64(digest, stats.peakBytes);
    digest = mix64(digest, stats.liveBytes);

    return digest;
}
