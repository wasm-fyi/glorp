#include "corpus.hpp"
#include "glorp_shim.h"

namespace glorp::bzip2_bench {

namespace {

class ByteWriter {
public:
    ByteWriter(uint8_t *buf, size_t cap) : buf_(buf), cap_(cap), pos_(0) {}

    void put(uint8_t b) {
        if (pos_ < cap_) buf_[pos_++] = b;
    }

    void put_str(const char *s) {
        while (*s && pos_ < cap_) {
            buf_[pos_++] = static_cast<uint8_t>(*s++);
        }
    }

    void put_u32(uint32_t v) {
        char tmp[12];
        size_t n = 0;
        if (v == 0) {
            tmp[n++] = '0';
        } else {
            while (v > 0) {
                tmp[n++] = static_cast<char>('0' + (v % 10u));
                v /= 10u;
            }
        }
        while (n > 0 && pos_ < cap_) {
            buf_[pos_++] = static_cast<uint8_t>(tmp[--n]);
        }
    }

    void put_hex32(uint32_t v) {
        static const char kHex[] = "0123456789abcdef";
        for (int shift = 28; shift >= 0 && pos_ < cap_; shift -= 4) {
            buf_[pos_++] = static_cast<uint8_t>(kHex[(v >> shift) & 0xFu]);
        }
    }

    void put_repeat(uint8_t b, size_t n) {
        for (size_t i = 0; i < n && pos_ < cap_; ++i) {
            buf_[pos_++] = b;
        }
    }

