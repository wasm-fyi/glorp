#include "sgm_types.hpp"
#include "stereo_scene.hpp"
#include "census.hpp"
#include "sgm_aggregate.hpp"
#include "disparity_post.hpp"

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }
void operator delete(void *p, size_t) noexcept { glorp_free(p); }

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t hash = glorp_fnv1a64_init();
    const sgm::SgmConfig cfg{};

    constexpr size_t N_PIX = static_cast<size_t>(sgm::IMG_W) * sgm::IMG_H;
    constexpr size_t N_VOL = N_PIX * sgm::MAX_DISP;

    // Reusable working buffers across both stereo scenes
    sgm::ArenaBuffer<uint32_t> census_l(N_PIX);
    sgm::ArenaBuffer<uint32_t> census_r(N_PIX);
    sgm::ArenaBuffer<uint8_t> grad_l(N_PIX);
    sgm::ArenaBuffer<uint8_t> grad_r(N_PIX);
    sgm::ArenaBuffer<uint8_t> cost_vol(N_VOL);
    sgm::ArenaBuffer<uint16_t> agg_vol(N_VOL);
    sgm::ArenaBuffer<int16_t> disp_q4(N_PIX);

    for (int scene_id = 0; scene_id < 2; ++scene_id) {
        sgm::StereoPair pair{};
        sgm::synthesize_stereo_scene(scene_id, pair);

        // 1. 5x5 Census Transform + horizontal Sobel gradients
        sgm::compute_census_5x5(pair.left, census_l.data());
        sgm::compute_census_5x5(pair.right, census_r.data());
        sgm::compute_sobel_x(pair.left, grad_l.data());
        sgm::compute_sobel_x(pair.right, grad_r.data());

        // 2. SIMD128 Census Hamming cost volume (W x H x D)
        sgm::build_census_cost_volume(
            census_l.data(), census_r.data(),
            grad_l.data(), grad_r.data(),
            cfg.grad_weight, cost_vol.data());

        // 3. Hirschmuller 8-path Semi-Global Matching DP aggregation (SIMD128 u16x8)
        sgm::aggregate_sgm_8path(pair.left, cost_vol.data(), cfg, agg_vol.data());

        // 4. WTA, uniqueness, quadratic sub-pixel refinement, LRC, speckle filter, 3x3 median, hole fill
        sgm::SgmMetrics m{};
        sgm::extract_and_refine_disparity(agg_vol.data(), pair, cfg, disp_q4.data(), m);

        // Fold sub-pixel disparity map and SGM quality metrics into checksum
        hash = glorp_fnv1a64_bytes(hash, disp_q4.data(), N_PIX * sizeof(int16_t));
        hash = glorp_fnv1a64_u64(hash, m.valid_before_fill);
        hash = glorp_fnv1a64_u64(hash, m.speckles_removed);
        hash = glorp_fnv1a64_u64(hash, m.holes_filled);
        hash = glorp_fnv1a64_u64(hash, m.bad1_count);
        hash = glorp_fnv1a64_u64(hash, m.bad2_count);
        hash = glorp_fnv1a64_u64(hash, m.mae_q12);

        glorp_free(pair.left);
        glorp_free(pair.right);
        glorp_free(pair.gt_disp);
        glorp_free(pair.gt_occ);
    }

    return hash;
}
