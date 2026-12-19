#include "blosc2_codec.hpp"
#include "simd_shuffle.hpp"

extern "C" {
#include "glorp_shim.h"
#include "lz4.h"
#include "lz4hc.h"
#include "xxhash.h"
}

#include <string.h>

namespace blosc2 {

static inline void write_u32_le(uint8_t* p, uint32_t v) {
    p[0] = static_cast<uint8_t>(v & 0xffu);
    p[1] = static_cast<uint8_t>((v >> 8) & 0xffu);
    p[2] = static_cast<uint8_t>((v >> 16) & 0xffu);
    p[3] = static_cast<uint8_t>((v >> 24) & 0xffu);
}

static inline uint32_t read_u32_le(const uint8_t* p) {
    return static_cast<uint32_t>(p[0]) |
           (static_cast<uint32_t>(p[1]) << 8) |
           (static_cast<uint32_t>(p[2]) << 16) |
           (static_cast<uint32_t>(p[3]) << 24);
}

static inline void write_u64_le(uint8_t* p, uint64_t v) {
    write_u32_le(p, static_cast<uint32_t>(v & 0xffffffffu));
    write_u32_le(p + 4, static_cast<uint32_t>(v >> 32));
}

static inline uint64_t read_u64_le(const uint8_t* p) {
    return static_cast<uint64_t>(read_u32_le(p)) |
           (static_cast<uint64_t>(read_u32_le(p + 4)) << 32);
}

// ============================================================================
// Embedded Fast BloscLZ-style Hash-Match Block Compressor / Decompressor
// Format: sequence of tokens:
//   - Literal run: [0x00..0x7F] -> (tok + 1) raw bytes follow
//   - Match:       [0x80..0xFF] -> matchlen = (tok & 0x3F) + 4 (if bit6 set: +extra byte),
//                  followed by 16-bit LE distance (1..65535)
// ============================================================================
static int32_t blosclz_compress(const uint8_t* src, size_t src_len, uint8_t* dst, size_t dst_cap) {
    if (src_len == 0) return 0;
    if (dst_cap < src_len + 16) return -1;

    static constexpr size_t HTAB_BITS = 12;
    static constexpr size_t HTAB_SIZE = 1u << HTAB_BITS;
    uint16_t htab[HTAB_SIZE];
    memset(htab, 0, sizeof(htab));

    size_t ip = 0;
    size_t anchor = 0;
    size_t op = 0;
    const size_t limit = (src_len > 12) ? (src_len - 12) : 0;

    auto emit_literals = [&](size_t start, size_t len) -> bool {
        while (len > 0) {
            size_t chunk = (len > 128) ? 128 : len;
            if (op + 1 + chunk > dst_cap) return false;
            dst[op++] = static_cast<uint8_t>(chunk - 1);
            memcpy(dst + op, src + start, chunk);
            op += chunk;
            start += chunk;
            len -= chunk;
        }
        return true;
    };

    while (ip < limit) {
        uint32_t seq = read_u32_le(src + ip);
        uint32_t h = (seq * 2654435761u) >> (32 - HTAB_BITS);
        size_t ref = htab[h];
        htab[h] = static_cast<uint16_t>(ip);

        if (ref < ip && (ip - ref) <= 65535 && read_u32_le(src + ref) == seq) {
            // Extend match
            size_t mlen = 4;
            const size_t max_mlen = (src_len - ip < 318) ? (src_len - ip) : 318;
            while (mlen < max_mlen && src[ref + mlen] == src[ip + mlen]) {
                ++mlen;
            }
            if (ip > anchor) {
                if (!emit_literals(anchor, ip - anchor)) return -1;
            }
            uint32_t dist = static_cast<uint32_t>(ip - ref);
            if (mlen - 4 < 64) {
                if (op + 3 > dst_cap) return -1;
                dst[op++] = static_cast<uint8_t>(0x80u | (mlen - 4));
            } else {
                if (op + 4 > dst_cap) return -1;
                dst[op++] = 0xC0u | 63u;
                dst[op++] = static_cast<uint8_t>(mlen - 4 - 63);
            }
            dst[op++] = static_cast<uint8_t>(dist & 0xffu);
            dst[op++] = static_cast<uint8_t>((dist >> 8) & 0xffu);
            ip += mlen;
            anchor = ip;
        } else {
            ++ip;
        }
    }

    if (src_len > anchor) {
        if (!emit_literals(anchor, src_len - anchor)) return -1;
    }
    return static_cast<int32_t>(op);
}

static int32_t blosclz_decompress(const uint8_t* src, size_t src_len, uint8_t* dst, size_t dst_cap) {
    size_t ip = 0;
    size_t op = 0;
    while (ip < src_len) {
        uint8_t tok = src[ip++];
        if ((tok & 0x80u) == 0) {
            size_t len = static_cast<size_t>(tok) + 1;
            if (ip + len > src_len || op + len > dst_cap) return -1;
            memcpy(dst + op, src + ip, len);
            ip += len;
            op += len;
        } else {
            size_t mlen = static_cast<size_t>(tok & 0x3Fu) + 4;
            if ((tok & 0x40u) != 0) {
                if (ip >= src_len) return -1;
                mlen += src[ip++];
            }
            if (ip + 2 > src_len) return -1;
            size_t dist = static_cast<size_t>(src[ip]) | (static_cast<size_t>(src[ip + 1]) << 8);
            ip += 2;
            if (dist == 0 || dist > op || op + mlen > dst_cap) return -1;
            // Byte-wise copy handles overlapping RLE matches accurately
            size_t ref = op - dist;
            for (size_t k = 0; k < mlen; ++k) {
                dst[op++] = dst[ref + k];
            }
        }
    }
    return static_cast<int32_t>(op);
}

// ============================================================================
// Multi-Filter Pipeline Execution (Forward & Backward)
// ============================================================================
static const uint8_t* apply_forward_filters(
    const CompressParams& params,
    const uint8_t* src,
    size_t bsize,
    uint8_t* buf_a,
    uint8_t* buf_b,
    uint8_t* scratch
) {
    const uint8_t* cur = src;
    uint8_t* dst = buf_a;
    bool use_a = true;

    for (int f = 0; f < BLOSC2_MAX_FILTERS; ++f) {
        uint8_t fid = params.filters[f];
        if (fid == FILTER_NONE) continue;
        dst = use_a ? buf_a : buf_b;
        switch (fid) {
            case FILTER_TRUNC_PREC:
                trunc_prec_f32_simd128(bsize, params.filters_meta[f], cur, dst);
                break;
            case FILTER_DELTA:
                delta_encode_simd128(params.typesize, bsize, cur, dst);
                break;
            case FILTER_SHUFFLE:
                shuffle_simd128(params.typesize, bsize, cur, dst);
                break;
            case FILTER_BITSHUFFLE:
                bitshuffle_simd128(params.typesize, bsize, cur, dst, scratch);
                break;
            default:
                memcpy(dst, cur, bsize);
                break;
        }
        cur = dst;
        use_a = !use_a;
    }
    return cur;
}

static void apply_backward_filters(
    const ChunkHeader& hdr,
    const uint8_t* src,
    size_t bsize,
    uint8_t* final_dst,
    uint8_t* buf_a,
    uint8_t* buf_b,
    uint8_t* scratch
) {
    // Count active filters in reverse order
    int active[BLOSC2_MAX_FILTERS];
    int nactive = 0;
    for (int f = BLOSC2_MAX_FILTERS - 1; f >= 0; --f) {
        if (hdr.filters[f] != FILTER_NONE && hdr.filters[f] != FILTER_TRUNC_PREC) {
            active[nactive++] = f;
        }
    }
    if (nactive == 0) {
        if (src != final_dst) memcpy(final_dst, src, bsize);
        return;
    }

    const uint8_t* cur = src;
    bool use_a = true;
    for (int i = 0; i < nactive; ++i) {
        uint8_t fid = hdr.filters[active[i]];
        uint8_t* dst = (i == nactive - 1) ? final_dst : (use_a ? buf_a : buf_b);
        switch (fid) {
            case FILTER_BITSHUFFLE:
                bitunshuffle_simd128(hdr.typesize, bsize, cur, dst, scratch);
                break;
            case FILTER_SHUFFLE:
                unshuffle_simd128(hdr.typesize, bsize, cur, dst);
                break;
            case FILTER_DELTA:
                delta_decode_simd128(hdr.typesize, bsize, cur, dst);
                break;
            default:
                memcpy(dst, cur, bsize);
                break;
        }
        cur = dst;
        use_a = !use_a;
    }
}

static int32_t compress_stream(
    CodecId codec,
    int clevel,
    const uint8_t* in,
    size_t in_len,
    uint8_t* out,
    size_t out_cap
) {
    if (in_len == 0) return 0;
    switch (codec) {
        case CODEC_LZ4:
            return LZ4_compress_default(
                reinterpret_cast<const char*>(in),
                reinterpret_cast<char*>(out),
                static_cast<int>(in_len),
                static_cast<int>(out_cap)
            );
        case CODEC_LZ4HC:
            return LZ4_compress_HC(
                reinterpret_cast<const char*>(in),
                reinterpret_cast<char*>(out),
                static_cast<int>(in_len),
                static_cast<int>(out_cap),
                clevel
            );
        case CODEC_BLOSCLZ:
        default:
            return blosclz_compress(in, in_len, out, out_cap);
    }
}

static int32_t decompress_stream(
    CodecId codec,
    const uint8_t* in,
    size_t in_len,
    uint8_t* out,
    size_t expected_out_len
) {
    if (expected_out_len == 0) return 0;
    switch (codec) {
        case CODEC_LZ4:
        case CODEC_LZ4HC:
            return LZ4_decompress_safe(
                reinterpret_cast<const char*>(in),
                reinterpret_cast<char*>(out),
                static_cast<int>(in_len),
                static_cast<int>(expected_out_len)
            );
        case CODEC_BLOSCLZ:
        default:
            return blosclz_decompress(in, in_len, out, expected_out_len);
    }
}

int32_t compress_chunk(
    const CompressParams& params,
    const void* src,
    size_t nbytes,
    void* dst,
    size_t dst_capacity
) {
    if (nbytes == 0 || params.typesize == 0 || params.blocksize == 0) return -1;
    const size_t nblocks = (nbytes + params.blocksize - 1) / params.blocksize;
    const size_t bstarts_bytes = nblocks * sizeof(uint32_t);
    if (dst_capacity < BLOSC2_EXTENDED_HEADER_LENGTH + bstarts_bytes + 8) return -1;

    uint8_t* out = static_cast<uint8_t*>(dst);
    const uint8_t* in = static_cast<const uint8_t*>(src);

    ChunkHeader hdr{};
    hdr.version = BLOSC2_VERSION_FORMAT;
    hdr.versionlz = 1;
    hdr.typesize = params.typesize;
    hdr.nbytes = static_cast<uint32_t>(nbytes);
    hdr.blocksize = params.blocksize;
    hdr.codec = static_cast<uint8_t>(params.codec);
    hdr.codec_meta = static_cast<uint8_t>(params.clevel);
    hdr.flags = params.split_streams ? FLAG_SPLIT_BLOCKS : 0;
    for (int f = 0; f < BLOSC2_MAX_FILTERS; ++f) {
        hdr.filters[f] = params.filters[f];
        hdr.filters_meta[f] = params.filters_meta[f];
        if (params.filters[f] == FILTER_SHUFFLE) hdr.flags |= FLAG_DOSHUFFLE;
        if (params.filters[f] == FILTER_BITSHUFFLE) hdr.flags |= FLAG_DOBITSHUFFLE;
        if (params.filters[f] == FILTER_DELTA) hdr.flags |= FLAG_DODELTA;
    }

    // Allocate reusable block filter scratch buffers from glorp resettable heap
    const size_t scratch_sz = params.blocksize + 64;
    uint8_t* buf_a = static_cast<uint8_t*>(glorp_malloc(scratch_sz));
    uint8_t* buf_b = static_cast<uint8_t*>(glorp_malloc(scratch_sz));
    uint8_t* scratch = static_cast<uint8_t*>(glorp_malloc(scratch_sz));
    if (!buf_a || !buf_b || !scratch) return -1;

    uint8_t* bstarts_ptr = out + BLOSC2_EXTENDED_HEADER_LENGTH;
    size_t write_pos = BLOSC2_EXTENDED_HEADER_LENGTH + bstarts_bytes;

    for (size_t b = 0; b < nblocks; ++b) {
        const size_t off = b * params.blocksize;
        const size_t bsize = (off + params.blocksize <= nbytes) ? params.blocksize : (nbytes - off);
        write_u32_le(bstarts_ptr + b * 4, static_cast<uint32_t>(write_pos));

        const uint8_t* filtered = apply_forward_filters(params, in + off, bsize, buf_a, buf_b, scratch);

        const size_t nstreams = (params.split_streams && (bsize % params.typesize == 0)) ? params.typesize : 1;
        const size_t stream_len = bsize / nstreams;

        for (size_t s = 0; s < nstreams; ++s) {
            if (write_pos + 4 + stream_len > dst_capacity - 8) {
                glorp_free(scratch);
                glorp_free(buf_b);
                glorp_free(buf_a);
                return -1;
            }
            const uint8_t* s_in = filtered + s * stream_len;
            const size_t avail = dst_capacity - 8 - (write_pos + 4);
            int32_t csize = compress_stream(
                params.codec,
                params.clevel,
                s_in,
                stream_len,
                out + write_pos + 4,
                avail
            );
            // If incompressible (csize <= 0 or >= stream_len), store uncompressed stream (marked with high bit)
            if (csize <= 0 || static_cast<size_t>(csize) >= stream_len) {
                write_u32_le(out + write_pos, static_cast<uint32_t>(stream_len) | 0x80000000u);
                memcpy(out + write_pos + 4, s_in, stream_len);
                write_pos += 4 + stream_len;
            } else {
                write_u32_le(out + write_pos, static_cast<uint32_t>(csize));
                write_pos += 4 + static_cast<size_t>(csize);
            }
        }
    }

    glorp_free(scratch);
    glorp_free(buf_b);
    glorp_free(buf_a);

    hdr.cbytes = static_cast<uint32_t>(write_pos + 8);
    memcpy(out, &hdr, BLOSC2_EXTENDED_HEADER_LENGTH);

    // Append 8-byte XXH64 integrity checksum covering header + offsets + all compressed streams
    uint64_t digest = XXH64(out, write_pos, 0x9e3779b97f4a7c15ULL);
    write_u64_le(out + write_pos, digest);

    return static_cast<int32_t>(write_pos + 8);
}

int32_t decompress_chunk(
    const void* src,
    size_t src_size,
    void* dst,
    size_t dst_capacity
) {
    if (src_size < BLOSC2_EXTENDED_HEADER_LENGTH + 8) return -1;
    const uint8_t* in = static_cast<const uint8_t*>(src);
    uint8_t* out = static_cast<uint8_t*>(dst);

    ChunkHeader hdr{};
    memcpy(&hdr, in, BLOSC2_EXTENDED_HEADER_LENGTH);
    if (hdr.version != BLOSC2_VERSION_FORMAT || hdr.cbytes != src_size || hdr.nbytes > dst_capacity) {
        return -1;
    }

    // Verify XXH64 integrity trailer before decoding
    const size_t payload_end = src_size - 8;
    const uint64_t expected_hash = read_u64_le(in + payload_end);
    const uint64_t actual_hash = XXH64(in, payload_end, 0x9e3779b97f4a7c15ULL);
    if (expected_hash != actual_hash) return -2;

    const size_t nblocks = (hdr.nbytes + hdr.blocksize - 1) / hdr.blocksize;
    const uint8_t* bstarts_ptr = in + BLOSC2_EXTENDED_HEADER_LENGTH;
    const bool split_streams = (hdr.flags & FLAG_SPLIT_BLOCKS) != 0;

    const size_t scratch_sz = hdr.blocksize + 64;
    uint8_t* decomp_blk = static_cast<uint8_t*>(glorp_malloc(scratch_sz));
    uint8_t* buf_a = static_cast<uint8_t*>(glorp_malloc(scratch_sz));
    uint8_t* buf_b = static_cast<uint8_t*>(glorp_malloc(scratch_sz));
    uint8_t* scratch = static_cast<uint8_t*>(glorp_malloc(scratch_sz));
    if (!decomp_blk || !buf_a || !buf_b || !scratch) return -3;

    for (size_t b = 0; b < nblocks; ++b) {
        const size_t off = b * hdr.blocksize;
        const size_t bsize = (off + hdr.blocksize <= hdr.nbytes) ? hdr.blocksize : (hdr.nbytes - off);
        size_t read_pos = read_u32_le(bstarts_ptr + b * 4);
        const size_t nstreams = (split_streams && (bsize % hdr.typesize == 0)) ? hdr.typesize : 1;
        const size_t stream_len = bsize / nstreams;

        for (size_t s = 0; s < nstreams; ++s) {
            if (read_pos + 4 > payload_end) return -4;
            const uint32_t tag = read_u32_le(in + read_pos);
            read_pos += 4;
            const bool raw = (tag & 0x80000000u) != 0;
            const size_t csize = tag & 0x7fffffffu;
            if (read_pos + csize > payload_end) return -5;

            if (raw) {
                if (csize != stream_len) return -6;
                memcpy(decomp_blk + s * stream_len, in + read_pos, stream_len);
            } else {
                int32_t dsize = decompress_stream(
                    static_cast<CodecId>(hdr.codec),
                    in + read_pos,
                    csize,
                    decomp_blk + s * stream_len,
                    stream_len
                );
                if (dsize != static_cast<int32_t>(stream_len)) return -7;
            }
            read_pos += csize;
        }

        apply_backward_filters(hdr, decomp_blk, bsize, out + off, buf_a, buf_b, scratch);
    }

    glorp_free(scratch);
    glorp_free(buf_b);
    glorp_free(buf_a);
    glorp_free(decomp_blk);

    return static_cast<int32_t>(hdr.nbytes);
}

} // namespace blosc2
