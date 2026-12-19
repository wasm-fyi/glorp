#include "graphite.hpp"
#include <math.h>
#include <string.h>

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wunused-function"
#define STB_RECT_PACK_IMPLEMENTATION
#define STBRP_STATIC
#define STBRP_ASSERT(x) ((void)0)
#include "stb_rect_pack.h"
#pragma clang diagnostic pop

#include "xxhash.h"

namespace graphite {

void PathAtlasCache::init() {
    memset(entries, 0, sizeof(entries));
    stats = {};

    stbrp_context *mc = (stbrp_context *)glorp_malloc(sizeof(stbrp_context));
    stbrp_node *mn = (stbrp_node *)glorp_malloc(sizeof(stbrp_node) * MASK_ATLAS_W);
    stbrp_init_target(mc, MASK_ATLAS_W, MASK_ATLAS_H, mn, MASK_ATLAS_W);
    stbrp_setup_heuristic(mc, STBRP_HEURISTIC_Skyline_BL_sortHeight);
    mask_packer = mc;
    mask_nodes = mn;

    stbrp_context *sc = (stbrp_context *)glorp_malloc(sizeof(stbrp_context));
    stbrp_node *sn = (stbrp_node *)glorp_malloc(sizeof(stbrp_node) * SDF_ATLAS_W);
    stbrp_init_target(sc, SDF_ATLAS_W, SDF_ATLAS_H, sn, SDF_ATLAS_W);
    stbrp_setup_heuristic(sc, STBRP_HEURISTIC_Skyline_BF_sortHeight);
    sdf_packer = sc;
    sdf_nodes = sn;
}

/// Computes a translation-invariant (modulo subpixel fractional phase) Skia-Graphite
/// path atlas cache key using real `XXH64` over path verbs, points, linear 2x2 matrix,
/// subpixel fractional translation phase, fill rule, and dash period.
uint64_t PathAtlasCache::compute_path_key(const VectorPath &path, const Affine2D &ctm,
                                          AtlasKind kind, int w, int h,
                                          float dash_period) const {
    struct KeyHeader {
        uint32_t kind_rule;
        int32_t w, h;
        int32_t m00, m01, m10, m11;
        int32_t sub_tx, sub_ty;
        int32_t dash_q8;
        uint16_t verbs, pts;
    } hdr;

    float frac_x = ctm.tx - floorf(ctm.tx);
    float frac_y = ctm.ty - floorf(ctm.ty);
    hdr.kind_rule = ((uint32_t)kind << 8) | (uint32_t)path.even_odd;
    hdr.w = w;
    hdr.h = h;
    hdr.m00 = (int32_t)(ctm.m00 * 1024.0f + 0.5f);
    hdr.m01 = (int32_t)(ctm.m01 * 1024.0f + 0.5f);
    hdr.m10 = (int32_t)(ctm.m10 * 1024.0f + 0.5f);
    hdr.m11 = (int32_t)(ctm.m11 * 1024.0f + 0.5f);
    // Quantize subpixel offset to quarter-pixel bins for realistic cache sharing
    hdr.sub_tx = (int32_t)(frac_x * 4.0f);
    hdr.sub_ty = (int32_t)(frac_y * 4.0f);
    hdr.dash_q8 = (int32_t)(dash_period * 256.0f + 0.5f);
    hdr.verbs = path.verb_count;
    hdr.pts = path.pt_count;

    uint64_t h0 = XXH64(&hdr, sizeof(hdr), 0x6772617068697465ULL);
    uint64_t h1 = XXH64(path.verbs, path.verb_count * sizeof(PathVerb), h0);
    uint64_t h2 = XXH64(path.pts, path.pt_count * sizeof(Vec2), h1);
    return h2 == 0 ? 1ULL : h2;
}

static int find_slot(const AtlasEntry *entries, uint64_t key, AtlasKind kind) {
    uint32_t mask = MAX_ATLAS_ENTRIES - 1;
    uint32_t idx = (uint32_t)(key ^ (key >> 32)) & mask;
    for (uint32_t probe = 0; probe < MAX_ATLAS_ENTRIES; ++probe) {
        uint32_t slot = (idx + probe) & mask;
        if (!entries[slot].occupied) return -(int)slot - 1;
        if (entries[slot].key == key && entries[slot].kind == kind) return (int)slot;
    }
    return -1;
}

int PathAtlasCache::acquire_mask(const VectorPath &path, const Affine2D &ctm,
                                 const FlatPath &fp, int origin_x, int origin_y,
                                 int w, int h) {
    if (w <= 0 || h <= 0 || w > 256 || h > 256) return -1;
    uint64_t key = compute_path_key(path, ctm, AtlasKind::MaskR8, w, h, 0.0f);
    int found = find_slot(entries, key, AtlasKind::MaskR8);
    if (found >= 0) {
        stats.mask_hits++;
        return found;
    }

    int slot = -found - 1;
    if (slot < 0 || slot >= MAX_ATLAS_ENTRIES) return -1;

    // Pack rectangle into dedicated Memory 1 ($atlas_mask) using stb_rect_pack Skyline BL
    stbrp_rect rect = {};
    rect.id = slot;
    rect.w = (stbrp_coord)(w + 2);
    rect.h = (stbrp_coord)(h + 2);
    stbrp_pack_rects((stbrp_context *)mask_packer, &rect, 1);
    if (!rect.was_packed) return -1;

    // Rasterize analytic R8 coverage mask into temporary Memory 0 staging buffer
    uint8_t *staging = (uint8_t *)glorp_malloc((size_t)w * (size_t)h);
    if (!staging) return -1;
    rasterize_analytic_mask(fp, origin_x, origin_y, w, h, path.even_odd != 0, staging);

    // Upload scanlines into non-exported Wasm 3.0 Memory 1 ($atlas_mask)
    int ax = rect.x + 1;
    int ay = rect.y + 1;
    for (int row = 0; row < h; ++row) {
        mask_atlas_upload_row(ax, ay + row, staging + row * w, w);
    }
    glorp_free(staging);

    entries[slot] = {key, AtlasKind::MaskR8, (uint16_t)ax, (uint16_t)ay,
                     (uint16_t)w, (uint16_t)h, 1};
    stats.mask_misses++;
    stats.packed_mask_area += (uint32_t)(w * h);
    return slot;
}

int PathAtlasCache::acquire_sdf(const VectorPath &path, const Affine2D &ctm,
                                const FlatPath &fp, int origin_x, int origin_y,
                                int w, int h, float dash_period) {
    if (w <= 0 || h <= 0 || w > 192 || h > 192) return -1;
    uint64_t key = compute_path_key(path, ctm, AtlasKind::SdfQ88, w, h, dash_period);
    int found = find_slot(entries, key, AtlasKind::SdfQ88);
    if (found >= 0) {
        stats.sdf_hits++;
        return found;
    }

    int slot = -found - 1;
    if (slot < 0 || slot >= MAX_ATLAS_ENTRIES) return -1;

    // Pack SDF rect into dedicated Memory 2 ($atlas_sdf) using stb_rect_pack
    stbrp_rect rect = {};
    rect.id = slot;
    rect.w = (stbrp_coord)(w + 2);
    rect.h = (stbrp_coord)(h + 2);
    stbrp_pack_rects((stbrp_context *)sdf_packer, &rect, 1);
    if (!rect.was_packed) return -1;

    int16_t *staging = (int16_t *)glorp_malloc((size_t)w * (size_t)h * sizeof(int16_t));
    if (!staging) return -1;
    generate_analytic_sdf_simd(fp, origin_x, origin_y, w, h, dash_period, staging);

    int ax = rect.x + 1;
    int ay = rect.y + 1;
    for (int row = 0; row < h; ++row) {
        sdf_atlas_upload_row(ax, ay + row, staging + row * w, w);
    }
    glorp_free(staging);

    entries[slot] = {key, AtlasKind::SdfQ88, (uint16_t)ax, (uint16_t)ay,
                     (uint16_t)w, (uint16_t)h, 1};
    stats.sdf_misses++;
    stats.packed_sdf_area += (uint32_t)(w * h);
    return slot;
}

} // namespace graphite
