#include "arena.hpp"
#include "glorp_shim.h"

namespace capnp {

MessageBuilder::MessageBuilder(uint32_t initialSegWords, uint32_t growthWords)
    : segCount_(0),
      initialSegWords_(initialSegWords < 4u ? 4u : initialSegWords),
      growthWords_(growthWords < 4u ? 4u : growthWords),
      singleFarCount_(0),
      doubleFarCount_(0) {
    memset(segs_, 0, sizeof(segs_));
    /* Segment 0 always begins with 1 reserved root pointer word */
    addSegment(initialSegWords_);
    segs_[0].usedWords = 1u;
}

MessageBuilder::~MessageBuilder() {
    for (uint32_t i = 0; i < segCount_; i++) {
        if (segs_[i].data) {
            glorp_free(segs_[i].data);
            segs_[i].data = nullptr;
        }
    }
}

uint32_t MessageBuilder::addSegment(uint32_t minWords) {
    if (segCount_ >= MAX_SEGMENTS) __builtin_trap();
    uint32_t cap = (segCount_ == 0) ? initialSegWords_ : growthWords_;
    if (cap < minWords) cap = minWords;
    Word *mem = static_cast<Word *>(glorp_malloc(static_cast<size_t>(cap) * sizeof(Word)));
    if (!mem) __builtin_trap();
    /* Bulk-memory zero fill */
    memset(mem, 0, static_cast<size_t>(cap) * sizeof(Word));
    uint32_t id = segCount_++;
    segs_[id].data = mem;
    segs_[id].capacityWords = cap;
    segs_[id].usedWords = 0u;
    return id;
}

AllocResult MessageBuilder::allocate(uint32_t words, uint32_t preferredSeg, bool forceNewSegment) {
    if (!forceNewSegment && preferredSeg < segCount_) {
        MutableSegment &s = segs_[preferredSeg];
        if (s.capacityWords - s.usedWords >= words) {
            uint32_t off = s.usedWords;
            s.usedWords += words;
            return AllocResult{ preferredSeg, off, s.data + off };
        }
    }
    /* Try most recently created segment if not forcing a fresh one */
    if (!forceNewSegment && segCount_ > 0) {
        uint32_t last = segCount_ - 1u;
        MutableSegment &s = segs_[last];
        if (s.capacityWords - s.usedWords >= words) {
            uint32_t off = s.usedWords;
            s.usedWords += words;
            return AllocResult{ last, off, s.data + off };
        }
    }
    uint32_t id = addSegment(words);
    MutableSegment &s = segs_[id];
    uint32_t off = s.usedWords;
    s.usedWords += words;
    return AllocResult{ id, off, s.data + off };
}

AllocResult MessageBuilder::allocateLandingPad(uint32_t words, uint32_t targetSeg) {
    if (targetSeg < segCount_) {
        MutableSegment &s = segs_[targetSeg];
        if (s.capacityWords - s.usedWords >= words) {
            uint32_t off = s.usedWords;
            s.usedWords += words;
            return AllocResult{ targetSeg, off, s.data + off };
        }
    }
    /* Reuse any existing segment (other than seg 0) with space for the 2-word double-far pad */
    for (uint32_t i = segCount_; i > 1u; i--) {
        uint32_t sid = i - 1u;
        if (sid == targetSeg) continue;
        MutableSegment &s = segs_[sid];
        if (s.capacityWords - s.usedWords >= words) {
            uint32_t off = s.usedWords;
            s.usedWords += words;
            return AllocResult{ sid, off, s.data + off };
        }
    }
    /* No space available -> allocate a new segment for landing pads */
    uint32_t id = addSegment(words < 16u ? 16u : words);
    MutableSegment &s = segs_[id];
    uint32_t off = s.usedWords;
    s.usedWords += words;
    return AllocResult{ id, off, s.data + off };
}

size_t MessageBuilder::serializeFramed(Word **outWords) const {
    if (segCount_ == 0) {
        *outWords = nullptr;
        return 0;
    }
    /* Framing table: u32 (segCount - 1), then segCount * u32 segment word counts, padded to 8B */
    size_t headerU32s = 1u + static_cast<size_t>(segCount_);
    size_t headerWords = (headerU32s + 1u) >> 1;

    size_t bodyWords = 0;
    for (uint32_t i = 0; i < segCount_; i++) {
        bodyWords += segs_[i].usedWords;
    }
    size_t totalWords = headerWords + bodyWords;
    Word *buf = static_cast<Word *>(glorp_malloc(totalWords * sizeof(Word)));
    if (!buf) __builtin_trap();

    /* Zero header words first so optional trailing u32 pad is 0 */
    memset(buf, 0, headerWords * sizeof(Word));
    uint32_t *hdr = reinterpret_cast<uint32_t *>(buf);
    hdr[0] = segCount_ - 1u;
    for (uint32_t i = 0; i < segCount_; i++) {
        hdr[1u + i] = segs_[i].usedWords;
    }

    size_t cursor = headerWords;
    for (uint32_t i = 0; i < segCount_; i++) {
        if (segs_[i].usedWords > 0) {
            /* Bulk-memory copy of each segment */
            memcpy(buf + cursor, segs_[i].data, static_cast<size_t>(segs_[i].usedWords) * sizeof(Word));
            cursor += segs_[i].usedWords;
        }
    }
    *outWords = buf;
    return totalWords;
}

uint32_t MessageBuilder::exportSlices(SegmentSlice *outSlices, uint32_t maxSlices) const {
    uint32_t n = segCount_ < maxSlices ? segCount_ : maxSlices;
    for (uint32_t i = 0; i < n; i++) {
        outSlices[i].data = segs_[i].data;
        outSlices[i].wordCount = segs_[i].usedWords;
    }
    return n;
}

bool MessageReader::parseFramed(const Word *words, size_t totalWords) {
    segCount_ = 0;
    if (!words || totalWords < 1u) return false;

    const uint32_t *hdr = reinterpret_cast<const uint32_t *>(words);
    uint32_t countMinusOne = hdr[0];
    if (countMinusOne >= MAX_SEGMENTS) return false;
    uint32_t count = countMinusOne + 1u;

    size_t headerWords = (static_cast<size_t>(count) + 2u) >> 1;
    if (headerWords > totalWords) return false;

    size_t cursor = headerWords;
    for (uint32_t i = 0; i < count; i++) {
        uint32_t sw = hdr[1u + i];
        if (sw > totalWords - cursor) return false;
        segs_[i].data = words + cursor;
        segs_[i].wordCount = sw;
        cursor += sw;
    }
    if (cursor != totalWords) return false;
    segCount_ = count;
    return true;
}

void MessageReader::initFromSlices(const SegmentSlice *slices, uint32_t count) {
    segCount_ = count > MAX_SEGMENTS ? MAX_SEGMENTS : count;
    for (uint32_t i = 0; i < segCount_; i++) {
        segs_[i] = slices[i];
    }
}

} /* namespace capnp */
