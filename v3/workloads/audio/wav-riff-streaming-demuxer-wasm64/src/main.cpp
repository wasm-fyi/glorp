#include "wav_demux.hpp"
#include "glorp_shim.h"

#define DR_WAV_NO_STDIO
#include "dr_wav.h"

#include <math.h>
#include <stdint.h>
#include <string.h>

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }

namespace {

struct ByteWriter {
    uint8_t *buf;
    size_t cap;
    size_t len;
    bool be;

    void push_u8(uint8_t v) {
        if (len < cap) buf[len] = v;
        len++;
    }
    void push_fourcc(const char *s) {
        for (int i = 0; i < 4; i++) push_u8((uint8_t)s[i]);
    }
    void push_u16(uint16_t v) {
        if (be) {
            push_u8((uint8_t)(v >> 8));
            push_u8((uint8_t)(v & 0xFF));
        } else {
            push_u8((uint8_t)(v & 0xFF));
            push_u8((uint8_t)(v >> 8));
        }
    }
    void push_u32(uint32_t v) {
        if (be) {
            push_u8((uint8_t)(v >> 24));
            push_u8((uint8_t)((v >> 16) & 0xFF));
            push_u8((uint8_t)((v >> 8) & 0xFF));
            push_u8((uint8_t)(v & 0xFF));
        } else {
            push_u8((uint8_t)(v & 0xFF));
            push_u8((uint8_t)((v >> 8) & 0xFF));
            push_u8((uint8_t)((v >> 16) & 0xFF));
            push_u8((uint8_t)(v >> 24));
        }
    }
    void push_i24(int32_t v) {
        uint32_t u = (uint32_t)v;
        if (be) {
            push_u8((uint8_t)((u >> 16) & 0xFF));
            push_u8((uint8_t)((u >> 8) & 0xFF));
            push_u8((uint8_t)(u & 0xFF));
        } else {
            push_u8((uint8_t)(u & 0xFF));
            push_u8((uint8_t)((u >> 8) & 0xFF));
            push_u8((uint8_t)((u >> 16) & 0xFF));
        }
    }
    void push_bytes(const void *p, size_t n) {
        const uint8_t *b = (const uint8_t *)p;
        for (size_t i = 0; i < n; i++) push_u8(b[i]);
    }
    void patch_u32(size_t off, uint32_t v) {
        if (be) {
            buf[off + 0] = (uint8_t)(v >> 24);
            buf[off + 1] = (uint8_t)((v >> 16) & 0xFF);
            buf[off + 2] = (uint8_t)((v >> 8) & 0xFF);
            buf[off + 3] = (uint8_t)(v & 0xFF);
        } else {
            buf[off + 0] = (uint8_t)(v & 0xFF);
            buf[off + 1] = (uint8_t)((v >> 8) & 0xFF);
            buf[off + 2] = (uint8_t)((v >> 16) & 0xFF);
            buf[off + 3] = (uint8_t)(v >> 24);
        }
    }
};

struct StreamSpec {
    bool big_endian;
    bool ieee_float;
    bool extensible;
    uint16_t channels;
    uint32_t sample_rate;
    uint16_t bits_per_sample;
    uint32_t frames;
    uint32_t junk_bytes;
    const char *title;
};

static size_t build_test_wav(const StreamSpec &spec, uint8_t *out, size_t cap, uint64_t *rng) {
    ByteWriter w{out, cap, 0, spec.big_endian};
    w.push_fourcc(spec.big_endian ? "RIFX" : "RIFF");
    w.push_u32(0); // placeholder for RIFF payload size
    w.push_fourcc("WAVE");

    // Odd-sized JUNK chunk to exercise chunk alignment pad byte
    w.push_fourcc("JUNK");
    w.push_u32(spec.junk_bytes);
    for (uint32_t i = 0; i < spec.junk_bytes; i++) {
        w.push_u8((uint8_t)((i * 37u + 13u) & 0xFFu));
    }
    if (spec.junk_bytes & 1u) w.push_u8(0);

    // LIST/INFO metadata chunk
    size_t title_len = strlen(spec.title) + 1;
    uint32_t list_size = 4u + 8u + (uint32_t)title_len + ((title_len & 1u) ? 1u : 0u);
    w.push_fourcc("LIST");
    w.push_u32(list_size);
    w.push_fourcc("INFO");
    w.push_fourcc("INAM");
    w.push_u32((uint32_t)title_len);
    w.push_bytes(spec.title, title_len);
    if (title_len & 1u) w.push_u8(0);

    // fmt chunk
    uint16_t block_align = (uint16_t)(spec.channels * (spec.bits_per_sample / 8u));
    uint32_t byte_rate = spec.sample_rate * block_align;
    w.push_fourcc("fmt ");
    w.push_u32(spec.extensible ? 40u : 16u);
    w.push_u16(spec.extensible ? 0xFFFEu : (spec.ieee_float ? 3u : 1u));
    w.push_u16(spec.channels);
    w.push_u32(spec.sample_rate);
    w.push_u32(byte_rate);
    w.push_u16(block_align);
    w.push_u16(spec.bits_per_sample);
    if (spec.extensible) {
        w.push_u16(22u);
        w.push_u16(spec.bits_per_sample);
        w.push_u32((1u << spec.channels) - 1u);
        w.push_u16(spec.ieee_float ? 3u : 1u);
        static const uint8_t guid_tail[14] = {
            0x00, 0x00, 0x00, 0x00, 0x10, 0x00, 0x80,
            0x00, 0x00, 0xAA, 0x00, 0x38, 0x9B, 0x71
        };
        w.push_bytes(guid_tail, 14);
    }

    // cue metadata chunk (1 cue point = 28 bytes)
    w.push_fourcc("cue ");
    w.push_u32(28u);
    w.push_u32(1u);
    w.push_u32(0u);
    w.push_u32(spec.frames / 2u);
    w.push_fourcc("data");
    w.push_u32(0u);
    w.push_u32(0u);
    w.push_u32(spec.frames / 2u);

    // data chunk
    uint32_t data_bytes = spec.frames * block_align;
    w.push_fourcc("data");
    w.push_u32(data_bytes);

    for (uint32_t f = 0; f < spec.frames; f++) {
        for (uint16_t ch = 0; ch < spec.channels; ch++) {
            float phase = 2.0f * (float)M_PI * (float)f * (110.0f * (float)(ch + 1)) / (float)spec.sample_rate;
            uint64_t r = glorp_splitmix64(rng);
            float dither = ((float)(int32_t)(r & 0xFF) - 128.0f) * (1.0f / 65536.0f);
            float s = 0.72f * sinf(phase) + 0.18f * cosf(2.5f * phase) + dither;
            if (s > 0.99f) s = 0.99f;
            if (s < -0.99f) s = -0.99f;

            if (spec.ieee_float) {
                uint32_t bits = 0;
                memcpy(&bits, &s, sizeof(bits));
                w.push_u32(bits);
            } else if (spec.bits_per_sample == 16) {
                int32_t v = (int32_t)(s * 32767.0f);
                w.push_u16((uint16_t)(int16_t)v);
            } else if (spec.bits_per_sample == 24) {
                int32_t v = (int32_t)(s * 8388607.0f);
                w.push_i24(v);
            } else {
                int32_t v = (int32_t)((double)s * 2147483640.0);
                w.push_u32((uint32_t)v);
            }
        }
    }
    if (data_bytes & 1u) w.push_u8(0);

    w.patch_u32(4, (uint32_t)(w.len - 8u));
    return w.len;
}

struct MemCursor {
    const uint8_t *data;
    size_t size;
    size_t pos;
};

static size_t drwav_read_cb(void *pUserData, void *pBufferOut, size_t bytesToRead) {
    MemCursor *c = (MemCursor *)pUserData;
    size_t rem = c->size - c->pos;
    size_t n = (bytesToRead < rem) ? bytesToRead : rem;
    if (n > 0) {
        memcpy(pBufferOut, c->data + c->pos, n);
        c->pos += n;
    }
    return n;
}

static drwav_bool32 drwav_seek_cb(void *pUserData, int offset, drwav_seek_origin origin) {
    MemCursor *c = (MemCursor *)pUserData;
    int64_t next = 0;
    if (origin == DRWAV_SEEK_SET) {
        next = offset;
    } else if (origin == DRWAV_SEEK_CUR) {
        next = (int64_t)c->pos + offset;
    } else {
        next = (int64_t)c->size + offset;
    }
    if (next < 0 || (size_t)next > c->size) return DRWAV_FALSE;
    c->pos = (size_t)next;
    return DRWAV_TRUE;
}

static drwav_bool32 drwav_tell_cb(void *pUserData, drwav_int64 *pCursor) {
    MemCursor *c = (MemCursor *)pUserData;
    *pCursor = (drwav_int64)c->pos;
    return DRWAV_TRUE;
}

} // namespace

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    static const StreamSpec specs[] = {
        {false, false, false, 2, 44100, 16, 1024, 17, "stereo_pcm16_le"},
        {false, false, true,  4, 48000, 24,  768, 23, "quad_pcm24_ext_le"},
        {false, false, false, 1, 96000, 32, 1024, 11, "mono_pcm32_le"},
        {false, true,  false, 2, 48000, 32, 1024, 19, "stereo_f32_le"},
        {true,  false, false, 2, 44100, 16,  512, 15, "stereo_pcm16_rifx"},
        {true,  false, false, 3, 48000, 24,  512, 21, "tri_pcm24_rifx"},
    };
    static const size_t chunk_steps[] = {13, 37, 64, 113, 251, 509};

    const size_t raw_cap = 32768;
    uint8_t *raw_buf = (uint8_t *)glorp_malloc(raw_cap);
    float *planar_storage = (float *)glorp_malloc(ChunkedRiffDemuxer::MAX_CHANNELS * 1024 * sizeof(float));
    float *drwav_interleaved = (float *)glorp_malloc(ChunkedRiffDemuxer::MAX_CHANNELS * 1024 * sizeof(float));
    if (!raw_buf || !planar_storage || !drwav_interleaved) return 0xDEAD0001ULL;

    float *planar_ptrs[ChunkedRiffDemuxer::MAX_CHANNELS];
    for (uint32_t ch = 0; ch < ChunkedRiffDemuxer::MAX_CHANNELS; ch++) {
        planar_ptrs[ch] = planar_storage + ch * 1024;
    }

    uint64_t rng = 0x57415644454D5558ULL;
    uint64_t checksum = glorp_fnv1a64_init();
    ChunkedRiffDemuxer demuxer;

    for (size_t s = 0; s < sizeof(specs) / sizeof(specs[0]); s++) {
        const StreamSpec &sp = specs[s];
        size_t wav_len = build_test_wav(sp, raw_buf, raw_cap, &rng);
        if (wav_len > raw_cap) return 0xDEAD0002ULL;

        // 1. Streaming chunked FSM demux + planar deinterleave
        demuxer.reset(planar_ptrs, 1024);
        size_t off = 0;
        size_t step_idx = s;
        while (off < wav_len) {
            size_t step = chunk_steps[step_idx % (sizeof(chunk_steps) / sizeof(chunk_steps[0]))];
            step_idx++;
            if (off + step > wav_len) step = wav_len - off;
            if (!demuxer.feed(raw_buf + off, step)) return 0xDEAD0003ULL + s;
            off += step;
        }
        if (!demuxer.finish()) return 0xDEAD0010ULL + s;
        if (demuxer.frames_decoded() != sp.frames) return 0xDEAD0020ULL + s;
        if (demuxer.format().channels != sp.channels ||
            demuxer.format().sample_rate != sp.sample_rate) {
            return 0xDEAD0030ULL + s;
        }

        // 2. Reference cross-check via dr_libs dr_wav streaming callbacks
        MemCursor cursor{raw_buf, wav_len, 0};
        drwav wav;
        if (!drwav_init(&wav, drwav_read_cb, drwav_seek_cb, drwav_tell_cb, &cursor, nullptr)) {
            return 0xDEAD0040ULL + s;
        }
        drwav_uint64 read_frames = drwav_read_pcm_frames_f32(&wav, sp.frames, drwav_interleaved);
        if (read_frames != sp.frames || wav.channels != sp.channels || wav.sampleRate != sp.sample_rate) {
            drwav_uninit(&wav);
            return 0xDEAD0050ULL + s;
        }
        drwav_uninit(&wav);

        // Compare planar float32 output against dr_wav interleaved float32 output
        for (uint16_t ch = 0; ch < sp.channels; ch++) {
            for (uint32_t f = 0; f < sp.frames; f++) {
                float ours = planar_ptrs[ch][f];
                float ref = drwav_interleaved[f * sp.channels + ch];
                if (fabsf(ours - ref) > 1e-5f) {
                    return 0xDEAD0060ULL + s;
                }
                uint32_t fbits = 0;
                memcpy(&fbits, &ours, sizeof(fbits));
                checksum = glorp_fnv1a64_u64(checksum, fbits);
            }
        }

        checksum = glorp_fnv1a64_u64(checksum, demuxer.metadata_hash());
        checksum = glorp_fnv1a64_u64(checksum, demuxer.metadata_chunks_seen());
    }

    return checksum;
}
