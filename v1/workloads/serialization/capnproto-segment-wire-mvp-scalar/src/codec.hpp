#ifndef GLORP_CAPNP_CODEC_HPP
#define GLORP_CAPNP_CODEC_HPP

#include "arena.hpp"

namespace capnp {

enum class DecodeStatus : uint8_t {
    Ok = 0,
    NullPointer = 1,
    WrongKind = 2,
    OutOfBounds = 3,
    BadSegment = 4,
    BadDoubleFar = 5,
    TraversalLimitExceeded = 6,
    DepthLimitExceeded = 7,
    InvalidCompositeTag = 8,
    InvalidTextNul = 9,
};

struct TraversalLimit {
    uint64_t wordsRemaining;
    uint32_t maxDepth;
    uint32_t curDepth;
    uint32_t farHopsFollowed;
    uint32_t doubleFarHopsFollowed;

    explicit TraversalLimit(uint64_t budgetWords = 1048576ULL, uint32_t depth = 64u)
        : wordsRemaining(budgetWords),
          maxDepth(depth),
          curDepth(0),
          farHopsFollowed(0),
          doubleFarHopsFollowed(0) {}

    bool consumeWords(uint64_t w) {
        if (w > wordsRemaining) {
            wordsRemaining = 0;
            return false;
        }
        wordsRemaining -= w;
        return true;
    }
};

class StructReader;
class ListReader;
class StructBuilder;
class ListBuilder;

class StructReader {
public:
    StructReader()
        : reader_(nullptr), segId_(0), data_(nullptr), dataBytes_(0), ptrs_(nullptr), ptrCount_(0) {}

    StructReader(const MessageReader *r, uint32_t segId, const uint8_t *data, uint32_t dataBytes,
                 const Word *ptrs, uint16_t ptrCount)
        : reader_(r), segId_(segId), data_(data), dataBytes_(dataBytes), ptrs_(ptrs), ptrCount_(ptrCount) {}

    bool isNull() const { return reader_ == nullptr; }
    uint32_t dataWords() const { return dataBytes_ >> 3; }
    uint16_t ptrCount() const { return ptrCount_; }

    /* Schema-evolution-safe scalar getters with XOR defaults & explicit sign-extension */
    bool     getBool(uint32_t bitIdx, bool def = false) const;
    int8_t   getI8(uint32_t byteOff, int8_t def = 0) const;
    int16_t  getI16(uint32_t byteOff, int16_t def = 0) const;
    int32_t  getI32(uint32_t byteOff, int32_t def = 0) const;
    int64_t  getI64(uint32_t byteOff, int64_t def = 0) const;
    uint32_t getU32(uint32_t byteOff, uint32_t def = 0) const;
    uint64_t getU64(uint32_t byteOff, uint64_t def = 0) const;
    float    getF32(uint32_t byteOff, float def = 0.0f) const;
    double   getF64(uint32_t byteOff, double def = 0.0) const;

    bool hasPointer(uint16_t ptrIdx) const {
        return ptrIdx < ptrCount_ && !isNullPointer(ptrs_[ptrIdx]);
    }

    DecodeStatus getStruct(uint16_t ptrIdx, TraversalLimit &limit, StructReader &out) const;
    DecodeStatus getList(uint16_t ptrIdx, TraversalLimit &limit, ListReader &out) const;
    DecodeStatus getText(uint16_t ptrIdx, TraversalLimit &limit, const char **outPtr, uint32_t *outLen) const;
    DecodeStatus getData(uint16_t ptrIdx, TraversalLimit &limit, const uint8_t **outPtr, uint32_t *outLen) const;
    DecodeStatus getCapability(uint16_t ptrIdx, uint32_t *outCapIdx) const;

    const uint8_t *rawData() const { return data_; }
    uint32_t rawDataBytes() const { return dataBytes_; }

private:
    const MessageReader *reader_;
    uint32_t       segId_;
    const uint8_t *data_;
    uint32_t       dataBytes_;
    const Word    *ptrs_;
    uint16_t       ptrCount_;
};

class ListReader {
public:
    ListReader()
        : reader_(nullptr), segId_(0), raw_(nullptr), elemSize_(ListElemSize::Void),
          count_(0), compDataWords_(0), compPtrCount_(0) {}

    ListReader(const MessageReader *r, uint32_t segId, const uint8_t *raw,
               ListElemSize sz, uint32_t count, uint16_t compDataWords, uint16_t compPtrCount)
        : reader_(r), segId_(segId), raw_(raw), elemSize_(sz), count_(count),
          compDataWords_(compDataWords), compPtrCount_(compPtrCount) {}

    uint32_t     size() const { return count_; }
    ListElemSize elemSize() const { return elemSize_; }

    bool     getBool(uint32_t idx) const;
    int8_t   getI8(uint32_t idx) const;
    int16_t  getI16(uint32_t idx) const;
    int32_t  getI32(uint32_t idx) const;
    uint32_t getU32(uint32_t idx) const;
    int64_t  getI64(uint32_t idx) const;
    uint64_t getU64(uint32_t idx) const;
    float    getF32(uint32_t idx) const;

