#ifndef SVT_H
#define SVT_H

#include <stdint.h>
#include <stddef.h>
#include "glorp_shim.h"

#define SVT_PAGE_DIM   128u
#define SVT_PAGE_BYTES (SVT_PAGE_DIM * SVT_PAGE_DIM * 4u) /* 65536 bytes */
#define SVT_NUM_UDIMS  4u
#define SVT_MAX_MIPS   3u   /* Mip 0: 4x4 pages (512x512), Mip 1: 2x2, Mip 2: 1x1 */
#define SVT_PAGES_PER_UDIM 21u /* 16 + 4 + 1 */
#define SVT_TOTAL_VPAGES (SVT_NUM_UDIMS * SVT_PAGES_PER_UDIM) /* 84 virtual pages */
#define SVT_PHYS_SLOTS 24u  /* 24 physical slots in $phys_cache (forces real evictions!) */

/* WAT multi-memory & relaxed-SIMD imports */
void svt_mem_reset(void);
void svt_upload_page(int32_t slot, const void *src_ptr);
void svt_indir_write(int32_t idx, int32_t val);
int32_t svt_indir_read(int32_t idx);
int32_t svt_sample_bilinear(int32_t slot, int32_t ix, int32_t iy, float fx, float fy);

typedef struct {
    uint8_t *lz4_data;
    int32_t  lz4_bytes;
    uint64_t raw_xxh64;
    uint8_t  udim;
    uint8_t  mip;
    uint8_t  px;
    uint8_t  py;
} VirtualPageEntry;

typedef struct {
    VirtualPageEntry pages[SVT_TOTAL_VPAGES];
    uint64_t total_raw_bytes;
    uint64_t total_compressed_bytes;
} VirtualBackingStore;

typedef struct {
    int32_t  vpage_id;   /* -1 if empty */
    uint32_t last_used_tick;
    uint64_t hit_count;
} PhysSlotMeta;

typedef struct {
    PhysSlotMeta slots[SVT_PHYS_SLOTS];
    uint32_t tick;
    uint64_t cache_hits;
    uint64_t cache_misses;
    uint64_t evictions;
    uint64_t lz4_bytes_streamed;
    uint64_t indir_updates;
} PageCacheManager;

uint32_t svt_vpage_index(uint32_t udim, uint32_t mip, uint32_t px, uint32_t py);
void svt_build_backing_store(VirtualBackingStore *store);

void svt_cache_init(PageCacheManager *mgr);
int32_t svt_cache_stream_page(PageCacheManager *mgr, const VirtualBackingStore *store,
                              uint32_t vpage_id, uint8_t *decompress_scratch);
void svt_rebuild_indirection(PageCacheManager *mgr);
uint32_t svt_lookup_indirection(uint32_t udim, uint32_t mip, uint32_t px, uint32_t py);

uint64_t svt_run_streaming_frames(PageCacheManager *mgr, const VirtualBackingStore *store);

#endif
