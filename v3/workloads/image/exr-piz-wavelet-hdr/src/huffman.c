#include "piz.h"
#include <stdlib.h>
#include <string.h>

/*
 * Canonical Huffman encoder/decoder with length limiting (<= 16 bits)
 * and RLE zero-run code-length serialization, matching OpenEXR PIZ flow.
 */

typedef struct {
    uint64_t freq;
    int32_t sym;
    int32_t left;
    int32_t right;
} HuffNode;

static void heap_push(uint32_t *heap, int *hn, uint32_t idx, const HuffNode *nodes) {
    int i = (*hn)++;
    while (i > 0) {
        int p = (i - 1) >> 1;
        uint32_t pi = heap[p];
        if (nodes[pi].freq < nodes[idx].freq ||
            (nodes[pi].freq == nodes[idx].freq && pi < idx)) {
            break;
        }
        heap[i] = pi;
        i = p;
    }
    heap[i] = idx;
}

static uint32_t heap_pop(uint32_t *heap, int *hn, const HuffNode *nodes) {
    uint32_t top = heap[0];
    uint32_t last = heap[--(*hn)];
    int i = 0;
    while (2 * i + 1 < *hn) {
        int c = 2 * i + 1;
        if (c + 1 < *hn) {
            uint32_t c0 = heap[c], c1 = heap[c + 1];
            if (nodes[c1].freq < nodes[c0].freq ||
                (nodes[c1].freq == nodes[c0].freq && c1 < c0)) {
                c++;
            }
        }
        uint32_t ci = heap[c];
        if (nodes[last].freq < nodes[ci].freq ||
            (nodes[last].freq == nodes[ci].freq && last < ci)) {
            break;
        }
        heap[i] = ci;
        i = c;
    }
    heap[i] = last;
    return top;
}

static void build_code_lengths(const uint64_t *freqs, uint8_t *clens, int max_sym) {
    int active_count = 0;
    int *active = (int *)malloc((size_t)(max_sym + 1) * sizeof(int));
    for (int s = 0; s <= max_sym; s++) {
        clens[s] = 0;
        if (freqs[s] > 0) active[active_count++] = s;
    }
    if (active_count == 0) {
        free(active);
        return;
    }
    if (active_count == 1) {
        clens[active[0]] = 1;
        free(active);
        return;
    }

    HuffNode *nodes = (HuffNode *)malloc((size_t)(2 * active_count) * sizeof(HuffNode));
    uint32_t *heap = (uint32_t *)malloc((size_t)active_count * sizeof(uint32_t));
    uint8_t *depth = (uint8_t *)malloc((size_t)(2 * active_count) * sizeof(uint8_t));

    /* Iteratively raise frequency floor if tree exceeds HUF_MAX_CLEN (16 bits) */
    uint64_t floor_mul = 0;
    for (;;) {
        int hn = 0;
        int n_nodes = active_count;
        for (int i = 0; i < active_count; i++) {
            uint64_t f = freqs[active[i]];
            if (floor_mul > 0 && f < floor_mul) f = floor_mul;
            nodes[i].freq = f;
            nodes[i].sym = active[i];
            nodes[i].left = -1;
            nodes[i].right = -1;
            heap_push(heap, &hn, (uint32_t)i, nodes);
        }

        while (hn > 1) {
            uint32_t a = heap_pop(heap, &hn, nodes);
            uint32_t b = heap_pop(heap, &hn, nodes);
            int idx = n_nodes++;
            nodes[idx].freq = nodes[a].freq + nodes[b].freq;
            nodes[idx].sym = -1;
            nodes[idx].left = (int32_t)a;
            nodes[idx].right = (int32_t)b;
            heap_push(heap, &hn, (uint32_t)idx, nodes);
        }

        int root = (int)heap[0];
        depth[root] = 0;
        uint8_t max_d = 0;
        for (int i = root; i >= active_count; i--) {
            uint8_t d = (uint8_t)(depth[i] + 1);
            if (d > max_d) max_d = d;
            depth[nodes[i].left] = d;
            depth[nodes[i].right] = d;
        }

        if (max_d <= HUF_MAX_CLEN) {
            for (int i = 0; i < active_count; i++) {
                clens[nodes[i].sym] = depth[i];
            }
            break;
        }
        floor_mul = (floor_mul == 0) ? 2 : (floor_mul * 2);
    }

    free(depth);
    free(heap);
    free(nodes);
    free(active);
}

