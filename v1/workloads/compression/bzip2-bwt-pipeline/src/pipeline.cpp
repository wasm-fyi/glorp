#include "pipeline.hpp"
#include "bzlib.h"
#include "glorp_shim.h"
#include <string.h>

namespace glorp::bzip2_bench {

Bzip2Pipeline::Bzip2Pipeline() : stats_{0, 0, 0} {}

void *Bzip2Pipeline::bz_alloc_cb(void *opaque, int items, int size) {
    auto *st = static_cast<AllocStats *>(opaque);
    if (items <= 0 || size <= 0) return nullptr;
    size_t bytes = static_cast<size_t>(items) * static_cast<size_t>(size);
    if (st) {
        st->alloc_calls++;
        st->total_bytes += static_cast<uint64_t>(bytes);
    }
    return glorp_malloc(bytes);
}

void Bzip2Pipeline::bz_free_cb(void *opaque, void *addr) {
    auto *st = static_cast<AllocStats *>(opaque);
    if (st && addr) {
        st->free_calls++;
    }
    glorp_free(addr);
}

uint32_t Bzip2Pipeline::inspect_bzip2_stream(const uint8_t *buf, size_t len) {
    /* Every valid bzip2 stream starts with "BZh[1-9]" (0x42, 0x5A, 0x68, '1'..'9')
     * followed immediately by the 48-bit pi block header 0x314159265359. */
    if (len < 14) __builtin_trap();
    if (buf[0] != 'B' || buf[1] != 'Z' || buf[2] != 'h') __builtin_trap();
    if (buf[3] < '1' || buf[3] > '9') __builtin_trap();

    uint32_t hits = 0;
    if (buf[4] == 0x31 && buf[5] == 0x41 && buf[6] == 0x59 &&
        buf[7] == 0x26 && buf[8] == 0x53 && buf[9] == 0x59) {
        hits++;
    }
    /* Mix header level byte and tail bytes into return signature */
    return (hits << 16) ^ (static_cast<uint32_t>(buf[3]) << 8) ^
           static_cast<uint32_t>(buf[len - 1]);
}

SliceResult Bzip2Pipeline::run_streaming_roundtrip(const CorpusSlice &slice) {
    const size_t comp_cap = slice.size + (slice.size / 50u) + 1024u;
    uint8_t *comp_buf = static_cast<uint8_t *>(glorp_malloc(comp_cap));
    uint8_t *decomp_buf = static_cast<uint8_t *>(glorp_malloc(slice.size + 64u));
    if (!comp_buf || !decomp_buf) __builtin_trap();

    /* 1. Streaming compression in 4096-byte input chunks, exercising BWT, MTF,
     *    RLE-90 / RUNA+RUNB zero-run encoding, and 50-symbol multi-table Huffman. */
    bz_stream cstrm{};
    cstrm.bzalloc = &Bzip2Pipeline::bz_alloc_cb;
    cstrm.bzfree = &Bzip2Pipeline::bz_free_cb;
    cstrm.opaque = &stats_;

    if (BZ2_bzCompressInit(&cstrm, slice.block_size_100k, 0, slice.work_factor) != BZ_OK) {
        __builtin_trap();
    }

    size_t in_off = 0;
    size_t out_off = 0;
    const size_t kChunk = 4096u;
    while (in_off < slice.size) {
        size_t take = slice.size - in_off;
        if (take > kChunk) take = kChunk;
        cstrm.next_in = reinterpret_cast<char *>(slice.data + in_off);
        cstrm.avail_in = static_cast<unsigned int>(take);
        in_off += take;

        while (cstrm.avail_in > 0) {
            cstrm.next_out = reinterpret_cast<char *>(comp_buf + out_off);
            cstrm.avail_out = static_cast<unsigned int>(comp_cap - out_off);
            int rc = BZ2_bzCompress(&cstrm, BZ_RUN);
            if (rc != BZ_RUN_OK) __builtin_trap();
            out_off = static_cast<size_t>(
                reinterpret_cast<uint8_t *>(cstrm.next_out) - comp_buf);
        }
    }

    for (;;) {
        cstrm.next_in = nullptr;
        cstrm.avail_in = 0;
        cstrm.next_out = reinterpret_cast<char *>(comp_buf + out_off);
        cstrm.avail_out = static_cast<unsigned int>(comp_cap - out_off);
        int rc = BZ2_bzCompress(&cstrm, BZ_FINISH);
        out_off = static_cast<size_t>(
            reinterpret_cast<uint8_t *>(cstrm.next_out) - comp_buf);
        if (rc == BZ_STREAM_END) break;
        if (rc != BZ_FINISH_OK) __builtin_trap();
    }

    if (BZ2_bzCompressEnd(&cstrm) != BZ_OK) __builtin_trap();
    const size_t comp_size = out_off;
    const uint32_t magic_sig = inspect_bzip2_stream(comp_buf, comp_size);

    /* 2. Streaming decompression in 2048-byte input chunks (testing both normal
     *    and low-memory small=1 inverse BWT paths). */
    bz_stream dstrm{};
    dstrm.bzalloc = &Bzip2Pipeline::bz_alloc_cb;
    dstrm.bzfree = &Bzip2Pipeline::bz_free_cb;
    dstrm.opaque = &stats_;

    if (BZ2_bzDecompressInit(&dstrm, 0, slice.small_decomp) != BZ_OK) {
        __builtin_trap();
    }

    size_t cin_off = 0;
    size_t dout_off = 0;
    const size_t kDecompChunk = 2048u;
    int drc = BZ_OK;
    while (drc != BZ_STREAM_END) {
        if (dstrm.avail_in == 0 && cin_off < comp_size) {
            size_t take = comp_size - cin_off;
            if (take > kDecompChunk) take = kDecompChunk;
            dstrm.next_in = reinterpret_cast<char *>(comp_buf + cin_off);
            dstrm.avail_in = static_cast<unsigned int>(take);
            cin_off += take;
        }
        dstrm.next_out = reinterpret_cast<char *>(decomp_buf + dout_off);
        dstrm.avail_out = static_cast<unsigned int>(slice.size + 64u - dout_off);
        drc = BZ2_bzDecompress(&dstrm);
        dout_off = static_cast<size_t>(
            reinterpret_cast<uint8_t *>(dstrm.next_out) - decomp_buf);
        if (drc != BZ_OK && drc != BZ_STREAM_END) __builtin_trap();
    }

    if (BZ2_bzDecompressEnd(&dstrm) != BZ_OK) __builtin_trap();

    /* 3. Strict byte-for-byte round-trip verification */
    if (dout_off != slice.size) __builtin_trap();
    if (memcmp(slice.data, decomp_buf, slice.size) != 0) __builtin_trap();

    SliceResult res{};
    res.raw_size = slice.size;
    res.compressed_size = comp_size;
    res.compressed_digest = glorp_fnv1a64_bytes(glorp_fnv1a64_init(), comp_buf, comp_size);
    res.roundtrip_digest = glorp_fnv1a64_bytes(glorp_fnv1a64_init(), decomp_buf, dout_off);
    res.block_magic_hits = magic_sig;

    glorp_free(decomp_buf);
    glorp_free(comp_buf);
    return res;
}

SliceResult Bzip2Pipeline::run_multiblock_roundtrip(const CorpusSet &corpora) {
    /* Concatenate all 4 corpora (> 120 KB) so blockSize100k=1 splits into multiple
     * independent BWT blocks within a single bzip2 stream and combines block CRCs. */
    size_t total = 0;
    for (size_t i = 0; i < corpora.count; ++i) {
        total += corpora.slices[i].size;
    }

    uint8_t *combined = static_cast<uint8_t *>(glorp_malloc(total));
    size_t comp_cap = total + (total / 50u) + 2048u;
    uint8_t *comp_buf = static_cast<uint8_t *>(glorp_malloc(comp_cap));
    uint8_t *decomp_buf = static_cast<uint8_t *>(glorp_malloc(total + 64u));
    if (!combined || !comp_buf || !decomp_buf) __builtin_trap();

    size_t off = 0;
    for (size_t i = 0; i < corpora.count; ++i) {
        memcpy(combined + off, corpora.slices[i].data, corpora.slices[i].size);
        off += corpora.slices[i].size;
    }

    unsigned int dest_len = static_cast<unsigned int>(comp_cap);
    int rc = BZ2_bzBuffToBuffCompress(
        reinterpret_cast<char *>(comp_buf), &dest_len,
        reinterpret_cast<char *>(combined), static_cast<unsigned int>(total),
        1, 0, 30);
    if (rc != BZ_OK) __builtin_trap();

    const uint32_t magic_sig = inspect_bzip2_stream(comp_buf, dest_len);

    unsigned int raw_len = static_cast<unsigned int>(total + 64u);
    rc = BZ2_bzBuffToBuffDecompress(
        reinterpret_cast<char *>(decomp_buf), &raw_len,
        reinterpret_cast<char *>(comp_buf), dest_len,
        0, 0);
    if (rc != BZ_OK) __builtin_trap();
    if (raw_len != total) __builtin_trap();
    if (memcmp(combined, decomp_buf, total) != 0) __builtin_trap();

    SliceResult res{};
    res.raw_size = total;
    res.compressed_size = dest_len;
    res.compressed_digest = glorp_fnv1a64_bytes(glorp_fnv1a64_init(), comp_buf, dest_len);
    res.roundtrip_digest = glorp_fnv1a64_bytes(glorp_fnv1a64_init(), decomp_buf, raw_len);
    res.block_magic_hits = magic_sig;

    glorp_free(decomp_buf);
    glorp_free(comp_buf);
    glorp_free(combined);
    return res;
}

}  // namespace glorp::bzip2_bench
