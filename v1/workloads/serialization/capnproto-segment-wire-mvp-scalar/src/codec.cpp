#include "codec.hpp"

namespace capnp {

namespace {

struct ResolvedPtr {
    Word     tagWord;
    uint32_t segId;
    uint32_t targetWordOff; /* resolved word offset of payload (after landing pad / offset) */
};

/* Resolves direct, single-far, and double-far pointers with strict bounds & depth checks */
DecodeStatus resolvePointer(
    const MessageReader *reader,
    uint32_t ptrSegId,
    uint32_t ptrWordOff,
    Word rawPtr,
    TraversalLimit &limit,
    ResolvedPtr &out
) {
    if (isNullPointer(rawPtr)) return DecodeStatus::NullPointer;
    if (limit.curDepth >= limit.maxDepth) return DecodeStatus::DepthLimitExceeded;

    const SegmentSlice *seg = reader->segment(ptrSegId);
    if (!seg || ptrWordOff >= seg->wordCount) return DecodeStatus::BadSegment;

    if (pointerKind(rawPtr) == PointerKind::Far) {
        FarPtrInfo far = decodeFarPtr(rawPtr);
        const SegmentSlice *tseg = reader->segment(far.segmentId);
        if (!tseg) return DecodeStatus::BadSegment;

        if (!far.doubleFar) {
            /* Single-hop far pointer: 1-word landing pad in target segment */
            if (far.wordOffset >= tseg->wordCount) return DecodeStatus::OutOfBounds;
            if (!limit.consumeWords(1u)) return DecodeStatus::TraversalLimitExceeded;
            limit.farHopsFollowed++;

            Word pad = tseg->data[far.wordOffset];
            if (isNullPointer(pad) || pointerKind(pad) == PointerKind::Far) {
                return DecodeStatus::BadDoubleFar;
            }
            int32_t rel = signExtend30(static_cast<uint32_t>(pad) >> 2);
            int64_t dest = static_cast<int64_t>(far.wordOffset) + 1LL + static_cast<int64_t>(rel);
            if (dest < 0 || static_cast<uint64_t>(dest) > tseg->wordCount) {
                return DecodeStatus::OutOfBounds;
            }
            out.tagWord = pad;
            out.segId = far.segmentId;
            out.targetWordOff = static_cast<uint32_t>(dest);
            return DecodeStatus::Ok;
        } else {
            /* Double-hop far pointer: 2-word landing pad in intermediate segment */
            if (far.wordOffset + 2u > tseg->wordCount || far.wordOffset + 2u < far.wordOffset) {
                return DecodeStatus::OutOfBounds;
            }
            if (!limit.consumeWords(2u)) return DecodeStatus::TraversalLimitExceeded;
            limit.doubleFarHopsFollowed++;

            Word pad0 = tseg->data[far.wordOffset];
            Word pad1 = tseg->data[far.wordOffset + 1u];
            if (pointerKind(pad0) != PointerKind::Far) return DecodeStatus::BadDoubleFar;
            FarPtrInfo far2 = decodeFarPtr(pad0);
            if (far2.doubleFar) return DecodeStatus::BadDoubleFar; /* no triple-far allowed */

            const SegmentSlice *dseg = reader->segment(far2.segmentId);
            if (!dseg || far2.wordOffset > dseg->wordCount) return DecodeStatus::BadSegment;

            /* pad1 carries the struct/list descriptor with offset == 0 */
            if (pointerKind(pad1) == PointerKind::Far || isNullPointer(pad1)) {
                return DecodeStatus::BadDoubleFar;
            }
            if (signExtend30(static_cast<uint32_t>(pad1) >> 2) != 0) {
                return DecodeStatus::BadDoubleFar;
            }
            out.tagWord = pad1;
            out.segId = far2.segmentId;
            out.targetWordOff = far2.wordOffset;
            return DecodeStatus::Ok;
        }
    }

    /* Direct pointer in same segment */
    if (pointerKind(rawPtr) == PointerKind::Other) {
        out.tagWord = rawPtr;
        out.segId = ptrSegId;
        out.targetWordOff = ptrWordOff;
        return DecodeStatus::Ok;
    }

    int32_t rel = signExtend30(static_cast<uint32_t>(rawPtr) >> 2);
    int64_t dest = static_cast<int64_t>(ptrWordOff) + 1LL + static_cast<int64_t>(rel);
    if (dest < 0 || static_cast<uint64_t>(dest) > seg->wordCount) {
        return DecodeStatus::OutOfBounds;
    }
    out.tagWord = rawPtr;
    out.segId = ptrSegId;
    out.targetWordOff = static_cast<uint32_t>(dest);
    return DecodeStatus::Ok;
}

DecodeStatus decodeStructFromPointer(
    const MessageReader *reader,
    uint32_t ptrSegId,
    uint32_t ptrWordOff,
    Word rawPtr,
    TraversalLimit &limit,
    StructReader &out
) {
    ResolvedPtr res;
    DecodeStatus st = resolvePointer(reader, ptrSegId, ptrWordOff, rawPtr, limit, res);
    if (st != DecodeStatus::Ok) return st;
    if (pointerKind(res.tagWord) != PointerKind::Struct) return DecodeStatus::WrongKind;

    StructPtrInfo info = decodeStructPtr(res.tagWord);
    uint32_t totalWords = static_cast<uint32_t>(info.dataWords) + static_cast<uint32_t>(info.ptrCount);
    const SegmentSlice *dseg = reader->segment(res.segId);
    if (!dseg || totalWords > dseg->wordCount - res.targetWordOff) {
        return DecodeStatus::OutOfBounds;
    }
    /* Cap'n Proto traversal limit accounts at least 1 word per empty struct to prevent amplification */
    if (!limit.consumeWords(totalWords == 0u ? 1u : totalWords)) {
        return DecodeStatus::TraversalLimitExceeded;
    }

    const Word *base = dseg->data + res.targetWordOff;
    out = StructReader(
        reader,
        res.segId,
        reinterpret_cast<const uint8_t *>(base),
        static_cast<uint32_t>(info.dataWords) * 8u,
        base + info.dataWords,
        info.ptrCount
    );
    return DecodeStatus::Ok;
}

DecodeStatus decodeListFromPointer(
    const MessageReader *reader,
    uint32_t ptrSegId,
    uint32_t ptrWordOff,
    Word rawPtr,
    TraversalLimit &limit,
    ListReader &out
) {
    ResolvedPtr res;
    DecodeStatus st = resolvePointer(reader, ptrSegId, ptrWordOff, rawPtr, limit, res);
    if (st != DecodeStatus::Ok) return st;
    if (pointerKind(res.tagWord) != PointerKind::List) return DecodeStatus::WrongKind;

    ListPtrInfo info = decodeListPtr(res.tagWord);
    const SegmentSlice *dseg = reader->segment(res.segId);
    if (!dseg) return DecodeStatus::BadSegment;

    if (info.elemSize == ListElemSize::InlineComposite) {
        /* Tag word precedes payload words */
        if (res.targetWordOff >= dseg->wordCount) return DecodeStatus::OutOfBounds;
        Word tag = dseg->data[res.targetWordOff];
        if (pointerKind(tag) != PointerKind::Struct) return DecodeStatus::InvalidCompositeTag;
        StructPtrInfo comp = decodeStructPtr(tag);
        uint32_t elemCount = static_cast<uint32_t>(comp.wordOffset); /* unsigned count stored in offset field */
        uint32_t payloadWords = info.elemCount;
        uint32_t elemWords = static_cast<uint32_t>(comp.dataWords) + static_cast<uint32_t>(comp.ptrCount);

        if (payloadWords > dseg->wordCount - (res.targetWordOff + 1u)) {
            return DecodeStatus::OutOfBounds;
        }
        if (static_cast<uint64_t>(elemCount) * static_cast<uint64_t>(elemWords) != payloadWords) {
            return DecodeStatus::InvalidCompositeTag;
        }
        uint64_t cost = 1ULL + (payloadWords > elemCount ? payloadWords : elemCount);
        if (!limit.consumeWords(cost)) return DecodeStatus::TraversalLimitExceeded;

        out = ListReader(
            reader,
            res.segId,
            reinterpret_cast<const uint8_t *>(dseg->data + res.targetWordOff + 1u),
            ListElemSize::InlineComposite,
            elemCount,
            comp.dataWords,
            comp.ptrCount
        );
        return DecodeStatus::Ok;
    }

    uint32_t words = listPayloadWords(info.elemSize, info.elemCount);
    if (words > dseg->wordCount - res.targetWordOff) return DecodeStatus::OutOfBounds;
    uint64_t cost = (words == 0u ? 1ULL : static_cast<uint64_t>(words));
    if (info.elemSize == ListElemSize::Void && info.elemCount > cost) cost = info.elemCount;
    if (!limit.consumeWords(cost)) return DecodeStatus::TraversalLimitExceeded;

    out = ListReader(
        reader,
        res.segId,
        reinterpret_cast<const uint8_t *>(dseg->data + res.targetWordOff),
        info.elemSize,
        info.elemCount,
        0u,
        0u
    );
    return DecodeStatus::Ok;
}

/* Helper to write a pointer from (ptrSegId, ptrWordOff) to an allocated target (targetSegId, targetWordOff)
 * with descriptor word `descWithZeroOffset` (where offset bits are 0). */
void writeLinkedPointer(
    MessageBuilder *builder,
    uint32_t ptrSegId,
    uint32_t ptrWordOff,
    uint32_t targetSegId,
    uint32_t targetWordOff,
    Word descWithZeroOffset,
    bool forceDoubleFar
) {
    Word *slot = builder->segment(ptrSegId).data + ptrWordOff;
    if (ptrSegId == targetSegId && !forceDoubleFar) {
        int32_t rel = static_cast<int32_t>(targetWordOff) - static_cast<int32_t>(ptrWordOff) - 1;
        uint32_t lo = (static_cast<uint32_t>(rel) << 2) | (static_cast<uint32_t>(descWithZeroOffset) & 3u);
        *slot = static_cast<Word>(lo) | (descWithZeroOffset & 0xFFFFFFFF00000000ULL);
        return;
    }

    /* Cross-segment: try single-hop far pointer unless forcing double-far or target segment is full */
    if (!forceDoubleFar) {
        MutableSegment &tseg = builder->segment(targetSegId);
        if (tseg.capacityWords - tseg.usedWords >= 1u) {
            uint32_t padOff = tseg.usedWords++;
            int32_t rel = static_cast<int32_t>(targetWordOff) - static_cast<int32_t>(padOff) - 1;
            uint32_t lo = (static_cast<uint32_t>(rel) << 2) | (static_cast<uint32_t>(descWithZeroOffset) & 3u);
            tseg.data[padOff] = static_cast<Word>(lo) | (descWithZeroOffset & 0xFFFFFFFF00000000ULL);
            *slot = encodeFarPtr(false, padOff, targetSegId);
            builder->recordSingleFar();
            return;
        }
    }

    /* Double-hop far pointer: 2-word landing pad in a separate segment */
    AllocResult pad = builder->allocateLandingPad(2u, targetSegId == ptrSegId ? MAX_SEGMENTS : MAX_SEGMENTS);
    pad.ptr[0] = encodeFarPtr(false, targetWordOff, targetSegId);
    pad.ptr[1] = descWithZeroOffset; /* offset field is 0 */
    *slot = encodeFarPtr(true, pad.wordOffset, pad.segmentId);
    builder->recordDoubleFar();
}

} /* namespace */

/* ---------- StructReader ---------- */

bool StructReader::getBool(uint32_t bitIdx, bool def) const {
    uint32_t byteOff = bitIdx >> 3;
    if (byteOff >= dataBytes_) return def;
    bool bit = ((data_[byteOff] >> (bitIdx & 7u)) & 1u) != 0u;
    return bit ^ def;
}

int8_t StructReader::getI8(uint32_t byteOff, int8_t def) const {
    if (byteOff >= dataBytes_) return def;
    uint8_t v = data_[byteOff] ^ static_cast<uint8_t>(def);
    return static_cast<int8_t>(v);
}

int16_t StructReader::getI16(uint32_t byteOff, int16_t def) const {
    if (byteOff + 2u > dataBytes_) return def;
    uint16_t raw;
    memcpy(&raw, data_ + byteOff, 2u);
    return static_cast<int16_t>(raw ^ static_cast<uint16_t>(def));
}

int32_t StructReader::getI32(uint32_t byteOff, int32_t def) const {
    if (byteOff + 4u > dataBytes_) return def;
    uint32_t raw;
    memcpy(&raw, data_ + byteOff, 4u);
    return static_cast<int32_t>(raw ^ static_cast<uint32_t>(def));
}

int64_t StructReader::getI64(uint32_t byteOff, int64_t def) const {
    if (byteOff + 8u > dataBytes_) return def;
    uint64_t raw;
    memcpy(&raw, data_ + byteOff, 8u);
    return static_cast<int64_t>(raw ^ static_cast<uint64_t>(def));
}

uint32_t StructReader::getU32(uint32_t byteOff, uint32_t def) const {
    if (byteOff + 4u > dataBytes_) return def;
    uint32_t raw;
    memcpy(&raw, data_ + byteOff, 4u);
    return raw ^ def;
}

uint64_t StructReader::getU64(uint32_t byteOff, uint64_t def) const {
    if (byteOff + 8u > dataBytes_) return def;
    uint64_t raw;
    memcpy(&raw, data_ + byteOff, 8u);
    return raw ^ def;
}

float StructReader::getF32(uint32_t byteOff, float def) const {
    uint32_t db;
    memcpy(&db, &def, 4u);
    uint32_t v = getU32(byteOff, db);
    float f;
    memcpy(&f, &v, 4u);
    return f;
}

double StructReader::getF64(uint32_t byteOff, double def) const {
    uint64_t db;
    memcpy(&db, &def, 8u);
    uint64_t v = getU64(byteOff, db);
    double d;
    memcpy(&d, &v, 8u);
    return d;
}

DecodeStatus StructReader::getStruct(uint16_t ptrIdx, TraversalLimit &limit, StructReader &out) const {
    if (ptrIdx >= ptrCount_) {
        out = StructReader();
        return DecodeStatus::NullPointer;
    }
    const SegmentSlice *seg = reader_->segment(segId_);
    uint32_t pWordOff = static_cast<uint32_t>((ptrs_ + ptrIdx) - seg->data);
    limit.curDepth++;
    DecodeStatus st = decodeStructFromPointer(reader_, segId_, pWordOff, ptrs_[ptrIdx], limit, out);
    limit.curDepth--;
    return st;
}

DecodeStatus StructReader::getList(uint16_t ptrIdx, TraversalLimit &limit, ListReader &out) const {
    if (ptrIdx >= ptrCount_) {
        out = ListReader();
        return DecodeStatus::NullPointer;
    }
    const SegmentSlice *seg = reader_->segment(segId_);
    uint32_t pWordOff = static_cast<uint32_t>((ptrs_ + ptrIdx) - seg->data);
    limit.curDepth++;
    DecodeStatus st = decodeListFromPointer(reader_, segId_, pWordOff, ptrs_[ptrIdx], limit, out);
    limit.curDepth--;
    return st;
}

DecodeStatus StructReader::getText(uint16_t ptrIdx, TraversalLimit &limit, const char **outPtr, uint32_t *outLen) const {
    ListReader lr;
    DecodeStatus st = getList(ptrIdx, limit, lr);
    if (st != DecodeStatus::Ok) return st;
    if (lr.elemSize() != ListElemSize::Byte || lr.size() == 0u) return DecodeStatus::InvalidTextNul;
    const char *s = reinterpret_cast<const char *>(reinterpret_cast<const uint8_t *>(&lr));
    (void)s;
    /* Verify trailing NUL byte */
    uint32_t n = lr.size();
    if (lr.getI8(n - 1u) != 0) return DecodeStatus::InvalidTextNul;
    /* Direct pointer to byte slice via getData helper */
    const uint8_t *raw = nullptr;
    uint32_t rawLen = 0;
    st = getData(ptrIdx, limit, &raw, &rawLen);
    if (st != DecodeStatus::Ok) return st;
    if (outPtr) *outPtr = reinterpret_cast<const char *>(raw);
    if (outLen) *outLen = rawLen - 1u;
    return DecodeStatus::Ok;
}

DecodeStatus StructReader::getData(uint16_t ptrIdx, TraversalLimit &limit, const uint8_t **outPtr, uint32_t *outLen) const {
    if (ptrIdx >= ptrCount_) return DecodeStatus::NullPointer;
    const SegmentSlice *seg = reader_->segment(segId_);
    uint32_t pWordOff = static_cast<uint32_t>((ptrs_ + ptrIdx) - seg->data);
    ResolvedPtr res;
    DecodeStatus st = resolvePointer(reader_, segId_, pWordOff, ptrs_[ptrIdx], limit, res);
    if (st != DecodeStatus::Ok) return st;
    if (pointerKind(res.tagWord) != PointerKind::List) return DecodeStatus::WrongKind;
    ListPtrInfo info = decodeListPtr(res.tagWord);
    if (info.elemSize != ListElemSize::Byte) return DecodeStatus::WrongKind;
    uint32_t words = bytesToWords(info.elemCount);
    const SegmentSlice *dseg = reader_->segment(res.segId);
    if (!dseg || words > dseg->wordCount - res.targetWordOff) return DecodeStatus::OutOfBounds;
    if (!limit.consumeWords(words == 0u ? 1u : words)) return DecodeStatus::TraversalLimitExceeded;
    if (outPtr) *outPtr = reinterpret_cast<const uint8_t *>(dseg->data + res.targetWordOff);
    if (outLen) *outLen = info.elemCount;
    return DecodeStatus::Ok;
}

DecodeStatus StructReader::getCapability(uint16_t ptrIdx, uint32_t *outCapIdx) const {
    if (ptrIdx >= ptrCount_) return DecodeStatus::NullPointer;
    Word w = ptrs_[ptrIdx];
    if (isNullPointer(w)) return DecodeStatus::NullPointer;
    if (pointerKind(w) != PointerKind::Other) return DecodeStatus::WrongKind;
    if (outCapIdx) *outCapIdx = decodeCapPtr(w).capIndex;
    return DecodeStatus::Ok;
}

/* ---------- ListReader ---------- */

bool ListReader::getBool(uint32_t idx) const {
    if (idx >= count_) return false;
    return ((raw_[idx >> 3] >> (idx & 7u)) & 1u) != 0u;
}

int8_t ListReader::getI8(uint32_t idx) const {
    if (idx >= count_) return 0;
    return static_cast<int8_t>(raw_[idx]);
}

int16_t ListReader::getI16(uint32_t idx) const {
    if (idx >= count_) return 0;
    int16_t v;
    memcpy(&v, raw_ + static_cast<size_t>(idx) * 2u, 2u);
    return v;
}

int32_t ListReader::getI32(uint32_t idx) const {
    if (idx >= count_) return 0;
    int32_t v;
    memcpy(&v, raw_ + static_cast<size_t>(idx) * 4u, 4u);
    return v;
}

uint32_t ListReader::getU32(uint32_t idx) const {
    return static_cast<uint32_t>(getI32(idx));
}

int64_t ListReader::getI64(uint32_t idx) const {
    if (idx >= count_) return 0;
    int64_t v;
    memcpy(&v, raw_ + static_cast<size_t>(idx) * 8u, 8u);
    return v;
}

uint64_t ListReader::getU64(uint32_t idx) const {
    return static_cast<uint64_t>(getI64(idx));
}

float ListReader::getF32(uint32_t idx) const {
    uint32_t u = getU32(idx);
    float f;
    memcpy(&f, &u, 4u);
    return f;
}

StructReader ListReader::getCompositeStruct(uint32_t idx) const {
    if (idx >= count_ || elemSize_ != ListElemSize::InlineComposite) return StructReader();
    uint32_t elemWords = static_cast<uint32_t>(compDataWords_) + static_cast<uint32_t>(compPtrCount_);
    const Word *base = reinterpret_cast<const Word *>(raw_) + static_cast<size_t>(idx) * elemWords;
    return StructReader(
        reader_,
        segId_,
        reinterpret_cast<const uint8_t *>(base),
        static_cast<uint32_t>(compDataWords_) * 8u,
        base + compDataWords_,
        compPtrCount_
    );
}

DecodeStatus ListReader::getPointerStruct(uint32_t idx, TraversalLimit &limit, StructReader &out) const {
    if (idx >= count_ || elemSize_ != ListElemSize::Pointer) return DecodeStatus::OutOfBounds;
    const Word *ptrs = reinterpret_cast<const Word *>(raw_);
    const SegmentSlice *seg = reader_->segment(segId_);
    uint32_t pWordOff = static_cast<uint32_t>((ptrs + idx) - seg->data);
    limit.curDepth++;
    DecodeStatus st = decodeStructFromPointer(reader_, segId_, pWordOff, ptrs[idx], limit, out);
    limit.curDepth--;
    return st;
}

DecodeStatus ListReader::getPointerText(uint32_t idx, TraversalLimit &limit, const char **outPtr, uint32_t *outLen) const {
    if (idx >= count_ || elemSize_ != ListElemSize::Pointer) return DecodeStatus::OutOfBounds;
    const Word *ptrs = reinterpret_cast<const Word *>(raw_);
    const SegmentSlice *seg = reader_->segment(segId_);
    uint32_t pWordOff = static_cast<uint32_t>((ptrs + idx) - seg->data);
    ResolvedPtr res;
    DecodeStatus st = resolvePointer(reader_, segId_, pWordOff, ptrs[idx], limit, res);
    if (st != DecodeStatus::Ok) return st;
    if (pointerKind(res.tagWord) != PointerKind::List) return DecodeStatus::WrongKind;
    ListPtrInfo info = decodeListPtr(res.tagWord);
    if (info.elemSize != ListElemSize::Byte || info.elemCount == 0u) return DecodeStatus::InvalidTextNul;
    uint32_t words = bytesToWords(info.elemCount);
    const SegmentSlice *dseg = reader_->segment(res.segId);
    if (!dseg || words > dseg->wordCount - res.targetWordOff) return DecodeStatus::OutOfBounds;
    if (!limit.consumeWords(words)) return DecodeStatus::TraversalLimitExceeded;
    const char *s = reinterpret_cast<const char *>(dseg->data + res.targetWordOff);
    if (s[info.elemCount - 1u] != '\0') return DecodeStatus::InvalidTextNul;
    if (outPtr) *outPtr = s;
    if (outLen) *outLen = info.elemCount - 1u;
    return DecodeStatus::Ok;
}

/* ---------- StructBuilder ---------- */

uint8_t *StructBuilder::rawDataPtr() {
    return reinterpret_cast<uint8_t *>(builder_->segment(segId_).data + dataWordOff_);
}

Word *StructBuilder::ptrSlot(uint16_t ptrIdx) {
    return builder_->segment(segId_).data + ptrWordOffset(ptrIdx);
}

void StructBuilder::setBool(uint32_t bitIdx, bool v, bool def) {
    uint32_t byteOff = bitIdx >> 3;
    if (byteOff >= dataBytes()) return;
    uint8_t *p = rawDataPtr();
    uint8_t mask = static_cast<uint8_t>(1u << (bitIdx & 7u));
    if (v ^ def) p[byteOff] |= mask;
    else p[byteOff] &= static_cast<uint8_t>(~mask);
}

void StructBuilder::setI8(uint32_t byteOff, int8_t v, int8_t def) {
    if (byteOff >= dataBytes()) return;
    rawDataPtr()[byteOff] = static_cast<uint8_t>(v) ^ static_cast<uint8_t>(def);
}

void StructBuilder::setI16(uint32_t byteOff, int16_t v, int16_t def) {
    if (byteOff + 2u > dataBytes()) return;
    uint16_t enc = static_cast<uint16_t>(v) ^ static_cast<uint16_t>(def);
    memcpy(rawDataPtr() + byteOff, &enc, 2u);
}

void StructBuilder::setI32(uint32_t byteOff, int32_t v, int32_t def) {
    if (byteOff + 4u > dataBytes()) return;
    uint32_t enc = static_cast<uint32_t>(v) ^ static_cast<uint32_t>(def);
    memcpy(rawDataPtr() + byteOff, &enc, 4u);
}

void StructBuilder::setI64(uint32_t byteOff, int64_t v, int64_t def) {
    if (byteOff + 8u > dataBytes()) return;
    uint64_t enc = static_cast<uint64_t>(v) ^ static_cast<uint64_t>(def);
    memcpy(rawDataPtr() + byteOff, &enc, 8u);
}

void StructBuilder::setU32(uint32_t byteOff, uint32_t v, uint32_t def) {
    if (byteOff + 4u > dataBytes()) return;
    uint32_t enc = v ^ def;
    memcpy(rawDataPtr() + byteOff, &enc, 4u);
}

void StructBuilder::setU64(uint32_t byteOff, uint64_t v, uint64_t def) {
    if (byteOff + 8u > dataBytes()) return;
    uint64_t enc = v ^ def;
    memcpy(rawDataPtr() + byteOff, &enc, 8u);
}

void StructBuilder::setF32(uint32_t byteOff, float v, float def) {
    uint32_t vb, db;
    memcpy(&vb, &v, 4u);
    memcpy(&db, &def, 4u);
    setU32(byteOff, vb, db);
}

void StructBuilder::setF64(uint32_t byteOff, double v, double def) {
    uint64_t vb, db;
    memcpy(&vb, &v, 8u);
    memcpy(&db, &def, 8u);
    setU64(byteOff, vb, db);
}

StructBuilder StructBuilder::initStruct(
    uint16_t ptrIdx, uint16_t dw, uint16_t pc, bool forceCrossSeg, bool forceDoubleFar
) {
    uint32_t totalWords = static_cast<uint32_t>(dw) + static_cast<uint32_t>(pc);
    AllocResult a = builder_->allocate(totalWords, segId_, forceCrossSeg);
    Word desc = encodeStructPtr(0, dw, pc);
    writeLinkedPointer(builder_, segId_, ptrWordOffset(ptrIdx), a.segmentId, a.wordOffset, desc, forceDoubleFar);
    return StructBuilder(builder_, a.segmentId, a.wordOffset, dw, pc);
}

ListBuilder StructBuilder::initList(uint16_t ptrIdx, ListElemSize elemSize, uint32_t count, bool forceCrossSeg) {
    uint32_t words = listPayloadWords(elemSize, count);
    AllocResult a = builder_->allocate(words, segId_, forceCrossSeg);
    Word desc = encodeListPtr(0, elemSize, count);
    writeLinkedPointer(builder_, segId_, ptrWordOffset(ptrIdx), a.segmentId, a.wordOffset, desc, false);
    return ListBuilder(builder_, a.segmentId, a.wordOffset, elemSize, count, 0u, 0u);
}

ListBuilder StructBuilder::initCompositeList(
    uint16_t ptrIdx, uint32_t elemCount, uint16_t dw, uint16_t pc, bool forceCrossSeg, bool forceDoubleFar
) {
    uint32_t elemWords = static_cast<uint32_t>(dw) + static_cast<uint32_t>(pc);
    uint32_t payloadWords = elemCount * elemWords;
    AllocResult a = builder_->allocate(1u + payloadWords, segId_, forceCrossSeg);
    /* Write composite tag word at a.ptr[0] */
    a.ptr[0] = encodeStructPtr(static_cast<int32_t>(elemCount), dw, pc);
    Word desc = encodeListPtr(0, ListElemSize::InlineComposite, payloadWords);
    writeLinkedPointer(builder_, segId_, ptrWordOffset(ptrIdx), a.segmentId, a.wordOffset, desc, forceDoubleFar);
    return ListBuilder(builder_, a.segmentId, a.wordOffset + 1u, ListElemSize::InlineComposite, elemCount, dw, pc);
}

void StructBuilder::setText(uint16_t ptrIdx, const char *str, uint32_t len, bool forceCrossSeg) {
    uint32_t bytesWithNul = len + 1u;
    uint32_t words = bytesToWords(bytesWithNul);
    AllocResult a = builder_->allocate(words, segId_, forceCrossSeg);
    memcpy(a.ptr, str, len);
    reinterpret_cast<uint8_t *>(a.ptr)[len] = 0u;
    Word desc = encodeListPtr(0, ListElemSize::Byte, bytesWithNul);
    writeLinkedPointer(builder_, segId_, ptrWordOffset(ptrIdx), a.segmentId, a.wordOffset, desc, false);
}

void StructBuilder::setData(uint16_t ptrIdx, const uint8_t *bytes, uint32_t len, bool forceCrossSeg) {
    uint32_t words = bytesToWords(len);
    AllocResult a = builder_->allocate(words, segId_, forceCrossSeg);
    if (len > 0) memcpy(a.ptr, bytes, len);
    Word desc = encodeListPtr(0, ListElemSize::Byte, len);
    writeLinkedPointer(builder_, segId_, ptrWordOffset(ptrIdx), a.segmentId, a.wordOffset, desc, false);
}

void StructBuilder::setCapability(uint16_t ptrIdx, uint32_t capIndex) {
    *ptrSlot(ptrIdx) = encodeCapPtr(capIndex);
}

/* ---------- ListBuilder ---------- */

uint8_t *ListBuilder::rawPayload() {
    return reinterpret_cast<uint8_t *>(builder_->segment(segId_).data + payloadWordOff_);
}

void ListBuilder::setBool(uint32_t idx, bool v) {
    if (idx >= count_) return;
    uint8_t *p = rawPayload();
    uint8_t m = static_cast<uint8_t>(1u << (idx & 7u));
    if (v) p[idx >> 3] |= m;
    else p[idx >> 3] &= static_cast<uint8_t>(~m);
}

void ListBuilder::setI8(uint32_t idx, int8_t v) {
    if (idx >= count_) return;
    rawPayload()[idx] = static_cast<uint8_t>(v);
}

void ListBuilder::setI16(uint32_t idx, int16_t v) {
    if (idx >= count_) return;
    memcpy(rawPayload() + static_cast<size_t>(idx) * 2u, &v, 2u);
}

void ListBuilder::setI32(uint32_t idx, int32_t v) {
    if (idx >= count_) return;
    memcpy(rawPayload() + static_cast<size_t>(idx) * 4u, &v, 4u);
}

void ListBuilder::setU32(uint32_t idx, uint32_t v) {
    setI32(idx, static_cast<int32_t>(v));
}

void ListBuilder::setI64(uint32_t idx, int64_t v) {
    if (idx >= count_) return;
    memcpy(rawPayload() + static_cast<size_t>(idx) * 8u, &v, 8u);
}

void ListBuilder::setU64(uint32_t idx, uint64_t v) {
    setI64(idx, static_cast<int64_t>(v));
}

void ListBuilder::setF32(uint32_t idx, float v) {
    uint32_t u;
    memcpy(&u, &v, 4u);
    setU32(idx, u);
}

StructBuilder ListBuilder::getCompositeStruct(uint32_t idx) {
    uint32_t elemWords = static_cast<uint32_t>(compDataWords_) + static_cast<uint32_t>(compPtrCount_);
    return StructBuilder(
        builder_,
        segId_,
        payloadWordOff_ + idx * elemWords,
        compDataWords_,
        compPtrCount_
    );
}

void ListBuilder::setPointerText(uint32_t idx, const char *str, uint32_t len, bool forceCrossSeg) {
    if (idx >= count_ || elemSize_ != ListElemSize::Pointer) return;
    uint32_t bytesWithNul = len + 1u;
    uint32_t words = bytesToWords(bytesWithNul);
    AllocResult a = builder_->allocate(words, segId_, forceCrossSeg);
    memcpy(a.ptr, str, len);
    reinterpret_cast<uint8_t *>(a.ptr)[len] = 0u;
    Word desc = encodeListPtr(0, ListElemSize::Byte, bytesWithNul);
    writeLinkedPointer(builder_, segId_, payloadWordOff_ + idx, a.segmentId, a.wordOffset, desc, false);
}

/* ---------- Root & Deep Copy ---------- */

StructBuilder initRootStruct(MessageBuilder &builder, uint16_t dataWords, uint16_t ptrCount) {
    uint32_t totalWords = static_cast<uint32_t>(dataWords) + static_cast<uint32_t>(ptrCount);
    AllocResult a = builder.allocate(totalWords, 0u, false);
    Word desc = encodeStructPtr(0, dataWords, ptrCount);
    writeLinkedPointer(&builder, 0u, 0u, a.segmentId, a.wordOffset, desc, false);
    return StructBuilder(&builder, a.segmentId, a.wordOffset, dataWords, ptrCount);
}

DecodeStatus readRootStruct(const MessageReader &reader, TraversalLimit &limit, StructReader &out) {
    const SegmentSlice *seg0 = reader.segment(0u);
    if (!seg0 || seg0->wordCount < 1u) return DecodeStatus::OutOfBounds;
    return decodeStructFromPointer(&reader, 0u, 0u, seg0->data[0], limit, out);
}

DecodeStatus copyStruct(const StructReader &src, StructBuilder &dst, TraversalLimit &limit) {
    if (limit.curDepth >= limit.maxDepth) return DecodeStatus::DepthLimitExceeded;
    uint32_t copyBytes = src.rawDataBytes() < dst.dataBytes() ? src.rawDataBytes() : dst.dataBytes();
    if (copyBytes > 0) {
        memcpy(dst.rawDataPtr(), src.rawData(), copyBytes);
    }
    uint16_t minPtrs = src.ptrCount() < dst.ptrCount() ? src.ptrCount() : dst.ptrCount();
    limit.curDepth++;
    for (uint16_t i = 0; i < minPtrs; i++) {
        if (!src.hasPointer(i)) continue;
        const char *txt = nullptr;
        uint32_t tlen = 0;
        if (src.getText(i, limit, &txt, &tlen) == DecodeStatus::Ok) {
            dst.setText(i, txt, tlen, false);
            continue;
        }
        StructReader sub;
        DecodeStatus gst = src.getStruct(i, limit, sub);
        if (gst == DecodeStatus::Ok) {
            StructBuilder dstSub = dst.initStruct(i, static_cast<uint16_t>(sub.dataWords()), sub.ptrCount());
            DecodeStatus st = copyStruct(sub, dstSub, limit);
            if (st != DecodeStatus::Ok) {
                limit.curDepth--;
                return st;
            }
        } else if (gst == DecodeStatus::DepthLimitExceeded || gst == DecodeStatus::TraversalLimitExceeded) {
            limit.curDepth--;
            return gst;
        }
    }
    limit.curDepth--;
    return DecodeStatus::Ok;
}

} /* namespace capnp */