    StructReader getCompositeStruct(uint32_t idx) const;
    DecodeStatus getPointerStruct(uint32_t idx, TraversalLimit &limit, StructReader &out) const;
    DecodeStatus getPointerText(uint32_t idx, TraversalLimit &limit, const char **outPtr, uint32_t *outLen) const;

private:
    const MessageReader *reader_;
    uint32_t       segId_;
    const uint8_t *raw_;
    ListElemSize   elemSize_;
    uint32_t       count_;
    uint16_t       compDataWords_;
    uint16_t       compPtrCount_;
};

class StructBuilder {
public:
    StructBuilder()
        : builder_(nullptr), segId_(0), dataWordOff_(0), dataWords_(0), ptrCount_(0) {}

    StructBuilder(MessageBuilder *b, uint32_t segId, uint32_t dataWordOff, uint16_t dataWords, uint16_t ptrCount)
        : builder_(b), segId_(segId), dataWordOff_(dataWordOff), dataWords_(dataWords), ptrCount_(ptrCount) {}

    void setBool(uint32_t bitIdx, bool v, bool def = false);
    void setI8(uint32_t byteOff, int8_t v, int8_t def = 0);
    void setI16(uint32_t byteOff, int16_t v, int16_t def = 0);
    void setI32(uint32_t byteOff, int32_t v, int32_t def = 0);
    void setI64(uint32_t byteOff, int64_t v, int64_t def = 0);
    void setU32(uint32_t byteOff, uint32_t v, uint32_t def = 0);
    void setU64(uint32_t byteOff, uint64_t v, uint64_t def = 0);
    void setF32(uint32_t byteOff, float v, float def = 0.0f);
    void setF64(uint32_t byteOff, double v, double def = 0.0);

    StructBuilder initStruct(uint16_t ptrIdx, uint16_t dataWords, uint16_t ptrCount, bool forceCrossSeg = false, bool forceDoubleFar = false);
    ListBuilder   initList(uint16_t ptrIdx, ListElemSize elemSize, uint32_t count, bool forceCrossSeg = false);
    ListBuilder   initCompositeList(uint16_t ptrIdx, uint32_t elemCount, uint16_t dataWords, uint16_t ptrCount, bool forceCrossSeg = false, bool forceDoubleFar = false);
    void          setText(uint16_t ptrIdx, const char *str, uint32_t len, bool forceCrossSeg = false);
    void          setData(uint16_t ptrIdx, const uint8_t *bytes, uint32_t len, bool forceCrossSeg = false);
    void          setCapability(uint16_t ptrIdx, uint32_t capIndex);

    uint8_t *rawDataPtr();
    uint32_t dataBytes() const { return static_cast<uint32_t>(dataWords_) * 8u; }
    uint16_t dataWords() const { return dataWords_; }
    uint16_t ptrCount() const { return ptrCount_; }

private:
    MessageBuilder *builder_;
    uint32_t        segId_;
    uint32_t        dataWordOff_;
    uint16_t        dataWords_;
    uint16_t        ptrCount_;

    Word *ptrSlot(uint16_t ptrIdx);
    uint32_t ptrWordOffset(uint16_t ptrIdx) const { return dataWordOff_ + dataWords_ + ptrIdx; }
};

class ListBuilder {
public:
    ListBuilder()
        : builder_(nullptr), segId_(0), payloadWordOff_(0), elemSize_(ListElemSize::Void),
          count_(0), compDataWords_(0), compPtrCount_(0) {}

    ListBuilder(MessageBuilder *b, uint32_t segId, uint32_t payloadWordOff, ListElemSize sz,
                uint32_t count, uint16_t compDataWords, uint16_t compPtrCount)
        : builder_(b), segId_(segId), payloadWordOff_(payloadWordOff), elemSize_(sz),
          count_(count), compDataWords_(compDataWords), compPtrCount_(compPtrCount) {}

    void setBool(uint32_t idx, bool v);
    void setI8(uint32_t idx, int8_t v);
    void setI16(uint32_t idx, int16_t v);
    void setI32(uint32_t idx, int32_t v);
    void setU32(uint32_t idx, uint32_t v);
    void setI64(uint32_t idx, int64_t v);
    void setU64(uint32_t idx, uint64_t v);
    void setF32(uint32_t idx, float v);

    StructBuilder getCompositeStruct(uint32_t idx);
    void setPointerText(uint32_t idx, const char *str, uint32_t len, bool forceCrossSeg = false);

private:
    MessageBuilder *builder_;
    uint32_t        segId_;
    uint32_t        payloadWordOff_;
    ListElemSize    elemSize_;
    uint32_t        count_;
    uint16_t        compDataWords_;
    uint16_t        compPtrCount_;

    uint8_t *rawPayload();
};

/* Root accessors & deep schema-preserving copier */
StructBuilder initRootStruct(MessageBuilder &builder, uint16_t dataWords, uint16_t ptrCount);
DecodeStatus  readRootStruct(const MessageReader &reader, TraversalLimit &limit, StructReader &out);
DecodeStatus  copyStruct(const StructReader &src, StructBuilder &dst, TraversalLimit &limit);

} /* namespace capnp */

#endif /* GLORP_CAPNP_CODEC_HPP */
