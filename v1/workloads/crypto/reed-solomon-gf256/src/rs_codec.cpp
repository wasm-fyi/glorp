#include "rs_codec.hpp"

namespace rs {

RS255_223::RS255_223() : gf_(), gen_(1) {
    for (size_t j = 0; j < kParityBytes; ++j) {
        Poly term;
        term.len = 2;
        term.c[0] = gf_.exp[j];
        term.c[1] = 1;
        gen_ = poly_mul(gf_, gen_, term, kParityBytes + 1);
    }
}

void RS255_223::encode(const uint8_t msg[kDataBytes], uint8_t codeword[kCodewordBytes]) const {
    uint8_t rem[kParityBytes] = {};
    for (size_t i = 0; i < kDataBytes; ++i) {
        uint8_t b = msg[i];
        codeword[i] = b;
        uint8_t fb = b ^ rem[0];
        for (size_t k = 0; k < kParityBytes - 1; ++k) {
            rem[k] = rem[k + 1] ^ gf_.mul(fb, gen_.c[kParityBytes - 1U - k]);
        }
        rem[kParityBytes - 1U] = gf_.mul(fb, gen_.c[0]);
    }
    for (size_t k = 0; k < kParityBytes; ++k) {
        codeword[kDataBytes + k] = rem[k];
    }
}

DecodeResult RS255_223::decode(uint8_t codeword[kCodewordBytes],
                               const uint8_t *erasure_positions,
                               size_t num_erasures) const {
    return decode_berlekamp_massey(gf_, codeword, erasure_positions, num_erasures);
}

void RSInterleavedFrame::encode_frame(const uint8_t payload[kFramePayloadBytes],
                                      uint8_t wire[kFrameWireBytes]) const {
    uint8_t msg[kDataBytes];
    uint8_t cw[kCodewordBytes];
    for (size_t lane = 0; lane < kInterleaveDepth; ++lane) {
        for (size_t i = 0; i < kDataBytes; ++i) {
            msg[i] = payload[lane * kDataBytes + i];
        }
        codec_.encode(msg, cw);
        for (size_t i = 0; i < kCodewordBytes; ++i) {
            wire[i * kInterleaveDepth + lane] = cw[i];
        }
    }
}

bool RSInterleavedFrame::decode_frame(uint8_t wire[kFrameWireBytes],
                                      uint8_t out_payload[kFramePayloadBytes],
                                      size_t &total_corrected) const {
    total_corrected = 0;
    uint8_t cw[kCodewordBytes];
    for (size_t lane = 0; lane < kInterleaveDepth; ++lane) {
        for (size_t i = 0; i < kCodewordBytes; ++i) {
            cw[i] = wire[i * kInterleaveDepth + lane];
        }
        DecodeResult dr = codec_.decode(cw);
        if (!dr.ok) {
            return false;
        }
        total_corrected += dr.errors_corrected;
        for (size_t i = 0; i < kDataBytes; ++i) {
            out_payload[lane * kDataBytes + i] = cw[i];
        }
        for (size_t i = 0; i < kCodewordBytes; ++i) {
            wire[i * kInterleaveDepth + lane] = cw[i];
        }
    }
    return true;
}

}  // namespace rs
