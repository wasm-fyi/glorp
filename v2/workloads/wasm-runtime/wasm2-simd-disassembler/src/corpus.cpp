#include "corpus.hpp"

namespace {

struct ModBuf {
    uint8_t* p;
    size_t cap;
    size_t len;

    void u8(uint8_t b) { if (len < cap) p[len++] = b; }
    void uleb(uint32_t v) {
        do {
            uint8_t b = static_cast<uint8_t>(v & 0x7Fu);
            v >>= 7;
            if (v) b |= 0x80u;
            u8(b);
        } while (v);
    }
    void sleb(int32_t v) {
        bool more = true;
        while (more) {
            uint8_t b = static_cast<uint8_t>(v & 0x7F);
            v >>= 7;
            bool sign = (b & 0x40) != 0;
            if ((v == 0 && !sign) || (v == -1 && sign)) more = false;
            else b |= 0x80u;
            u8(b);
        }
    }
    void fd(uint32_t sub) { u8(0xFD); uleb(sub); }
    void fc(uint32_t sub) { u8(0xFC); uleb(sub); }
    void memarg(uint32_t a, uint32_t o) { uleb(a); uleb(o); }
};

static void append_section(ModBuf& m, uint8_t id, const uint8_t* sec, size_t slen) {
    m.u8(id);
    m.uleb(static_cast<uint32_t>(slen));
    for (size_t i = 0; i < slen; i++) m.u8(sec[i]);
}

} // namespace

size_t build_wasm2_corpus_module(uint32_t variant, uint8_t* out, size_t cap) {
    uint8_t sec_buf[4096];
    uint8_t body0[1024];
    uint8_t body1[1024];

    ModBuf m{out, cap, 0};
    m.u8(0x00); m.u8('a'); m.u8('s'); m.u8('m');
    m.u8(0x01); m.u8(0x00); m.u8(0x00); m.u8(0x00);

    // Type section: 2 functions
    {
        ModBuf s{sec_buf, sizeof(sec_buf), 0};
        s.uleb(2);
        s.u8(0x60); s.uleb(2); s.u8(0x7F); s.u8(0x7F); s.uleb(1); s.u8(0x7F);
        s.u8(0x60); s.uleb(1); s.u8(0x7C); s.uleb(2); s.u8(0x7F); s.u8(0x7E);
        append_section(m, 1, sec_buf, s.len);
    }

    // Function section
    {
        ModBuf s{sec_buf, sizeof(sec_buf), 0};
        s.uleb(2); s.uleb(0); s.uleb(1);
        append_section(m, 3, sec_buf, s.len);
    }

    // Code section: body0 (SIMD128 + bulk + sign-ext), body1 (sat-trunc + multivalue + br_table)
    ModBuf b0{body0, sizeof(body0), 0};
    b0.uleb(1); b0.uleb(1); b0.u8(0x7B); // 1 local v128
    b0.u8(0x20); b0.uleb(0); // local.get 0
    b0.fd(1); b0.memarg(3, variant * 16); // v128.load8x8_s
    b0.u8(0x20); b0.uleb(1);
    b0.fd(4); b0.memarg(3, 32); // v128.load16x4_u
    b0.fd(13); // i8x16.shuffle
    for (uint8_t k = 0; k < 16; k++) b0.u8(static_cast<uint8_t>((k + variant) & 31));
    b0.u8(0xFD); b0.uleb(12); // v128.const
    for (uint8_t k = 0; k < 16; k++) b0.u8(static_cast<uint8_t>(k * 3 + variant));
    b0.fd(130); // i16x8.q15mulr_sat_s
    b0.fd(186); // i32x4.dot_i16x8_s
    b0.u8(0x22); b0.uleb(2); // local.tee 2
    b0.u8(0x20); b0.uleb(0);
    b0.u8(0x20); b0.uleb(2);
    b0.fd(90); b0.memarg(2, 64); b0.u8(2); // v128.store32_lane lane=2
    b0.u8(0x20); b0.uleb(0);
    b0.u8(0x20); b0.uleb(1);
    b0.u8(0x41); b0.sleb(64);
    b0.fc(10); b0.uleb(0); b0.uleb(0); // memory.copy
    b0.u8(0x20); b0.uleb(0);
    b0.u8(0x41); b0.sleb(0x55);
    b0.u8(0x41); b0.sleb(32);
    b0.fc(11); b0.u8(0); // memory.fill
    b0.u8(0x20); b0.uleb(2);
    b0.fd(27); b0.u8(1); // i32x4.extract_lane 1
    b0.u8(0xC0); // i32.extend8_s
    b0.u8(0xC1); // i32.extend16_s
    b0.u8(0x0B);

    ModBuf b1{body1, sizeof(body1), 0};
    b1.uleb(0); // 0 locals
    b1.u8(0x02); b1.sleb(1); // block (type 1 -> i32, i64)
    b1.u8(0x02); b1.u8(0x40); // block empty
    b1.u8(0x41); b1.sleb(static_cast<int32_t>(variant & 1));
    b1.u8(0x0E); b1.uleb(1); b1.uleb(0); b1.uleb(0); // br_table [0, 0]
    b1.u8(0x0B);
    b1.u8(0x20); b1.uleb(0);
    b1.fc(2); // i32.trunc_sat_f64_s
    b1.u8(0x20); b1.uleb(0);
    b1.fc(7); // i64.trunc_sat_f64_u
    b1.u8(0xC4); // i64.extend32_s
    b1.u8(0x0B);
    b1.u8(0x0B);

    ModBuf code{sec_buf, sizeof(sec_buf), 0};
    code.uleb(2);
    code.uleb(static_cast<uint32_t>(b0.len));
    for (size_t i = 0; i < b0.len; i++) code.u8(body0[i]);
    code.uleb(static_cast<uint32_t>(b1.len));
    for (size_t i = 0; i < b1.len; i++) code.u8(body1[i]);
    append_section(m, 10, sec_buf, code.len);

    return m.len;
}
