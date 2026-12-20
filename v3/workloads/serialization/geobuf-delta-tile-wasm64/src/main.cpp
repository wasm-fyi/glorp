#include "glorp_shim.h"
#include "quantizer.hpp"
#include "mvt.hpp"
#include "xxhash.h"
#include <stdio.h>
#include <string.h>

void* operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void* p) noexcept { glorp_free(p); }

static bool verify_mvt_spec_vectors() {
    // MVT v2.1 Spec Section 4.3.5.2 Polygon with exterior ring and hole ring.
    // Exterior: (3,6) -> (8,12) -> (20,34) -> ClosePath
    // Interior: (20,30) -> (22,30) -> (22,32) -> (20,32) -> ClosePath (reversed to CCW)
    mvt::Point2i ext_ring[3] = {{3, 6}, {8, 12}, {20, 34}};
    mvt::Point2i int_ring[4] = {{20, 30}, {22, 30}, {22, 32}, {20, 32}};
    mvt::enforce_ring_winding(ext_ring, 3, true);
    mvt::enforce_ring_winding(int_ring, 4, false);

    const mvt::Point2i* rings[2] = {ext_ring, int_ring};
    const size_t counts[2] = {3, 4};
    uint32_t cmds[32];
    size_t n = mvt::encode_polygon_commands(rings, counts, 2, cmds, 32);
    // Expected MoveTo(1)=9, (3,6)->(6,12), LineTo(2)=18, (5,6)->(10,12), (12,22)->(24,44), ClosePath=15
    if (n < 16) return false;
    if (cmds[0] != 9u || cmds[1] != 6u || cmds[2] != 12u || cmds[3] != 18u ||
        cmds[4] != 10u || cmds[5] != 12u || cmds[6] != 24u || cmds[7] != 44u ||
        cmds[8] != 15u) {
        return false;
    }
    return true;
}

typedef uint64_t (*TilePassFn)(uint32_t tile_idx, uint8_t* tile_buf, size_t cap);

static size_t append_str(char* dst, size_t pos, size_t cap, const char* s) {
    while (*s && pos + 1 < cap) {
        dst[pos++] = *s++;
    }
    dst[pos] = '\0';
    return pos;
}

static size_t append_u32(char* dst, size_t pos, size_t cap, uint32_t v) {
    char tmp[16];
    size_t n = 0;
    if (v == 0) tmp[n++] = '0';
    while (v > 0) {
        tmp[n++] = static_cast<char>('0' + (v % 10u));
        v /= 10u;
    }
    while (n > 0 && pos + 1 < cap) {
        dst[pos++] = tmp[--n];
    }
    dst[pos] = '\0';
    return pos;
}

static size_t append_f4(char* dst, size_t pos, size_t cap, float val) {
    if (val < 0.0f) val = 0.0f;
    if (val > 1.0f) val = 1.0f;
    uint32_t scaled = static_cast<uint32_t>(val * 10000.0f + 0.5f);
    uint32_t whole = scaled / 10000u;
    uint32_t frac = scaled % 10000u;
    pos = append_u32(dst, pos, cap, whole);
    if (pos + 1 < cap) dst[pos++] = '.';
    uint32_t div = 1000u;
    for (int i = 0; i < 4 && pos + 1 < cap; i++) {
        dst[pos++] = static_cast<char>('0' + ((frac / div) % 10u));
        div /= 10u;
    }
    dst[pos] = '\0';
    return pos;
}

