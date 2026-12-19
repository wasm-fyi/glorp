#ifndef GLORP_CAPNP_PACKED_HPP
#define GLORP_CAPNP_PACKED_HPP

#include "wire.hpp"

namespace capnp {

/* Cap'n Proto packed zero-compression wire codec.
 * Returns packed byte length, or 0 on capacity overflow. */
size_t packWords(const Word *inWords, size_t wordCount, uint8_t *outBuf, size_t outCap);

/* Unpacks Cap'n Proto packed byte stream into 64-bit words.
 * Returns true on valid complete stream, setting *outWordCount. */
bool unpackWords(
    const uint8_t *inBuf,
    size_t inLen,
    Word *outWords,
    size_t outCapWords,
    size_t *outWordCount
);

} /* namespace capnp */

#endif /* GLORP_CAPNP_PACKED_HPP */