    size_t size() const { return pos_; }
    size_t remaining() const { return cap_ - pos_; }

private:
    uint8_t *buf_;
    size_t cap_;
    size_t pos_;
};

uint8_t *gen_telemetry_logs(size_t target_bytes, size_t &out_size) {
    uint8_t *buf = static_cast<uint8_t *>(glorp_malloc(target_bytes));
    if (!buf) __builtin_trap();

    static const char *const kServices[] = {
        "ingress-proxy", "bwt-indexer", "storage-compactor",
        "metrics-collector", "auth-verifier", "query-planner",
        "cache-evictor", "replication-relay"
    };
    static const char *const kEndpoints[] = {
        "/v1/blocks/compress", "/v1/blocks/verify", "/v1/metrics/ingest",
        "/v1/catalog/sync", "/v1/streams/flush", "/v1/health/ready"
    };
    static const char *const kLevels[] = {"INFO", "INFO", "INFO", "WARN", "DEBUG", "ERROR"};

    ByteWriter w(buf, target_bytes);
    uint64_t rng = 0xB2192026CAFEBABEULL;
    uint32_t ts_sec = 1765000000u;

    for (uint32_t seq = 0; w.remaining() > 140; ++seq) {
        uint64_t r1 = glorp_splitmix64(&rng);
        uint64_t r2 = glorp_splitmix64(&rng);
        ts_sec += static_cast<uint32_t>((r1 & 3u) + 1u);

        w.put_str("{\"ts\":");
        w.put_u32(ts_sec);
        w.put_str(",\"seq\":");
        w.put_u32(seq);
        w.put_str(",\"lvl\":\"");
        w.put_str(kLevels[r1 % 6u]);
        w.put_str("\",\"svc\":\"");
        w.put_str(kServices[(r1 >> 8) & 7u]);
        w.put_str("\",\"path\":\"");
        w.put_str(kEndpoints[(r1 >> 16) % 6u]);
        w.put_str("\",\"lat_us\":");
        w.put_u32(static_cast<uint32_t>(120u + (r2 % 9400u)));
        w.put_str(",\"bytes\":");
        w.put_u32(static_cast<uint32_t>(256u + ((r2 >> 16) & 0x3FFFu)));
        w.put_str(",\"trace\":\"");
        w.put_hex32(static_cast<uint32_t>(r2 >> 32));
        w.put_str("\"}\n");
    }

    out_size = w.size();
    return buf;
}

uint8_t *gen_structured_source(size_t target_bytes, size_t &out_size) {
    uint8_t *buf = static_cast<uint8_t *>(glorp_malloc(target_bytes));
    if (!buf) __builtin_trap();

    static const char *const kOps[] = {
        "bwt_rank_step", "mtf_promote_sym", "rle90_emit_run",
        "huff_select_table", "crc32_accumulate", "suffix_bucket_sort",
        "bitstream_align", "selector_delta_code"
    };
    static const char *const kVars[] = {
        "block_ptr", "mtf_head", "zero_run_len", "table_cost",
        "sym_freq", "code_bits", "orig_ptr", "window_crc"
    };

    ByteWriter w(buf, target_bytes);
    uint64_t rng = 0x50A2CE0012345678ULL;

    for (uint32_t fn = 0; w.remaining() > 260; ++fn) {
        uint64_t r = glorp_splitmix64(&rng);
        w.put_str("static uint32_t ");
        w.put_str(kOps[fn & 7u]);
        w.put_str("_pass_");
        w.put_u32(fn);
        w.put_str("(const uint8_t *src, size_t len) {\n");
        w.put_repeat(' ', 4);
        w.put_str("uint32_t acc = 0x");
        w.put_hex32(static_cast<uint32_t>(r));
        w.put_str("u;\n");

        uint32_t stmts = 3u + static_cast<uint32_t>((r >> 32) & 3u);
        for (uint32_t s = 0; s < stmts && w.remaining() > 110; ++s) {
            uint64_t r2 = glorp_splitmix64(&rng);
            w.put_repeat(' ', 4u + ((s & 1u) * 4u));
            w.put_str(kVars[(r2 >> 4) & 7u]);
            w.put_str(" ^= (acc << ");
            w.put_u32(static_cast<uint32_t>((r2 & 7u) + 1u));
            w.put_str(") + src[");
            w.put_u32(static_cast<uint32_t>((r2 >> 12) & 0xFFu));
            w.put_str("];\n");
        }
        w.put_repeat(' ', 4);
        w.put_str("return acc ^ (uint32_t)len;\n}\n\n");
    }

    out_size = w.size();
    return buf;
}

uint8_t *gen_genomic_motifs(size_t target_bytes, size_t &out_size) {
    uint8_t *buf = static_cast<uint8_t *>(glorp_malloc(target_bytes));
    if (!buf) __builtin_trap();

    static const char kBases[4] = {'A', 'C', 'G', 'T'};
    static const char *const kMotifs[] = {
        "GATTACACAGTAGCTAGC", "CGTACGTAGCTAGCTAAA",
        "TTAGGCTTAGGCTTAGGC", "ATGCCCGGGAAATTTCCC",
        "GGGGCCCCAAAATTTTGG", "CGATCGATCGATCGATCG",
        "AAAAAAAAAAAAAAAAAA", "CTAGCATGCATGCATGCA"
    };

    ByteWriter w(buf, target_bytes);
    uint64_t rng = 0xD1A05E00F00DBABEULL;
    uint32_t contig = 1u;

    while (w.remaining() > 96) {
        uint64_t r = glorp_splitmix64(&rng);
        if ((r & 31u) == 0u) {
            w.put_str(">contig_");
            w.put_u32(contig++);
            w.put('\n');
        }
        /* Emit 60-base line with repeated motifs and point mutations */
        size_t line_len = 0;
        while (line_len < 60 && w.remaining() > 2) {
            uint64_t r2 = glorp_splitmix64(&rng);
            if ((r2 & 3u) != 0u) {
                const char *m = kMotifs[(r2 >> 8) & 7u];
                for (size_t k = 0; m[k] && line_len < 60 && w.remaining() > 2; ++k) {
                    uint8_t ch = static_cast<uint8_t>(m[k]);
                    if (((r2 >> (16 + (k & 15))) & 31u) == 0u) {
                        ch = static_cast<uint8_t>(kBases[(k + static_cast<size_t>(r2)) & 3u]);
                    }
                    w.put(ch);
                    ++line_len;
                }
            } else {
                w.put(static_cast<uint8_t>(kBases[r2 & 3u]));
                ++line_len;
            }
        }
        w.put('\n');
    }

    out_size = w.size();
    return buf;
}

uint8_t *gen_mixed_binary_frames(size_t target_bytes, size_t &out_size) {
    uint8_t *buf = static_cast<uint8_t *>(glorp_malloc(target_bytes));
    if (!buf) __builtin_trap();

    ByteWriter w(buf, target_bytes);
    uint64_t rng = 0xF2A3E001DEADBEEFULL;

    for (uint32_t frame = 0; w.remaining() > 128; ++frame) {
        uint64_t r = glorp_splitmix64(&rng);
        /* 8-byte structured header */
        w.put(0xB2);
        w.put(0x5A);
        w.put(static_cast<uint8_t>((frame >> 8) & 0xFFu));
        w.put(static_cast<uint8_t>(frame & 0xFFu));
        uint8_t kind = static_cast<uint8_t>(r & 3u);
        w.put(kind);
        w.put(static_cast<uint8_t>((r >> 8) & 0x0Fu));
        w.put(0x00);
        w.put(0xFF);

        if (kind == 0u) {
            /* Long zero / constant runs to exercise RLE-90 and RUNA/RUNB */
            w.put_repeat(0x00, 16u + static_cast<size_t>((r >> 16) & 63u));
            w.put_repeat(static_cast<uint8_t>((r >> 24) & 0xFFu), 8u + static_cast<size_t>((r >> 32) & 15u));
        } else if (kind == 1u) {
            /* Smoothly varying delta-coded waveform */
            uint8_t v = static_cast<uint8_t>(r >> 16);
            for (size_t i = 0; i < 64 && w.remaining() > 0; ++i) {
                v = static_cast<uint8_t>(v + ((i & 7u) < 4u ? 3u : 254u));
                w.put(v);
            }
        } else if (kind == 2u) {
            /* Repeated 4-byte structured records */
            uint8_t rec[4] = {
                static_cast<uint8_t>((r >> 16) & 0x3Fu),
                static_cast<uint8_t>((r >> 24) & 0x3Fu),
                static_cast<uint8_t>((r >> 32) & 0x3Fu),
                static_cast<uint8_t>((r >> 40) & 0x3Fu)
            };
            for (size_t i = 0; i < 16 && w.remaining() >= 4; ++i) {
                w.put(rec[0]);
                w.put(rec[1]);
                w.put(static_cast<uint8_t>(rec[2] ^ (i & 3u)));
                w.put(rec[3]);
            }
        } else {
            /* Short high-entropy slice to trigger Huffman table switching */
            for (size_t i = 0; i < 32 && w.remaining() > 0; ++i) {
                uint64_t r2 = glorp_splitmix64(&rng);
                w.put(static_cast<uint8_t>(r2));
            }
        }
    }

    out_size = w.size();
    return buf;
}

}  // namespace

CorpusSet build_corpora() {
    CorpusSet set{};
    set.count = 4;

    set.slices[0].name = "telemetry-json";
    set.slices[0].data = gen_telemetry_logs(40960, set.slices[0].size);
    set.slices[0].block_size_100k = 1;
    set.slices[0].work_factor = 30;
    set.slices[0].small_decomp = 0;

    set.slices[1].name = "structured-source";
    set.slices[1].data = gen_structured_source(32768, set.slices[1].size);
    set.slices[1].block_size_100k = 2;
    set.slices[1].work_factor = 50;
    set.slices[1].small_decomp = 0;

    set.slices[2].name = "genomic-motifs";
    set.slices[2].data = gen_genomic_motifs(28672, set.slices[2].size);
    set.slices[2].block_size_100k = 1;
    set.slices[2].work_factor = 15;
    set.slices[2].small_decomp = 1;

    set.slices[3].name = "binary-frames";
    set.slices[3].data = gen_mixed_binary_frames(24576, set.slices[3].size);
    set.slices[3].block_size_100k = 1;
    set.slices[3].work_factor = 30;
    set.slices[3].small_decomp = 0;

    return set;
}

}  // namespace glorp::bzip2_bench
