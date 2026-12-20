#ifndef GLOB_COMPILER_HPP
#define GLOB_COMPILER_HPP

#include <stddef.h>
#include <stdint.h>

namespace glorp_glob {

constexpr int MAX_ATOMS = 128;
constexpr int MAX_CLASSES = 32;

enum class AtomOp : uint8_t {
    Match = 0,
    Literal,
    AnyNonSep,  // '?' (any byte except separator)
    StarSeg,    // '*' (0+ bytes except separator)
    GlobStar,   // '**' (0+ bytes including separator)
    CharClass,  // '[...]' bitmap
    Split,      // epsilon branch to out1, out2
    Jump        // epsilon jump to out1
};

struct CharBitmap {
    uint64_t words[4];

    void clear() {
        words[0] = words[1] = words[2] = words[3] = 0;
    }
    void set(uint8_t c) {
        words[c >> 6] |= (uint64_t(1) << (c & 63));
    }
    void invert() {
        words[0] = ~words[0];
        words[1] = ~words[1];
        words[2] = ~words[2];
        words[3] = ~words[3];
    }
    bool test(uint8_t c) const {
        return ((words[c >> 6] >> (c & 63)) & 1ULL) != 0;
    }
};

struct GlobAtom {
    AtomOp op;
    uint8_t ch;
    int16_t out1;
    int16_t out2;
};

struct CompiledGlob {
    GlobAtom atoms[MAX_ATOMS];
    CharBitmap classes[MAX_CLASSES];
    int atom_count;
    int class_count;
    int start_state;
    uint8_t sep; // '/' for URL paths, '.' for hostnames
    bool valid;
};

bool compile_glob(const char *pattern, size_t len, uint8_t sep, CompiledGlob &out);
bool match_glob(const CompiledGlob &g, const char *input, size_t len);

} // namespace glorp_glob

#endif