static uint64_t build_urban_parcels_tile(uint32_t tile_idx, uint8_t* tile_buf, size_t cap) {
    char* geojson = static_cast<char*>(glorp_malloc(131072));
    if (!geojson) return 0xDEAD0001ULL;
    size_t p = 0;
    const size_t gcap = 131072;
    p = append_str(geojson, p, gcap, "{\"type\":\"FeatureCollection\",\"features\":[");

    static const char* zones[4] = {"residential", "commercial", "industrial", "parkland"};
    static const char* surfaces[3] = {"asphalt", "granite", "turf"};

    uint64_t rng = 0x47454F4255463031ULL ^ (static_cast<uint64_t>(tile_idx) * 0x9E3779B97F4A7C15ULL);
    for (uint32_t i = 0; i < 72; i++) {
        if (i > 0) p = append_str(geojson, p, gcap, ",");
        uint64_t r0 = glorp_splitmix64(&rng);
        uint64_t r1 = glorp_splitmix64(&rng);
        float cx = 0.08f + static_cast<float>((i % 9) * 9 + (r0 & 7u)) * 0.01f;
        float cy = 0.08f + static_cast<float>((i / 9) * 10 + ((r0 >> 8) & 7u)) * 0.01f;
        float w = 0.035f + static_cast<float>((r1 & 15u)) * 0.002f;
        float h = 0.032f + static_cast<float>(((r1 >> 8) & 15u)) * 0.002f;

        p = append_str(geojson, p, gcap, "{\"type\":\"Feature\",\"id\":");
        p = append_u32(geojson, p, gcap, tile_idx * 1000u + i + 1u);
        p = append_str(geojson, p, gcap, ",\"properties\":{\"zone\":\"");
        p = append_str(geojson, p, gcap, zones[i & 3u]);
        p = append_str(geojson, p, gcap, "\",\"surface\":\"");
        p = append_str(geojson, p, gcap, surfaces[(i >> 2) % 3u]);
        p = append_str(geojson, p, gcap, "\",\"floors\":");
        p = append_u32(geojson, p, gcap, 1u + static_cast<uint32_t>(r0 & 7u));
        p = append_str(geojson, p, gcap, ",\"active\":");
        p = append_str(geojson, p, gcap, (i & 1u) ? "true" : "false");
        p = append_str(geojson, p, gcap, "},\"geometry\":{\"type\":\"Polygon\",\"coordinates\":[[[");
        p = append_f4(geojson, p, gcap, cx); p = append_str(geojson, p, gcap, ","); p = append_f4(geojson, p, gcap, cy);
        p = append_str(geojson, p, gcap, "],[");
        p = append_f4(geojson, p, gcap, cx + w); p = append_str(geojson, p, gcap, ","); p = append_f4(geojson, p, gcap, cy);
        p = append_str(geojson, p, gcap, "],[");
        p = append_f4(geojson, p, gcap, cx + w); p = append_str(geojson, p, gcap, ","); p = append_f4(geojson, p, gcap, cy + h);
        p = append_str(geojson, p, gcap, "],[");
        p = append_f4(geojson, p, gcap, cx); p = append_str(geojson, p, gcap, ","); p = append_f4(geojson, p, gcap, cy + h);
        p = append_str(geojson, p, gcap, "],[");
        p = append_f4(geojson, p, gcap, cx); p = append_str(geojson, p, gcap, ","); p = append_f4(geojson, p, gcap, cy);
        p = append_str(geojson, p, gcap, "]]");
        if ((i % 4u) == 0u) {
            // Add courtyard hole ring.
            float hx0 = cx + w * 0.25f, hy0 = cy + h * 0.25f;
            float hx1 = cx + w * 0.75f, hy1 = cy + h * 0.75f;
            p = append_str(geojson, p, gcap, ",[[");
            p = append_f4(geojson, p, gcap, hx0); p = append_str(geojson, p, gcap, ","); p = append_f4(geojson, p, gcap, hy0);
            p = append_str(geojson, p, gcap, "],[");
            p = append_f4(geojson, p, gcap, hx1); p = append_str(geojson, p, gcap, ","); p = append_f4(geojson, p, gcap, hy0);
            p = append_str(geojson, p, gcap, "],[");
            p = append_f4(geojson, p, gcap, hx1); p = append_str(geojson, p, gcap, ","); p = append_f4(geojson, p, gcap, hy1);
            p = append_str(geojson, p, gcap, "],[");
            p = append_f4(geojson, p, gcap, hx0); p = append_str(geojson, p, gcap, ","); p = append_f4(geojson, p, gcap, hy1);
            p = append_str(geojson, p, gcap, "]]");
        }
        p = append_str(geojson, p, gcap, "]}}");
    }
    p = append_str(geojson, p, gcap, "]}");

    size_t out_len = 0;
    mvt::DecodedStats stats{};
    if (!mvt::encode_geojson_layer_and_verify("buildings", geojson, p, tile_buf, cap, &out_len, &stats)) {
        return 0xDEAD0002ULL;
    }
    uint64_t wire_h = XXH64(tile_buf, out_len, 0xCAFEBABEULL);
    uint64_t h = glorp_fnv1a64_u64(stats.content_hash, wire_h);
    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(stats.sum_signed_area2));
    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(out_len));
    return h;
}

