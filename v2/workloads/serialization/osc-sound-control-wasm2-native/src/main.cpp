#include "osc.hpp"
#include "glorp_shim.h"
#include <string.h>

#define WIRE_CAP 65536
static uint8_t g_wire_a[WIRE_CAP];
static uint8_t g_wire_b[WIRE_CAP];

static osc::Arg arg_i32(int32_t v) { osc::Arg a{}; a.tag = osc::ArgTag::Int32; a.val.i32 = v; return a; }
static osc::Arg arg_f32(float v) { osc::Arg a{}; a.tag = osc::ArgTag::Float32; a.val.f32 = v; return a; }
static osc::Arg arg_str(const char *s) { osc::Arg a{}; a.tag = osc::ArgTag::String; a.val.bytes.ptr = (const uint8_t *)s; return a; }
static osc::Arg arg_blob(const uint8_t *p, uint32_t n) { osc::Arg a{}; a.tag = osc::ArgTag::Blob; a.val.bytes.ptr = p; a.val.bytes.len = n; return a; }
static osc::Arg arg_i64(int64_t v) { osc::Arg a{}; a.tag = osc::ArgTag::Int64; a.val.i64 = v; return a; }
static osc::Arg arg_f64(double v) { osc::Arg a{}; a.tag = osc::ArgTag::Float64; a.val.f64 = v; return a; }
static osc::Arg arg_tt(uint64_t v) { osc::Arg a{}; a.tag = osc::ArgTag::TimeTag; a.val.u64 = v; return a; }
static osc::Arg arg_tag(osc::ArgTag t) { osc::Arg a{}; a.tag = t; return a; }
static osc::Arg arg_rgba(uint32_t c) { osc::Arg a{}; a.tag = osc::ArgTag::Rgba; a.val.u32 = c; return a; }
static osc::Arg arg_midi(uint8_t p, uint8_t s, uint8_t d1, uint8_t d2) {
    osc::Arg a{}; a.tag = osc::ArgTag::Midi;
    a.val.midi[0] = p; a.val.midi[1] = s; a.val.midi[2] = d1; a.val.midi[3] = d2;
    return a;
}

