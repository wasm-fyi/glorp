#include "piece_table.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <string.h>

void* operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void* p) noexcept { glorp_free(p); }

namespace {

static constexpr uint32_t ORIG_SIZE = 8192;
static constexpr uint32_t REF_CAP = 32768;
static constexpr uint32_t MAX_SNAPS = 260;

uint32_t build_source_corpus(uint8_t* out, uint32_t max_len) {
    static const char* kSnippets[] = {
        "fn compute_line_metrics(node: &PieceNode, offset: usize) -> (usize, usize) {\n",
        "    let mut line = node.lf_left;\n",
        "    if offset < node.size_left { return descend(node.left, offset); }\n",
        "    // Red-Black tree piece descriptor: O(log N) coordinate translation\n",
        "    const uint32_t rem = offset - node.size_left;\n",
        "    for (uint32_t k = 0; k < 16; ++k) { acc ^= (acc << 5) + k; }\n",
        "    return make_pair(line + delta_lf, column);\n",
        "}\n\n",
    };
    uint32_t pos = 0;
    uint64_t rng = 0x9E3779B97F4A7C15ULL;
    uint32_t idx = 0;
    while (pos + 96 < max_len) {
        const char* s = kSnippets[idx % 8];
        uint32_t slen = (uint32_t)strlen(s);
        memcpy(out + pos, s, slen);
        pos += slen;
        if ((glorp_splitmix64(&rng) & 7ULL) == 0ULL) {
            out[pos++] = '\n';
        }
        idx++;
    }
    return pos;
}

void ref_insert(uint8_t* buf, uint32_t& len, uint32_t off, const uint8_t* txt, uint32_t tlen) {
    if (off > len) off = len;
    if (len + tlen > REF_CAP) return;
    memmove(buf + off + tlen, buf + off, len - off);
    memcpy(buf + off, txt, tlen);
    len += tlen;
}

void ref_delete(uint8_t* buf, uint32_t& len, uint32_t off, uint32_t dlen) {
    if (off >= len) return;
    if (off + dlen > len) dlen = len - off;
    memmove(buf + off, buf + off + dlen, len - (off + dlen));
    len -= dlen;
}

pt::LineCol ref_offset_to_lc(const uint8_t* buf, uint32_t len, uint32_t off) {
    if (off > len) off = len;
    uint32_t line = 0, col = 0;
    for (uint32_t i = 0; i < off; i++) {
        if (buf[i] == '\n') {
            line++;
            col = 0;
        } else {
            col++;
        }
    }
    return { line, col };
}

uint32_t ref_lc_to_offset(const uint8_t* buf, uint32_t len, uint32_t line, uint32_t col) {
    uint32_t cur_line = 0;
    uint32_t i = 0;
    while (i < len && cur_line < line) {
        if (buf[i] == '\n') cur_line++;
        i++;
    }
    uint32_t c = 0;
    while (i + c < len && buf[i + c] != '\n' && c < col) {
        c++;
    }
    return i + c;
}

} // namespace

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    uint8_t* orig = (uint8_t*)glorp_malloc(ORIG_SIZE);
    uint32_t orig_len = build_source_corpus(orig, ORIG_SIZE);

    uint8_t* ref_buf = (uint8_t*)glorp_malloc(REF_CAP);
    memcpy(ref_buf, orig, orig_len);
    uint32_t ref_len = orig_len;

    uint8_t* scratch = (uint8_t*)glorp_malloc(REF_CAP);

    pt::PieceTableEngine* engine = new pt::PieceTableEngine();
    engine->init(orig, orig_len);

    uint32_t snapshots[MAX_SNAPS];
    uint32_t snap_count = 0;
    snapshots[snap_count++] = engine->initial_snapshot();

    uint64_t rng = 0x243F6A8885A308D3ULL;
    uint64_t digest = glorp_fnv1a64_init();

    static const char* kEdits[] = {
        "/* edit */ ",
        "\n    let patched = compute_delta(x, y);\n",
        "size_left + piece.len",
        "\n\n// --- section boundary ---\n",
        " -> Result<u64, Error>",
        "abc\ndef\nghi",
    };

    // Save initial snapshot hash & verify
    uint32_t root = snapshots[0];

    for (uint32_t step = 0; step < 220; step++) {
        uint64_t r = glorp_splitmix64(&rng);
        uint32_t cur_len = engine->total_length(root);

        if ((r % 10ULL) < 6ULL || cur_len < 64) {
            // Insert edit (either single line or multi-line paste)
            uint32_t pos = cur_len ? (uint32_t)((r >> 8) % (cur_len + 1)) : 0;
            const char* txt = kEdits[(r >> 24) % 6];
            uint32_t tlen = (uint32_t)strlen(txt);
            root = engine->insert_text(root, pos, (const uint8_t*)txt, tlen);
            ref_insert(ref_buf, ref_len, pos, (const uint8_t*)txt, tlen);
        } else if ((r % 10ULL) < 9ULL) {
            // Delete range (possibly spanning piece and line boundaries)
            uint32_t pos = (uint32_t)((r >> 8) % cur_len);
            uint32_t dlen = 1 + (uint32_t)((r >> 20) % 48);
            if (pos + dlen > cur_len) dlen = cur_len - pos;
            root = engine->delete_range(root, pos, dlen);
            ref_delete(ref_buf, ref_len, pos, dlen);
        } else {
            // Simulate realistic typing burst (contiguous append-buffer coalescing)
            uint32_t pos = cur_len ? (uint32_t)((r >> 8) % (cur_len + 1)) : 0;
            for (uint32_t ch = 0; ch < 6; ch++) {
                uint8_t c = (uint8_t)('a' + ((step + ch) % 26));
                if (ch == 3) c = '\n';
                root = engine->insert_text(root, pos + ch, &c, 1);
                ref_insert(ref_buf, ref_len, pos + ch, &c, 1);
            }
        }

        snapshots[snap_count++] = root;

        // Periodic strict invariant + differential verification against flat buffer
        if ((step % 15) == 14 || step == 219) {
            uint32_t node_cnt = 0;
            if (!engine->verify_invariants(root, &node_cnt)) {
                return 0xDEAD0001ULL | step;
            }
            uint32_t tlen = engine->total_length(root);
            if (tlen != ref_len) {
                return 0xDEAD0002ULL | step;
            }
            uint32_t got = engine->read_range(root, 0, tlen, scratch);
            if (got != ref_len || memcmp(scratch, ref_buf, ref_len) != 0) {
                return 0xDEAD0003ULL | step;
            }
            uint64_t xh = XXH64(scratch, got, 0x12345678ULL + step);
            digest = glorp_fnv1a64_u64(digest, xh);
            digest = glorp_fnv1a64_u64(digest, node_cnt);

            // Verify O(log N) line/col roundtrips at 8 deterministic offsets
            uint32_t nlines = engine->total_lines(root);
            digest = glorp_fnv1a64_u64(digest, nlines);
            for (uint32_t q = 0; q < 8; q++) {
                uint32_t qoff = (uint32_t)(glorp_splitmix64(&rng) % (tlen + 1));
                pt::LineCol got_lc = engine->offset_to_line_col(root, qoff);
                pt::LineCol exp_lc = ref_offset_to_lc(ref_buf, ref_len, qoff);
                if (got_lc.line != exp_lc.line || got_lc.column != exp_lc.column) {
                    return 0xDEAD0004ULL | (step << 8) | q;
                }
                uint32_t back_off = engine->line_col_to_offset(root, got_lc.line, got_lc.column);
                uint32_t exp_back = ref_lc_to_offset(ref_buf, ref_len, exp_lc.line, exp_lc.column);
                if (back_off != exp_back || back_off != qoff) {
                    return 0xDEAD0005ULL | (step << 8) | q;
                }
                digest = glorp_fnv1a64_u64(digest, ((uint64_t)got_lc.line << 32) | got_lc.column);
            }

            // Read a line directly from piece table
            uint32_t target_line = (uint32_t)(glorp_splitmix64(&rng) % nlines);
            uint32_t llen = engine->read_line(root, target_line, scratch, 512);
            digest = glorp_fnv1a64_u64(digest, XXH64(scratch, llen, target_line));
        }
    }

    // Verify immutable undo snapshots are completely intact!
    // Snapshot 0 must still match original document byte-for-byte
    {
        uint32_t s0 = snapshots[0];
        if (engine->total_length(s0) != orig_len) return 0xDEAD0010ULL;
        uint32_t g0 = engine->read_range(s0, 0, orig_len, scratch);
        if (g0 != orig_len || memcmp(scratch, orig, orig_len) != 0) return 0xDEAD0011ULL;
        digest = glorp_fnv1a64_u64(digest, XXH64(scratch, g0, 0xCAFEBABEULL));
    }

    // Undo / redo traverse selected historical snapshots and verify invariants + line counts
    for (uint32_t k = 10; k < snap_count; k += 25) {
        uint32_t snap = snapshots[k];
        uint32_t ncnt = 0;
        if (!engine->verify_invariants(snap, &ncnt)) return 0xDEAD0020ULL | k;
        uint32_t slen = engine->total_length(snap);
        uint32_t got = engine->read_range(snap, 0, slen, scratch);
        digest = glorp_fnv1a64_u64(digest, XXH64(scratch, got, k));
        digest = glorp_fnv1a64_u64(digest, engine->total_lines(snap));
    }

    digest = glorp_fnv1a64_u64(digest, engine->node_pool_used());
    return digest;
}
