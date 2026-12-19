#include "svt.h"

uint64_t benchmark(void) {
    glorp_heap_reset();

    VirtualBackingStore *store = (VirtualBackingStore *)glorp_malloc(sizeof(VirtualBackingStore));
    svt_build_backing_store(store);

    PageCacheManager mgr;
    svt_cache_init(&mgr);

    uint64_t frame_digest = svt_run_streaming_frames(&mgr, store);

    uint64_t h = glorp_fnv1a64_init();
    h = glorp_fnv1a64_u64(h, store->total_raw_bytes);
    h = glorp_fnv1a64_u64(h, store->total_compressed_bytes);
    h = glorp_fnv1a64_u64(h, mgr.cache_hits);
    h = glorp_fnv1a64_u64(h, mgr.cache_misses);
    h = glorp_fnv1a64_u64(h, mgr.evictions);
    h = glorp_fnv1a64_u64(h, mgr.lz4_bytes_streamed);
    h = glorp_fnv1a64_u64(h, mgr.indir_updates);
    h = glorp_fnv1a64_u64(h, frame_digest);
    return h;
}
