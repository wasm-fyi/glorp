#include "corpus.h"
#include "glorp_shim.h"

typedef struct {
    uint8_t *buf;
    size_t cap;
    size_t pos;
} Writer;

static void w_put(Writer *w, uint8_t b) {
    if (w->pos < w->cap) w->buf[w->pos++] = b;
}

static void w_str(Writer *w, const char *s) {
    while (*s && w->pos < w->cap) {
        w->buf[w->pos++] = (uint8_t)*s++;
    }
}

static void w_u32(Writer *w, uint32_t v) {
    char tmp[12];
    size_t n = 0;
    if (v == 0) {
        tmp[n++] = '0';
    } else {
        while (v > 0) {
            tmp[n++] = (char)('0' + (v % 10u));
            v /= 10u;
        }
    }
    while (n > 0 && w->pos < w->cap) {
        w->buf[w->pos++] = (uint8_t)tmp[--n];
    }
}

static void w_hex32(Writer *w, uint32_t v) {
    static const char hex[] = "0123456789abcdef";
    for (int sh = 28; sh >= 0 && w->pos < w->cap; sh -= 4) {
        w->buf[w->pos++] = (uint8_t)hex[(v >> sh) & 0xFu];
    }
}

static uint8_t *gen_api_json(size_t target, size_t *out_len) {
    uint8_t *buf = (uint8_t *)glorp_malloc(target);
    if (!buf) __builtin_trap();
    Writer w = {buf, target, 0};

    static const char *const methods[] = {"GET", "POST", "PUT", "DELETE"};
    static const char *const routes[] = {
        "/api/v2/catalog/items",
        "/api/v2/orders/checkout",
        "/api/v2/users/preferences",
        "/api/v2/metrics/rollup",
        "/api/v2/storage/objects",
        "/api/v2/search/autocomplete"
    };
    static const char *const regions[] = {
        "us-west-2", "us-east-1", "eu-central-1", "ap-northeast-1"
    };

    uint64_t rng = 0xDEFA195100000001ULL;
    w_str(&w, "{\"batch\":\"rfc1951-api-trace\",\"events\":[\n");
    for (uint32_t i = 0; w.cap - w.pos > 220; i++) {
        uint64_t r1 = glorp_splitmix64(&rng);
        uint64_t r2 = glorp_splitmix64(&rng);
        if (i > 0) w_str(&w, ",\n");
        w_str(&w, "  {\"id\":\"req-");
        w_hex32(&w, (uint32_t)r1);
        w_str(&w, "\",\"method\":\"");
        w_str(&w, methods[r1 & 3u]);
        w_str(&w, "\",\"route\":\"");
        w_str(&w, routes[(r1 >> 8) % 6u]);
        w_str(&w, "\",\"region\":\"");
        w_str(&w, regions[(r1 >> 16) & 3u]);
        w_str(&w, "\",\"status\":");
        w_u32(&w, ((r1 >> 24) & 7u) == 0 ? 503u : 200u);
        w_str(&w, ",\"latency_ms\":");
        w_u32(&w, (uint32_t)(4u + (r2 % 850u)));
        w_str(&w, ",\"payload_bytes\":");
        w_u32(&w, (uint32_t)(128u + ((r2 >> 16) & 0x1FFFu)));
        w_str(&w, ",\"etag\":\"W/\\\"");
        w_hex32(&w, (uint32_t)(r2 >> 32));
        w_str(&w, "\\\"\"}");
    }
    w_str(&w, "\n]}\n");
    *out_len = w.pos;
    return buf;
}

static uint8_t *gen_markup_doc(size_t target, size_t *out_len) {
    uint8_t *buf = (uint8_t *)glorp_malloc(target);
    if (!buf) __builtin_trap();
    Writer w = {buf, target, 0};

    static const char *const tags[] = {"section", "article", "record", "metric"};
    static const char *const attrs[] = {
        "class=\"card primary\" data-codec=\"deflate\"",
        "class=\"panel compact\" data-window=\"32768\"",
        "class=\"summary\" data-huffman=\"dynamic\"",
        "class=\"detail\" data-check=\"crc32\""
    };
    static const char *const phrases[] = {
        "Sliding window hash chains locate repeated substrings across 32KB history.",
        "Dynamic Huffman trees encode literal, length, and distance alphabets compactly.",
        "Lazy matching defers emission when position plus one yields a longer match.",
        "Canonical code lengths are run-length encoded using symbols sixteen to eighteen."
    };

    uint64_t rng = 0xDEFA195100000002ULL;
    w_str(&w, "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<archive spec=\"RFC1951\">\n");
    for (uint32_t i = 0; w.cap - w.pos > 260; i++) {
        uint64_t r = glorp_splitmix64(&rng);
        const char *tag = tags[r & 3u];
        w_str(&w, "  <");
        w_str(&w, tag);
        w_str(&w, " id=\"n");
        w_u32(&w, i);
        w_str(&w, "\" ");
        w_str(&w, attrs[(r >> 8) & 3u]);
        w_str(&w, ">\n    <title>Block ");
        w_u32(&w, i);
        w_str(&w, " Hash ");
        w_hex32(&w, (uint32_t)(r >> 16));
        w_str(&w, "</title>\n    <body checksum=\"");
        w_hex32(&w, (uint32_t)(r >> 32));
        w_str(&w, "\">");
        w_str(&w, phrases[(r >> 4) & 3u]);
        w_str(&w, "</body>\n  </");
        w_str(&w, tag);
        w_str(&w, ">\n");
    }
    w_str(&w, "</archive>\n");
    *out_len = w.pos;
    return buf;
}

