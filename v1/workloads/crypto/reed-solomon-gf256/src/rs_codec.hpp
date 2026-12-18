#ifndef GLORP_RS_CODEC_HPP
#define GLORP_RS_CODEC_HPP

#include <stddef.h>
#include <stdint.h>
#include "berlekamp.hpp"
#include "gf256.hpp"

namespace rs {

static constexpr size_t kInterleaveDepth = 8;
static constexpr size_t kFramePayloadBytes = kInterleaveDepth * kDataBytes;
static constexpr size_t kFrameWireBytes = kInterleaveDepth * kCodewordBytes;

class RS255_223 {
  public:
    RS255_223();

    void encode(const uint8_t msg[kDataBytes], uint8_t codeword[kCodewordBytes]) const;
    DecodeResult decode(uint8_t codeword[kCodewordBytes],
                        const uint8_t *erasure_positions = nullptr,
                        size_t num_erasures = 0) const;

    const GF256 &gf() const { return gf_; }
    uint8_t generator_coeff(size_t i) const { return gen_.c[i]; }

  private:
    GF256 gf_;
    Poly gen_;
};

class RSInterleavedFrame {
  public:
    explicit RSInterleavedFrame(const RS255_223 &codec) : codec_(codec) {}

    void encode_frame(const uint8_t payload[kFramePayloadBytes],
                      uint8_t wire[kFrameWireBytes]) const;

    bool decode_frame(uint8_t wire[kFrameWireBytes],
                      uint8_t out_payload[kFramePayloadBytes],
                      size_t &total_corrected) const;

  private:
    const RS255_223 &codec_;
};

}  // namespace rs

#endif
