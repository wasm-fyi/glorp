#ifndef GLORP_CAPNP_ARENA_HPP
#define GLORP_CAPNP_ARENA_HPP

#include "wire.hpp"

namespace capnp {

static constexpr uint32_t MAX_SEGMENTS = 256u;

struct SegmentSlice {
    const Word *data;
    uint32_t    wordCount;
};

struct MutableSegment {
    Word    *data;
    uint32_t capacityWords;
    uint32_t usedWords;
};

struct AllocResult {
    uint32_t segmentId;
    uint32_t wordOffset;
    Word    *ptr;
};

class MessageBuilder {
public:
    explicit MessageBuilder(uint32_t initialSegWords = 32u, uint32_t growthWords = 32u);
    ~MessageBuilder();

    MessageBuilder(const MessageBuilder &) = delete;
    MessageBuilder &operator=(const MessageBuilder &) = delete;

    /* Allocate `words` zero-initialized 64-bit words, preferring `preferredSeg`. */
    AllocResult allocate(uint32_t words, uint32_t preferredSeg, bool forceNewSegment = false);

    /* Allocate a 1-word or 2-word landing pad in a segment (may create a new segment). */
    AllocResult allocateLandingPad(uint32_t words, uint32_t targetSeg);

    uint32_t segmentCount() const { return segCount_; }
    const MutableSegment &segment(uint32_t id) const { return segs_[id]; }
    MutableSegment &segment(uint32_t id) { return segs_[id]; }

    /* Telemetry counters */
    uint32_t singleFarCount() const { return singleFarCount_; }
    uint32_t doubleFarCount() const { return doubleFarCount_; }
    void recordSingleFar() { singleFarCount_++; }
    void recordDoubleFar() { doubleFarCount_++; }

    /* Serialize multi-segment framing table + segment payloads into newly allocated Word buffer. */
    size_t serializeFramed(Word **outWords) const;

    /* Expose segments as read-only slices for direct zero-copy reading. */
    uint32_t exportSlices(SegmentSlice *outSlices, uint32_t maxSlices) const;

private:
    MutableSegment segs_[MAX_SEGMENTS];
    uint32_t segCount_;
    uint32_t initialSegWords_;
    uint32_t growthWords_;
    uint32_t singleFarCount_;
    uint32_t doubleFarCount_;

    uint32_t addSegment(uint32_t minWords);
};

class MessageReader {
public:
    MessageReader() : segCount_(0) {}

    bool parseFramed(const Word *words, size_t totalWords);
    void initFromSlices(const SegmentSlice *slices, uint32_t count);

    uint32_t segmentCount() const { return segCount_; }
    const SegmentSlice *segment(uint32_t id) const {
        return (id < segCount_) ? &segs_[id] : nullptr;
    }

private:
    SegmentSlice segs_[MAX_SEGMENTS];
    uint32_t     segCount_;
};

} /* namespace capnp */

#endif /* GLORP_CAPNP_ARENA_HPP */