static uint64_t build_roads_and_poi_tile(uint32_t tile_idx, uint8_t* tile_buf, size_t cap) {
    char* geojson = static_cast<char*>(glorp_malloc(131072));
    if (!geojson) return 0xDEAD0003ULL;
    size_t p = 0;
    const size_t gcap = 131072;
    p = append_str(geojson, p, gcap, "{\"type\":\"FeatureCollection\",\"features\":[");

    static const char* classes[4] = {"motorway", "primary", "secondary", "residential"};
    uint64_t rng = 0x524F414453303032ULL ^ (static_cast<uint64_t>(tile_idx) * 0xBF58476D1CE4E5B9ULL);

    for (uint32_t i = 0; i < 48; i++) {
        if (i > 0) p = append_str(geojson, p, gcap, ",");
        p = append_str(geojson, p, gcap, "{\"type\":\"Feature\",\"id\":");
        p = append_u32(geojson, p, gcap, 5000u + tile_idx * 200u + i);
        p = append_str(geojson, p, gcap, ",\"properties\":{\"class\":\"");
        p = append_str(geojson, p, gcap, classes[i & 3u]);
        p = append_str(geojson, p, gcap, "\",\"lanes\":");
        p = append_u32(geojson, p, gcap, 1u + (i & 3u));
        p = append_str(geojson, p, gcap, "},\"geometry\":{\"type\":\"LineString\",\"coordinates\":[");
        float x = 0.05f + static_cast<float>(i % 6) * 0.14f;
        float y = 0.05f + static_cast<float>(i / 6) * 0.11f;
        for (uint32_t s = 0; s < 10; s++) {
            uint64_t r = glorp_splitmix64(&rng);
            if (s > 0) p = append_str(geojson, p, gcap, ",");
            p = append_str(geojson, p, gcap, "[");
            p = append_f4(geojson, p, gcap, x);
            p = append_str(geojson, p, gcap, ",");
            p = append_f4(geojson, p, gcap, y);
            p = append_str(geojson, p, gcap, "]");
            x += 0.012f + static_cast<float>(r & 7u) * 0.002f;
            y += 0.006f + static_cast<float>((r >> 4) & 7u) * 0.002f;
        }
        p = append_str(geojson, p, gcap, "]}}");
    }

    for (uint32_t j = 0; j < 32; j++) {
        uint64_t r = glorp_splitmix64(&rng);
        p = append_str(geojson, p, gcap, ",{\"type\":\"Feature\",\"id\":");
        p = append_u32(geojson, p, gcap, 9000u + j);
        p = append_str(geojson, p, gcap, ",\"properties\":{\"class\":\"poi\",\"rank\":");
        p = append_u32(geojson, p, gcap, 1u + (j & 7u));
        p = append_str(geojson, p, gcap, "},\"geometry\":{\"type\":\"Point\",\"coordinates\":[");
        p = append_f4(geojson, p, gcap, static_cast<float>(r & 1023u) / 1024.0f);
        p = append_str(geojson, p, gcap, ",");
        p = append_f4(geojson, p, gcap, static_cast<float>((r >> 12) & 1023u) / 1024.0f);
        p = append_str(geojson, p, gcap, "]}}");
    }
    p = append_str(geojson, p, gcap, "]}");

    size_t out_len = 0;
    mvt::DecodedStats stats{};
    if (!mvt::encode_geojson_layer_and_verify("transportation", geojson, p, tile_buf, cap, &out_len, &stats)) {
        return 0xDEAD0004ULL;
    }
    uint64_t wire_h = XXH64(tile_buf, out_len, 0x13572468ULL);
    uint64_t h = glorp_fnv1a64_u64(stats.content_hash, wire_h);
    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(stats.total_vertices));
    return h;
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    if (!verify_mvt_spec_vectors()) {
        return 0xDEAD0000ULL;
    }

    static const TilePassFn passes[2] = {
        build_urban_parcels_tile,
        build_roads_and_poi_tile,
    };

    uint8_t* tile_buf = static_cast<uint8_t*>(glorp_malloc(131072));
    if (!tile_buf) return 0xDEAD0005ULL;

    uint64_t h = glorp_fnv1a64_init();
    for (uint32_t t = 0; t < 6; t++) {
        TilePassFn fn = passes[t & 1u];
        h = glorp_fnv1a64_u64(h, fn(t, tile_buf, 131072));
    }
    return h;
}