static void build_canonical_codes(const uint8_t *clens, int max_sym, uint16_t *codes) {
    uint32_t bl_count[HUF_MAX_CLEN + 1] = {0};
    for (int s = 0; s <= max_sym; s++) {
        if (clens[s] > 0) bl_count[clens[s]]++;
    }
    uint32_t next_code[HUF_MAX_CLEN + 1] = {0};
    uint32_t code = 0;
    for (int bits = 1; bits <= HUF_MAX_CLEN; bits++) {
        code = (code + bl_count[bits - 1]) << 1;
        next_code[bits] = code;
    }
    for (int s = 0; s <= max_sym; s++) {
        uint8_t l = clens[s];
        if (l > 0) {
            codes[s] = (uint16_t)next_code[l]++;
        } else {
            codes[s] = 0;
        }
    }
}

typedef struct {
    uint8_t *buf;
    size_t cap;
    size_t byte_pos;
    uint64_t bit_acc;
    int bit_cnt;
} BitWriter;

static inline void bw_put(BitWriter *bw, uint32_t bits, int len) {
    bw->bit_acc = (bw->bit_acc << len) | (bits & ((1u << len) - 1u));
    bw->bit_cnt += len;
    while (bw->bit_cnt >= 8) {
        bw->bit_cnt -= 8;
        if (bw->byte_pos < bw->cap) {
            bw->buf[bw->byte_pos++] = (uint8_t)((bw->bit_acc >> bw->bit_cnt) & 0xFFu);
        }
    }
}

static inline void bw_flush(BitWriter *bw) {
    if (bw->bit_cnt > 0 && bw->byte_pos < bw->cap) {
        bw->buf[bw->byte_pos++] = (uint8_t)((bw->bit_acc << (8 - bw->bit_cnt)) & 0xFFu);
        bw->bit_cnt = 0;
    }
}

size_t piz_huf_compress(const uint16_t *raw, size_t n_raw, uint8_t *out, size_t out_cap) {
    uint64_t *freqs = (uint64_t *)calloc(USHORT_RANGE, sizeof(uint64_t));
    int max_sym = 0;
    for (size_t i = 0; i < n_raw; i++) {
        uint16_t s = raw[i];
        freqs[s]++;
        if ((int)s > max_sym) max_sym = (int)s;
    }

    uint8_t *clens = (uint8_t *)calloc((size_t)(max_sym + 1), sizeof(uint8_t));
    uint16_t *codes = (uint16_t *)calloc((size_t)(max_sym + 1), sizeof(uint16_t));
    build_code_lengths(freqs, clens, max_sym);
    build_canonical_codes(clens, max_sym, codes);

    /* Header: max_sym (4B), n_raw (4B), RLE-packed code lengths (5 bits/len or 0-run) */
    if (out_cap < 12) {
        free(freqs); free(clens); free(codes);
        return 0;
    }
    out[0] = (uint8_t)(max_sym & 0xFF);
    out[1] = (uint8_t)((max_sym >> 8) & 0xFF);
    out[2] = (uint8_t)(n_raw & 0xFF);
    out[3] = (uint8_t)((n_raw >> 8) & 0xFF);
    out[4] = (uint8_t)((n_raw >> 16) & 0xFF);
    out[5] = (uint8_t)((n_raw >> 24) & 0xFF);

    BitWriter bw = { out, out_cap, 6, 0, 0 };
    for (int s = 0; s <= max_sym; ) {
        if (clens[s] == 0) {
            int run = 0;
            while (s + run <= max_sym && clens[s + run] == 0 && run < 130) {
                run++;
            }
            if (run >= 3) {
                bw_put(&bw, 31u, 5); /* escape: zero-run */
                bw_put(&bw, (uint32_t)(run - 3), 7);
                s += run;
                continue;
            }
        }
        bw_put(&bw, clens[s], 5);
        s++;
    }
    bw_flush(&bw);

    /* Encode symbol stream */
    for (size_t i = 0; i < n_raw; i++) {
        uint16_t s = raw[i];
        bw_put(&bw, codes[s], clens[s]);
    }
    bw_flush(&bw);

    free(freqs);
    free(clens);
    free(codes);
    return bw.byte_pos;
}