static uint8_t *gen_sensor_csv(size_t target, size_t *out_len) {
    uint8_t *buf = (uint8_t *)glorp_malloc(target);
    if (!buf) __builtin_trap();
    Writer w = {buf, target, 0};

    uint64_t rng = 0xDEFA195100000003ULL;
    uint32_t ts = 1765000000u;
    int32_t temp_mc = 22450;
    int32_t press_pa = 101325;
    uint32_t hum_bp = 4820;

    w_str(&w, "timestamp,node_id,temp_mc,press_pa,hum_bp,flags\n");
    for (uint32_t row = 0; w.cap - w.pos > 64; row++) {
        uint64_t r = glorp_splitmix64(&rng);
        ts += 10u;
        temp_mc += (int32_t)((r & 15u) - 7u);
        press_pa += (int32_t)(((r >> 8) & 7u) - 3u);
        hum_bp = (uint32_t)((int32_t)hum_bp + (int32_t)(((r >> 16) & 7u) - 3u));

        w_u32(&w, ts);
        w_str(&w, ",sensor-");
        w_u32(&w, row & 15u);
        w_put(&w, ',');
        w_u32(&w, (uint32_t)temp_mc);
        w_put(&w, ',');
        w_u32(&w, (uint32_t)press_pa);
        w_put(&w, ',');
        w_u32(&w, hum_bp);
        w_str(&w, ",0x");
        w_hex32(&w, (uint32_t)((r >> 24) & 0xFFu));
        w_put(&w, '\n');
    }
    *out_len = w.pos;
    return buf;
}

static uint8_t *gen_mixed_binary(size_t target, size_t *out_len) {
    uint8_t *buf = (uint8_t *)glorp_malloc(target);
    if (!buf) __builtin_trap();
    Writer w = {buf, target, 0};

    uint64_t rng = 0xDEFA195100000004ULL;
    for (uint32_t pkt = 0; w.cap - w.pos > 128; pkt++) {
        uint64_t r = glorp_splitmix64(&rng);
        uint8_t mode = (uint8_t)(r & 3u);
        w_put(&w, 0x1Fu);
        w_put(&w, 0x8Bu);
        w_put(&w, mode);
        w_put(&w, (uint8_t)(pkt & 0xFFu));

        if (mode == 0u) {
            /* Distance-1 runs for Z_RLE / long matches */
            uint8_t fill = (uint8_t)((r >> 8) & 0x0Fu);
            size_t run = 24u + (size_t)((r >> 16) & 63u);
            for (size_t i = 0; i < run && w.pos < w.cap; i++) w_put(&w, fill);
        } else if (mode == 1u) {
            /* Repeating 8-byte structured frame */
            uint8_t pat[8];
            for (int k = 0; k < 8; k++) pat[k] = (uint8_t)((r >> (k * 8)) & 0x7Fu);
            for (int rep = 0; rep < 10 && w.cap - w.pos >= 8; rep++) {
                for (int k = 0; k < 8; k++) {
                    w_put(&w, (uint8_t)(pat[k] ^ (k == 7 ? (rep & 3) : 0)));
                }
            }
        } else if (mode == 2u) {
            /* Gradual ramp */
            uint8_t v = (uint8_t)(r >> 12);
            for (int i = 0; i < 64 && w.pos < w.cap; i++) {
                v = (uint8_t)(v + 1u);
                w_put(&w, v);
            }
        } else {
            /* Short incompressible slice */
            for (int i = 0; i < 40 && w.pos < w.cap; i++) {
                uint64_t r2 = glorp_splitmix64(&rng);
                w_put(&w, (uint8_t)r2);
            }
        }
    }
    *out_len = w.pos;
    return buf;
}

DeflateCorpusSet deflate_build_corpora(void) {
    DeflateCorpusSet set;
    set.count = 4;

    set.slices[0].name = "api-json";
    set.slices[0].data = gen_api_json(57344, &set.slices[0].size);
    set.slices[0].level = 6;
    set.slices[0].strategy = 0; /* Z_DEFAULT_STRATEGY */

    set.slices[1].name = "xml-markup";
    set.slices[1].data = gen_markup_doc(49152, &set.slices[1].size);
    set.slices[1].level = 9;
    set.slices[1].strategy = 0; /* Z_DEFAULT_STRATEGY (max lazy match) */

    set.slices[2].name = "sensor-csv";
    set.slices[2].data = gen_sensor_csv(45056, &set.slices[2].size);
    set.slices[2].level = 6;
    set.slices[2].strategy = 1; /* Z_FILTERED */

    set.slices[3].name = "mixed-binary";
    set.slices[3].data = gen_mixed_binary(36864, &set.slices[3].size);
    set.slices[3].level = 5;
    set.slices[3].strategy = 3; /* Z_RLE */

    /* Build a 4KB preset dictionary from the beginning of the JSON corpus */
    set.preset_dict_size = 4096;
    set.preset_dict = (uint8_t *)glorp_malloc(set.preset_dict_size);
    if (!set.preset_dict) __builtin_trap();
    for (size_t i = 0; i < set.preset_dict_size; i++) {
        set.preset_dict[i] = set.slices[0].data[i % set.slices[0].size];
    }

    return set;
}
