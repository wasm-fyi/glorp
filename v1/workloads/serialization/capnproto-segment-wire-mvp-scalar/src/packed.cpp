#include "packed.hpp"

namespace capnp {

static inline uint8_t wordTag(const uint8_t *b) {
    uint8_t tag = 0;
    for (uint32_t i = 0; i < 8u; i++) {
        if (b[i] != 0u) tag |= static_cast<uint8_t>(1u << i);
    }
    return tag;
}

static inline uint32_t zeroByteCount(const uint8_t *b) {
    uint32_t z = 0;
    for (uint32_t i = 0; i < 8u; i++) {
        if (b[i] == 0u) z++;
    }
    return z;
}

size_t packWords(const Word *inWords, size_t wordCount, uint8_t *outBuf, size_t outCap) {
    const uint8_t *in = reinterpret_cast<const uint8_t *>(inWords);
    size_t outPos = 0;
    size_t w = 0;

    while (w < wordCount) {
        const uint8_t *wp = in + w * 8u;
        uint8_t tag = wordTag(wp);

        if (tag == 0x00u) {
            /* Zero word run: emit 0x00 followed by count of ADDITIONAL zero words (0..255) */
            size_t run = 0;
            w++;
            while (w < wordCount && run < 255u && inWords[w] == 0ULL) {
                run++;
                w++;
            }
            if (outPos + 2u > outCap) return 0;
            outBuf[outPos++] = 0x00u;
            outBuf[outPos++] = static_cast<uint8_t>(run);
        } else if (tag == 0xFFu) {
            /* Dense literal run: emit 0xFF + 8 bytes + count of additional dense words + verbatim words */
            if (outPos + 10u > outCap) return 0;
            outBuf[outPos++] = 0xFFu;
            memcpy(outBuf + outPos, wp, 8u);
            outPos += 8u;
            w++;

            size_t litStart = w;
            size_t litCount = 0;
            while (w < wordCount && litCount < 255u) {
                if (zeroByteCount(in + w * 8u) >= 2u) break;
                litCount++;
                w++;
            }
            outBuf[outPos++] = static_cast<uint8_t>(litCount);
            if (litCount > 0) {
                size_t bytes = litCount * 8u;
                if (outPos + bytes > outCap) return 0;
                /* Bulk-memory copy of verbatim literal words */
                memcpy(outBuf + outPos, in + litStart * 8u, bytes);
                outPos += bytes;
            }
        } else {
            if (outPos + 9u > outCap) return 0;
            outBuf[outPos++] = tag;
            for (uint32_t i = 0; i < 8u; i++) {
                if (tag & static_cast<uint8_t>(1u << i)) {
                    outBuf[outPos++] = wp[i];
                }
            }
            w++;
        }
    }
    return outPos;
}

bool unpackWords(
    const uint8_t *inBuf,
    size_t inLen,
    Word *outWords,
    size_t outCapWords,
    size_t *outWordCount
) {
    uint8_t *out = reinterpret_cast<uint8_t *>(outWords);
    size_t inPos = 0;
    size_t outW = 0;

    while (inPos < inLen) {
        uint8_t tag = inBuf[inPos++];
        if (tag == 0x00u) {
            if (inPos >= inLen) return false;
            size_t count = static_cast<size_t>(inBuf[inPos++]) + 1u;
            if (count > outCapWords - outW) return false;
            /* Bulk-memory zero fill */
            memset(out + outW * 8u, 0, count * 8u);
            outW += count;
        } else if (tag == 0xFFu) {
            if (inPos + 9u > inLen) return false;
            if (outW + 1u > outCapWords) return false;
            memcpy(out + outW * 8u, inBuf + inPos, 8u);
            inPos += 8u;
            outW += 1u;

            size_t extra = static_cast<size_t>(inBuf[inPos++]);
            size_t extraBytes = extra * 8u;
            if (extraBytes > inLen - inPos) return false;
            if (extra > outCapWords - outW) return false;
            if (extra > 0) {
                /* Bulk-memory copy of verbatim literal words */
                memcpy(out + outW * 8u, inBuf + inPos, extraBytes);
                inPos += extraBytes;
                outW += extra;
            }
        } else {
            if (outW >= outCapWords) return false;
            uint8_t dst[8] = { 0, 0, 0, 0, 0, 0, 0, 0 };
            for (uint32_t i = 0; i < 8u; i++) {
                if (tag & static_cast<uint8_t>(1u << i)) {
                    if (inPos >= inLen) return false;
                    dst[i] = inBuf[inPos++];
                }
            }
            memcpy(out + outW * 8u, dst, 8u);
            outW++;
        }
    }

    if (outWordCount) *outWordCount = outW;
    return true;
}

} /* namespace capnp */