typedef struct {
    const uint8_t *buf;
    size_t len;
    size_t byte_pos;
    uint64_t bit_acc;
    int bit_cnt;
} BitReader;

static inline uint32_t br_get(BitReader *br, int n) {
    while (br->bit_cnt < n) {
        uint8_t b = (br->byte_pos < br->len) ? br->buf[br->byte_pos++] : 0;
        br->bit_acc = (br->bit_acc << 8) | b;
        br->bit_cnt += 8;
    }
    br->bit_cnt -= n;
    return (uint32_t)((br->bit_acc >> br->bit_cnt) & ((1u << n) - 1u));
}

size_t piz_huf_decompress(const uint8_t *comp, size_t comp_len, uint16_t *out, size_t n_raw) {
    if (comp_len < 6) return 0;
    int max_sym = (int)comp[0] | ((int)comp[1] << 8);
    size_t hdr_n = (size_t)comp[2] | ((size_t)comp[3] << 8) | ((size_t)comp[4] << 16) | ((size_t)comp[5] << 24);
    if (hdr_n != n_raw || max_sym >= USHORT_RANGE) return 0;

    uint8_t *clens = (uint8_t *)calloc((size_t)(max_sym + 1), sizeof(uint8_t));
    BitReader br = { comp, comp_len, 6, 0, 0 };

    for (int s = 0; s <= max_sym; ) {
        uint32_t v = br_get(&br, 5);
        if (v == 31u) {
            int run = (int)br_get(&br, 7) + 3;
            for (int k = 0; k < run && s <= max_sym; k++) clens[s++] = 0;
        } else {
            clens[s++] = (uint8_t)v;
        }
    }
    /* Align to byte boundary between header table and bitstream */
    br.bit_cnt = 0;
    br.bit_acc = 0;

    /* Canonical decode tables: first_code[len], sym_offset[len], sorted_syms */
    uint32_t bl_count[HUF_MAX_CLEN + 1] = {0};
    int total_syms = 0;
    for (int s = 0; s <= max_sym; s++) {
        if (clens[s] > 0) {
            bl_count[clens[s]]++;
            total_syms++;
        }
    }

    uint32_t first_code[HUF_MAX_CLEN + 1] = {0};
    int sym_offset[HUF_MAX_CLEN + 1] = {0};
    uint32_t code = 0;
    int offset = 0;
    for (int len = 1; len <= HUF_MAX_CLEN; len++) {
        code = (code + bl_count[len - 1]) << 1;
        first_code[len] = code;
        sym_offset[len] = offset;
        offset += (int)bl_count[len];
    }

    uint16_t *sorted_syms = (uint16_t *)malloc((size_t)(total_syms + 1) * sizeof(uint16_t));
    int fill_off[HUF_MAX_CLEN + 1];
    memcpy(fill_off, sym_offset, sizeof(fill_off));
    for (int s = 0; s <= max_sym; s++) {
        if (clens[s] > 0) {
            sorted_syms[fill_off[clens[s]]++] = (uint16_t)s;
        }
    }

    for (size_t i = 0; i < n_raw; i++) {
        uint32_t c = 0;
        uint16_t decoded = 0;
        for (int len = 1; len <= HUF_MAX_CLEN; len++) {
            c = (c << 1) | br_get(&br, 1);
            if (bl_count[len] > 0 && c >= first_code[len] && (c - first_code[len]) < bl_count[len]) {
                decoded = sorted_syms[sym_offset[len] + (int)(c - first_code[len])];
                break;
            }
        }
        out[i] = decoded;
    }

    free(sorted_syms);
    free(clens);
    return n_raw;
}
