#include "corpus.hpp"
#include "glorp_shim.h"

struct BufWriter {
    uint8_t *buf;
    size_t pos;
    size_t cap;

    void putc(char c) {
        if (pos < cap) buf[pos++] = (uint8_t)c;
    }
    void puts(const char *s) {
        while (*s && pos < cap) buf[pos++] = (uint8_t)(*s++);
    }
    void put_u32(uint32_t v) {
        char tmp[16];
        int n = 0;
        if (v == 0) { putc('0'); return; }
        while (v > 0) { tmp[n++] = (char)('0' + (v % 10u)); v /= 10u; }
        while (n > 0) putc(tmp[--n]);
    }
    void put_i32(int32_t v) {
        if (v < 0) { putc('-'); put_u32((uint32_t)(-v)); }
        else put_u32((uint32_t)v);
    }
};

JsonCorpusDoc generate_escaped_json_doc(uint64_t seed, size_t target_records) {
    size_t cap = target_records * 220u + 256u;
    uint8_t *mem = (uint8_t *)glorp_malloc(cap);
    BufWriter w{ mem, 0, cap };
    uint64_t rng = seed;

    static const char *const ESC_SNIPPETS[] = {
        "\\\"quote\\\"",
        "a\\\\b\\\\c",
        "path\\\\to\\\\\\\"file\\\"\\\\",
        "nested\\\\\\\\\\\"edge\\\"",
        "tab\\tnewline\\nslash\\/",
        "unicode\\u0041\\u0042"
    };

    w.puts("{\"batch\":");
    w.put_u32((uint32_t)(seed & 0xFFFFu));
    w.puts(",\"records\":[");
    for (size_t i = 0; i < target_records; i++) {
        if (i > 0) w.putc(',');
        uint64_t r = glorp_splitmix64(&rng);
        w.puts("{\"id\":");
        w.put_u32((uint32_t)i);
        w.puts(",\"delta\":");
        w.put_i32((int32_t)((r & 0x3FFu) - 512u));
        w.puts(",\"ok\":");
        w.puts((r & 1u) ? "true" : "false");
        w.puts(",\"tag\":");
        if ((r & 7u) == 0) {
            w.puts("null");
        } else {
            w.putc('"');
            w.puts(ESC_SNIPPETS[r % 6u]);
            if ((i & 3u) == 0) {
                /* Force backslash runs near 64-byte alignment boundaries */
                w.puts("\\\\\\\\\\\"");
            }
            w.putc('"');
        }
        w.puts(",\"arr\":[");
        w.put_u32((uint32_t)(r & 63u));
        w.putc(',');
        w.put_u32((uint32_t)((r >> 8) & 127u));
        w.puts("]}");
    }
    w.puts("]}");
    if (w.pos < w.cap) w.buf[w.pos] = 0;
    return JsonCorpusDoc{ mem, w.pos };
}

JsonCorpusDoc generate_nested_tree_doc(uint64_t seed, size_t num_nodes) {
    size_t cap = num_nodes * 180u + 256u;
    uint8_t *mem = (uint8_t *)glorp_malloc(cap);
    BufWriter w{ mem, 0, cap };
    uint64_t rng = seed;

    w.puts("{\n  \"tree\": [\n");
    for (size_t i = 0; i < num_nodes; i++) {
        if (i > 0) w.puts(",\n");
        uint64_t r = glorp_splitmix64(&rng);
        w.puts("    {\"node\": ");
        w.put_u32((uint32_t)i);
        w.puts(", \"score\": ");
        w.put_i32((int32_t)((r & 0xFFF) - 2048));
        w.puts(".");
        w.put_u32((uint32_t)((r >> 12) % 1000u));
        w.puts(", \"flags\": [");
        w.puts((r & 1) ? "true" : "false");
        w.puts(", ");
        w.puts((r & 2) ? "false" : "true");
        w.puts(", null], \"meta\": {\"k\": \"v_");
        w.put_u32((uint32_t)(r & 0xFFu));
        w.puts("\\\"x\\\"\"}}");
    }
    w.puts("\n  ]\n}");
    if (w.pos < w.cap) w.buf[w.pos] = 0;
    return JsonCorpusDoc{ mem, w.pos };
}
