#include <stddef.h>
#include <stdint.h>
#include "glorp_shim.h"
#include "rs_codec.hpp"

void *operator new(size_t s) { return glorp_malloc(s); }
void *operator new[](size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }
void operator delete(void *p, size_t) noexcept { glorp_free(p); }
void operator delete[](void *p) noexcept { glorp_free(p); }
void operator delete[](void *p, size_t) noexcept { glorp_free(p); }

namespace {

uint64_t splitmix64(uint64_t *state) {
    uint64_t z = (*state += 0x9e3779b97f4a7c15ULL);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9ULL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebULL;
    return z ^ (z >> 31);
}

uint64_t mix64(uint64_t acc, uint64_t val) {
    acc ^= val;
    acc *= 0x9e3779b97f4a7c15ULL;
    acc ^= acc >> 30;
    acc *= 0xbf58476d1ce4e5b9ULL;
    acc ^= acc >> 27;
    return acc;
}

void pick_unique_positions(uint64_t *rng, uint8_t *out, size_t count) {
    uint8_t used[rs::kCodewordBytes] = {};
    for (size_t i = 0; i < count; ++i) {
        uint8_t p = static_cast<uint8_t>(splitmix64(rng) % rs::kCodewordBytes);
        while (used[p]) {
            p = static_cast<uint8_t>((p + 1U) % rs::kCodewordBytes);
        }
        used[p] = 1;
        out[i] = p;
    }
}

}  // namespace

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    rs::RS255_223 *codec = new rs::RS255_223();
    rs::RSInterleavedFrame framer(*codec);

    uint64_t rng = 0x517cc1b727220a95ULL;
    uint64_t acc = 0xcbf29ce484222325ULL;

    for (size_t i = 0; i <= rs::kParityBytes; ++i) {
        acc = mix64(acc, codec->generator_coeff(i));
    }

    uint8_t *msg = new uint8_t[rs::kDataBytes];
    uint8_t *cw = new uint8_t[rs::kCodewordBytes];
    uint8_t *orig = new uint8_t[rs::kCodewordBytes];
    uint8_t positions[rs::kParityBytes];

    // 1. Block-level RS(255,223) stress suite across 48 blocks:
    //    - clean blocks, 1..16 unknown errors, up to 32 erasures, and mixed errors+erasures
    for (size_t blk = 0; blk < 48; ++blk) {
        for (size_t i = 0; i < rs::kDataBytes; ++i) {
            msg[i] = static_cast<uint8_t>(splitmix64(&rng));
        }
        codec->encode(msg, cw);
        for (size_t i = 0; i < rs::kCodewordBytes; ++i) {
            orig[i] = cw[i];
            acc = mix64(acc, orig[i]);
        }

        size_t num_erasures = 0;
        size_t num_errors = 0;
        size_t mode = blk % 5;
        if (mode == 0) {
            num_errors = 0;
        } else if (mode == 1) {
            num_errors = 1U + (blk % 16U);
        } else if (mode == 2) {
            num_erasures = 8U + ((blk * 3U) % 25U);  // up to 32 erasures
        } else if (mode == 3) {
            num_erasures = 4U + (blk % 13U);         // 4..16 erasures
            num_errors = (rs::kParityBytes - num_erasures) / 2U;
        } else {
            num_errors = 16;  // maximum error-only capacity
        }

        pick_unique_positions(&rng, positions, num_erasures + num_errors);
        for (size_t i = 0; i < num_erasures; ++i) {
            uint8_t delta = static_cast<uint8_t>((splitmix64(&rng) % 255U) + 1U);
            cw[positions[i]] ^= delta;
        }
        for (size_t i = 0; i < num_errors; ++i) {
            uint8_t delta = static_cast<uint8_t>((splitmix64(&rng) % 255U) + 1U);
            cw[positions[num_erasures + i]] ^= delta;
        }

        rs::DecodeResult dr = codec->decode(cw, positions, num_erasures);
        if (!dr.ok) {
            return 0xDEAD0001ULL ^ blk;
        }
        for (size_t i = 0; i < rs::kCodewordBytes; ++i) {
            if (cw[i] != orig[i]) {
                return 0xDEAD0002ULL ^ (blk << 8) ^ i;
            }
        }
        acc = mix64(acc, (static_cast<uint64_t>(dr.locator_degree) << 16) |
                             (static_cast<uint64_t>(dr.errors_corrected) << 8) |
                             dr.erasures_applied);
    }

    // 2. Verify uncorrectable 17-error rejection
    {
        pick_unique_positions(&rng, positions, 17);
        for (size_t i = 0; i < 17; ++i) {
            cw[positions[i]] ^= static_cast<uint8_t>((splitmix64(&rng) % 255U) + 1U);
        }
        rs::DecodeResult fail_dr = codec->decode(cw);
        if (fail_dr.ok) {
            return 0xDEAD0003ULL;
        }
        acc = mix64(acc, 0x99887766ULL);
    }

    // 3. 8-way interleaved frame burst-error correction (up to 120 consecutive corrupted wire bytes)
    uint8_t *frame_in = new uint8_t[rs::kFramePayloadBytes];
    uint8_t *frame_wire = new uint8_t[rs::kFrameWireBytes];
    uint8_t *frame_out = new uint8_t[rs::kFramePayloadBytes];

    for (size_t f = 0; f < 4; ++f) {
        for (size_t i = 0; i < rs::kFramePayloadBytes; ++i) {
            frame_in[i] = static_cast<uint8_t>(splitmix64(&rng));
        }
        framer.encode_frame(frame_in, frame_wire);

        size_t burst_start = 120U + f * 211U;
        size_t burst_len = 96U + f * 8U;  // up to 120 bytes => <= 15 errors per lane
        for (size_t i = 0; i < burst_len; ++i) {
            frame_wire[(burst_start + i) % rs::kFrameWireBytes] ^=
                static_cast<uint8_t>((splitmix64(&rng) % 255U) + 1U);
        }

        size_t total_corrected = 0;
        if (!framer.decode_frame(frame_wire, frame_out, total_corrected)) {
            return 0xDEAD0004ULL ^ f;
        }
        for (size_t i = 0; i < rs::kFramePayloadBytes; ++i) {
            if (frame_out[i] != frame_in[i]) {
                return 0xDEAD0005ULL ^ (f << 12) ^ i;
            }
            acc = mix64(acc, frame_out[i]);
        }
        acc = mix64(acc, total_corrected);
    }

    delete[] frame_out;
    delete[] frame_wire;
    delete[] frame_in;
    delete[] orig;
    delete[] cw;
    delete[] msg;
    delete codec;

    return acc;
}
