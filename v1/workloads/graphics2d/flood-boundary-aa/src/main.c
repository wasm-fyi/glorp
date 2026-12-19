#include "geom.h"
#include "rgss.h"
#include "glorp_shim.h"

static double fabs_d(double v) { return v < 0.0 ? -v : v; }

static int verify_golden_rgss(RgssCanvas *canvas, PolygonPath *path, uint64_t *checksum) {
    // 1. Exact axis-aligned rectangle [10, 10] x [50, 40] -> area = 1200.0
    rgss_clear(canvas, 0xFF000000u);
    path_reset(path);
    path_add_rect(path, 10.0, 10.0, 40.0, 30.0);
    double exact_area = fabs_d(path_signed_area(path));
    uint64_t mh1 = rgss_rasterize_path(canvas, path, FILL_NON_ZERO, 0xFFFFFFFFu);
    double cov_area = rgss_total_coverage_pixels(canvas);
    if (fabs_d(exact_area - 1200.0) > 1e-9 || fabs_d(cov_area - 1200.0) > 1e-6) {
        return 0;
    }
    *checksum = glorp_fnv1a64_u64(*checksum, mh1);

    // 2. Annulus (outer CCW + inner CW hole) -> exact difference area
    rgss_clear(canvas, 0xFF000000u);
    path_reset(path);
    path_add_ngon(path, 96.0, 96.0, 56.0, 24, 0.25, 1);
    path_add_ngon(path, 96.0, 96.0, 28.0, 24, 0.1, 0);
    double ring_area = fabs_d(path_signed_area(path));
    uint64_t mh2 = rgss_rasterize_path(canvas, path, FILL_NON_ZERO, 0xFFE08020u);
    double ring_cov = rgss_total_coverage_pixels(canvas);
    if (fabs_d(ring_cov - ring_area) > 2.0) {
        return 0;
    }
    *checksum = glorp_fnv1a64_u64(*checksum, mh2);
    *checksum = glorp_fnv1a64_u64(*checksum, (uint64_t)(ring_cov * 16.0));
    return 1;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t checksum = glorp_fnv1a64_init();
    RgssCanvas *canvas = rgss_create(192, 192);
    PolygonPath *path = path_create(512, 16);

    if (!verify_golden_rgss(canvas, path, &checksum)) {
        return 0xDEAD0001ULL;
    }

    uint64_t rng = 0x55aa33cc11ee7799ULL;

    for (uint32_t scene = 0; scene < 6; scene++) {
        rgss_clear(canvas, 0xFF10141Cu);

        // Layer 1: Gear with center cutout (Even-Odd fill)
        path_reset(path);
        double rot = (double)(glorp_splitmix64(&rng) % 628) * 0.01;
        path_add_gear(path, 96.0, 96.0, 58.0, 74.0, 12 + (scene % 5), rot);
        path_add_ngon(path, 96.0, 96.0, 26.0, 16, -rot, 1);
        uint64_t h1 = rgss_rasterize_path(canvas, path, FILL_EVEN_ODD, 0xEE3B82F6u);
        checksum = glorp_fnv1a64_u64(checksum, h1);

        // Layer 2: Multi-point translucent star (Non-Zero winding)
        path_reset(path);
        double sx = 72.0 + (double)(glorp_splitmix64(&rng) % 48);
        double sy = 72.0 + (double)(glorp_splitmix64(&rng) % 48);
        path_add_star(path, sx, sy, 54.0, 21.0, 7 + (scene & 3), rot * 1.5);
        uint64_t h2 = rgss_rasterize_path(canvas, path, FILL_NON_ZERO, 0xB8F59E0Bu);
        checksum = glorp_fnv1a64_u64(checksum, h2);

        // Layer 3: Fine rotated polygons testing sub-pixel RGSS edge AA
        for (uint32_t k = 0; k < 4; k++) {
            path_reset(path);
            double px = 32.0 + (double)(glorp_splitmix64(&rng) % 128);
            double py = 32.0 + (double)(glorp_splitmix64(&rng) % 128);
            double r = 14.0 + (double)(glorp_splitmix64(&rng) % 20);
            double ang = (double)(glorp_splitmix64(&rng) % 314) * 0.01;
            path_add_ngon(path, px, py, r, 3 + (k % 4), ang, 1);
            uint32_t col = (uint32_t)(glorp_splitmix64(&rng) & 0x00FFFFFFu) | 0xA0000000u;
            uint64_t h3 = rgss_rasterize_path(canvas, path, FILL_NON_ZERO, col);
            checksum = glorp_fnv1a64_u64(checksum, h3);
        }

        // Hash final composited framebuffer
        size_t npix = (size_t)canvas->width * canvas->height;
        for (size_t p = 0; p < npix; p += 4) {
            uint64_t w = ((uint64_t)canvas->rgba[p] << 32) ^ (uint64_t)canvas->rgba[p + 1] ^
                         ((uint64_t)canvas->rgba[p + 2] << 16) ^ (uint64_t)canvas->rgba[p + 3];
            checksum = glorp_fnv1a64_u64(checksum, w);
        }
    }

    return checksum;
}
