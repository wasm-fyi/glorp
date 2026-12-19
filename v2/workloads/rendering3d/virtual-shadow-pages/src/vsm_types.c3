module vsm_types;

const int NUM_CLIPMAPS = 4;
const int GRID_DIM = 32;
const int GRID_MASK = 31;
const int PAGES_PER_LEVEL = GRID_DIM * GRID_DIM;       // 1024
const int TOTAL_VIRT_PAGES = NUM_CLIPMAPS * PAGES_PER_LEVEL; // 4096 (4K virtual page directory)
const int PHYS_POOL_SIZE = 384;
const int TILE_RES = 8;                                // 8x8 representative depth tile per physical page
const int TILE_TEXELS = TILE_RES * TILE_RES;           // 64
const int MAX_CASTERS = 192;
const int MAX_RENDER_BUDGET = 64;

const ushort FLAG_NONE             = 0;
const ushort FLAG_ALLOCATED        = 1 << 0;
const ushort FLAG_REQUESTED        = 1 << 1;
const ushort FLAG_DIRTY_STATIC     = 1 << 2;
const ushort FLAG_DIRTY_DYNAMIC    = 1 << 3;
const ushort FLAG_RESIDENT_STATIC  = 1 << 4;
const ushort FLAG_RESIDENT_DYNAMIC = 1 << 5;

struct PageEntry {
    short phys_id;
    ushort flags;
    uint last_used_frame;
}

struct PhysPageMeta {
    short virt_index;   // 0..4095 or -1 if free
    ushort in_use;
    uint last_used_frame;
    uint content_hash;
}

struct ClipmapLevel {
    int level;
    int origin_px;      // Snapped page-space origin X
    int origin_py;      // Snapped page-space origin Y
    float world_extent; // Half-width in world units
    float page_world_size;
    float texel_world_size;
}

struct ShadowCaster {
    float cx;
    float cy;
    float cz;
    float hx;
    float hy;
    float hz;
    float vx;
    float vy;
    float vz;
    float prev_min_x;
    float prev_min_y;
    float prev_max_x;
    float prev_max_y;
    float curr_min_x;
    float curr_min_y;
    float curr_max_x;
    float curr_max_y;
    int is_dynamic;
    int moved;
    int active;
}

struct VsmStats {
    ulong cache_hits;
    ulong cache_misses;
    ulong pages_allocated;
    ulong pages_evicted;
    ulong pages_scrolled_invalidated;
    ulong dynamic_invalidations;
    ulong static_invalidations;
    ulong pages_rendered;
}

struct VsmWorkspace {
    PageEntry[TOTAL_VIRT_PAGES] page_dir;
    PhysPageMeta[PHYS_POOL_SIZE] phys_meta;
    short[PHYS_POOL_SIZE] free_stack;
    int free_top;
    int clock_hand;
    uint frame_idx;

    ClipmapLevel[NUM_CLIPMAPS] levels;
    ShadowCaster[MAX_CASTERS] casters;
    int num_casters;

    // 4K page-directory bitmasks (64 words of 64 bits = 4096 bits)
    ulong[64] requested_bits;
    ulong[64] dirty_bits;

    // Physical page depth storage (384 * 64 floats)
    float[PHYS_POOL_SIZE * TILE_TEXELS] phys_depth;

    VsmStats stats;
}

fn int virt_index(int level, int vx, int vy) @inline {
    return level * PAGES_PER_LEVEL + (vy & GRID_MASK) * GRID_DIM + (vx & GRID_MASK);
}

fn int world_to_toroidal_page(int page_coord) @inline {
    return page_coord & GRID_MASK;
}
