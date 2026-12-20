#ifndef GLORP_CAPNP_WIRE_HPP
#define GLORP_CAPNP_WIRE_HPP

#include <stddef.h>
#include <stdint.h>
#include <string.h>

namespace capnp {

using Word = uint64_t;

enum class PointerKind : uint8_t {
    Struct = 0,
    List = 1,
    Far = 2,
    Other = 3,
};

enum class ListElemSize : uint8_t {
    Void = 0,
    Bit = 1,
    Byte = 2,
    TwoBytes = 3,
    FourBytes = 4,
    EightBytes = 5,
    Pointer = 6,
    InlineComposite = 7,
};

struct StructPtrInfo {
    int32_t  wordOffset;   /* signed 30-bit offset from end of pointer word */
    uint16_t dataWords;
    uint16_t ptrCount;
};

struct ListPtrInfo {
    int32_t      wordOffset; /* signed 30-bit offset from end of pointer word */
    ListElemSize elemSize;
    uint32_t     elemCount;  /* for InlineComposite: total payload words (excluding tag word) */
};

struct FarPtrInfo {
    bool     doubleFar;
    uint32_t wordOffset; /* unsigned 29-bit offset from start of target segment */
    uint32_t segmentId;
};

struct CapPtrInfo {
    uint32_t capIndex;
};

static inline PointerKind pointerKind(Word w) {
    return static_cast<PointerKind>(w & 3ULL);
}

static inline bool isNullPointer(Word w) {
    return w == 0ULL;
}

static inline int32_t signExtend30(uint32_t v) {
    return static_cast<int32_t>(v << 2) >> 2;
}

/* Explicit narrow sign-extension helpers (emit Wasm 2.0 i32/i64.extend*_s ops) */
static inline int64_t sext8(uint8_t b)   { return static_cast<int64_t>(static_cast<int8_t>(b)); }
static inline int64_t sext16(uint16_t v) { return static_cast<int64_t>(static_cast<int16_t>(v)); }
static inline int64_t sext32(uint32_t v) { return static_cast<int64_t>(static_cast<int32_t>(v)); }

static inline Word encodeStructPtr(int32_t wordOffset, uint16_t dataWords, uint16_t ptrCount) {
    uint32_t lo = (static_cast<uint32_t>(wordOffset) << 2) | 0u;
    uint32_t hi = static_cast<uint32_t>(dataWords) | (static_cast<uint32_t>(ptrCount) << 16);
    return static_cast<Word>(lo) | (static_cast<Word>(hi) << 32);
}

static inline StructPtrInfo decodeStructPtr(Word w) {
    uint32_t lo = static_cast<uint32_t>(w);
    uint32_t hi = static_cast<uint32_t>(w >> 32);
    return StructPtrInfo{
        signExtend30(lo >> 2),
        static_cast<uint16_t>(hi & 0xFFFFu),
        static_cast<uint16_t>(hi >> 16)
    };
}

static inline Word encodeListPtr(int32_t wordOffset, ListElemSize elemSize, uint32_t elemCount) {
    uint32_t lo = (static_cast<uint32_t>(wordOffset) << 2) | 1u;
    uint32_t hi = (static_cast<uint32_t>(elemSize) & 7u) | (elemCount << 3);
    return static_cast<Word>(lo) | (static_cast<Word>(hi) << 32);
}

static inline ListPtrInfo decodeListPtr(Word w) {
    uint32_t lo = static_cast<uint32_t>(w);
    uint32_t hi = static_cast<uint32_t>(w >> 32);
    return ListPtrInfo{
        signExtend30(lo >> 2),
        static_cast<ListElemSize>(hi & 7u),
        hi >> 3
    };
}

static inline Word encodeFarPtr(bool doubleFar, uint32_t targetWordOffset, uint32_t segmentId) {
    uint32_t lo = 2u | (doubleFar ? 4u : 0u) | (targetWordOffset << 3);
    return static_cast<Word>(lo) | (static_cast<Word>(segmentId) << 32);
}

static inline FarPtrInfo decodeFarPtr(Word w) {
    uint32_t lo = static_cast<uint32_t>(w);
    uint32_t hi = static_cast<uint32_t>(w >> 32);
    return FarPtrInfo{
        (lo & 4u) != 0u,
        lo >> 3,
        hi
    };
}

static inline Word encodeCapPtr(uint32_t capIndex) {
    return 3ULL | (static_cast<Word>(capIndex) << 32);
}

static inline CapPtrInfo decodeCapPtr(Word w) {
    return CapPtrInfo{ static_cast<uint32_t>(w >> 32) };
}

static inline uint32_t bytesToWords(size_t bytes) {
    return static_cast<uint32_t>((bytes + 7u) >> 3);
}

static inline uint32_t bitsToWords(uint32_t bits) {
    return (bits + 63u) >> 6;
}

static inline uint32_t listPayloadWords(ListElemSize sz, uint32_t count) {
    switch (sz) {
        case ListElemSize::Void:            return 0u;
        case ListElemSize::Bit:             return bitsToWords(count);
        case ListElemSize::Byte:            return bytesToWords(count);
        case ListElemSize::TwoBytes:        return bytesToWords(static_cast<size_t>(count) * 2u);
        case ListElemSize::FourBytes:       return bytesToWords(static_cast<size_t>(count) * 4u);
        case ListElemSize::EightBytes:      return count;
        case ListElemSize::Pointer:         return count;
        case ListElemSize::InlineComposite: return count; /* already word count */
    }
    return 0u;
}

} /* namespace capnp */

#endif /* GLORP_CAPNP_WIRE_HPP */