static bool verify_osc_spec_vectors() {
    /* 1. OSC 1.0 canonical example: "/oscillator/4/frequency" (24B) + ",f" (4B) + 440.0f (4B = 0x43dc0000) */
    osc::Packet *m = osc::make_message("/oscillator/4/frequency");
    osc::msg_add_arg(m, arg_f32(440.0f));
    size_t len = 0;
    if (!osc::encode_packet(m, g_wire_a, WIRE_CAP, &len)) return false;
    if (len != 32) return false;
    if (g_wire_a[23] != 0 || g_wire_a[24] != ',' || g_wire_a[25] != 'f' || g_wire_a[26] != 0 || g_wire_a[27] != 0) {
        return false;
    }
    if (g_wire_a[28] != 0x43 || g_wire_a[29] != 0xdc || g_wire_a[30] != 0x00 || g_wire_a[31] != 0x00) {
        return false;
    }

    /* 2. 4-byte null-padding boundary check for "abcd" -> 8 bytes */
    osc::Packet *m4 = osc::make_message("/abcd");
    osc::msg_add_arg(m4, arg_str("abcd"));
    if (!osc::encode_packet(m4, g_wire_b, WIRE_CAP, &len)) return false;
    if (len != 8 + 4 + 8) return false;

    /* 3. OSC 1.1 pattern matcher checks */
    if (!osc::match_address("/synth/voice[1-4]/{freq,gain}", "/synth/voice3/freq")) return false;
    if (osc::match_address("/synth/voice[!1-3]/gain", "/synth/voice2/gain")) return false;
    if (!osc::match_address("/fx/*/mix?", "/fx/reverb/mixA")) return false;
    if (osc::match_address("/fx/*/mix", "/fx/a/b/mix")) return false;

    return true;
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();
    if (!verify_osc_spec_vectors()) return 0xDEAD0001ULL;

    uint64_t checksum = glorp_fnv1a64_init();
    uint64_t rng = 0x4f53435f312e3100ULL; /* "OSC_1.1" */

    static const char *ADDRS[6] = {
        "/synth/voice1/freq",
        "/synth/voice2/gain",
        "/fx/reverb/ir",
        "/mixer/busA/mute",
        "/transport/clock",
        "/midi/ch1/note"
    };
    static const char *PATTERNS[4] = {
        "/synth/voice[1-4]/{freq,gain}",
        "/fx/*/ir",
        "/mixer/bus?/mute",
        "/transport/*"
    };

    uint8_t blob_buf[128];

    for (int round = 0; round < 20; round++) {
        glorp_heap_reset();

        osc::Packet *root = osc::make_bundle(0xE800000000000001ULL + (uint64_t)round * 0x00010000ULL);
        if (!root) return 0xDEAD0002ULL;

        /* Nested sub-bundle with synth control messages */
        osc::Packet *sub = osc::make_bundle(0xE800000000001000ULL + (uint64_t)round * 0x00020000ULL);
        if (!sub) return 0xDEAD0003ULL;

        for (int i = 0; i < 6; i++) {
            osc::Packet *msg = osc::make_message(ADDRS[i]);
            if (!msg) return 0xDEAD0004ULL;

            uint64_t r = glorp_splitmix64(&rng);
            float freq = 55.0f + (float)(r % 1760u) * 0.5f;
            int32_t idx = (int32_t)(r & 0x7FFFFFFFu);

            osc::msg_add_arg(msg, arg_i32(idx));
            osc::msg_add_arg(msg, arg_f32(freq));
            osc::msg_add_arg(msg, arg_str((i & 1) ? "lpf24" : "env_adsr"));
            osc::msg_add_arg(msg, arg_tag((round + i) & 1 ? osc::ArgTag::True : osc::ArgTag::False));

            if (i == 2) {
                uint32_t blen = 17u + (uint32_t)(r % 64u); /* non-multiple-of-4 blob lengths */
                for (uint32_t k = 0; k < blen; k++) {
                    blob_buf[k] = (uint8_t)(glorp_splitmix64(&rng) >> 24);
                }
                osc::msg_add_arg(msg, arg_blob(blob_buf, blen));
                osc::msg_add_arg(msg, arg_f64((double)freq * 1.000125));
            } else if (i == 4) {
                osc::msg_add_arg(msg, arg_tt(0xE800000000000000ULL | r));
                osc::msg_add_arg(msg, arg_i64((int64_t)(r & 0x00FFFFFFFFFFFFFFULL)));
                osc::msg_add_arg(msg, arg_tag(osc::ArgTag::Impulse));
            } else if (i == 5) {
                osc::msg_add_arg(msg, arg_midi(0, 0x90, (uint8_t)(36 + (r % 48)), (uint8_t)(64 + (r % 63))));
                osc::msg_add_arg(msg, arg_rgba(0xFF4488CCu));
                osc::msg_add_arg(msg, arg_tag(osc::ArgTag::Nil));
            }

            if (i < 3) {
                if (!osc::bundle_add_elem(sub, msg)) return 0xDEAD0005ULL;
            } else {
                if (!osc::bundle_add_elem(root, msg)) return 0xDEAD0006ULL;
            }
        }
        if (!osc::bundle_add_elem(root, sub)) return 0xDEAD0007ULL;

        size_t len_a = 0;
        if (!osc::encode_packet(root, g_wire_a, WIRE_CAP, &len_a)) return 0xDEAD0008ULL;
        if ((len_a & 3u) != 0) return 0xDEAD0009ULL;
        checksum = glorp_fnv1a64_bytes(checksum, g_wire_a, len_a);

        osc::Packet dec;
        if (!osc::decode_packet(g_wire_a, len_a, &dec)) return 0xDEAD000aULL;
        if (!osc::packets_equal(root, &dec)) return 0xDEAD000bULL;

        size_t len_b = 0;
        if (!osc::encode_packet(&dec, g_wire_b, WIRE_CAP, &len_b)) return 0xDEAD000cULL;
        if (len_a != len_b || memcmp(g_wire_a, g_wire_b, len_a) != 0) return 0xDEAD000dULL;

        /* Dispatch decoded messages through OSC address pattern matcher */
        uint64_t match_mask = 0;
        for (size_t e = 0; e < dec.bundle.elem_count; e++) {
            const osc::Packet &el = dec.bundle.elems[e];
            if (!el.is_bundle) {
                for (int p = 0; p < 4; p++) {
                    if (osc::match_address(PATTERNS[p], el.msg.address)) {
                        match_mask |= (1ULL << (e * 4 + p));
                    }
                }
            } else {
                for (size_t se = 0; se < el.bundle.elem_count; se++) {
                    for (int p = 0; p < 4; p++) {
                        if (osc::match_address(PATTERNS[p], el.bundle.elems[se].msg.address)) {
                            match_mask |= (1ULL << (32 + se * 4 + p));
                        }
                    }
                }
            }
        }
        checksum = glorp_fnv1a64_u64(checksum, match_mask);
        checksum = osc::hash_packet(checksum, &dec);
    }

    return checksum;
}
