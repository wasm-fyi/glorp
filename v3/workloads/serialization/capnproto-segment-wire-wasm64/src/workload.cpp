#include "codec.hpp"
#include "packed.hpp"
#include "glorp_shim.h"
#include "xxhash.h"

namespace capnp {

namespace {

static size_t formatName(char *buf, const char *prefix, uint32_t id) {
    size_t n = 0;
    while (prefix[n]) { buf[n] = prefix[n]; n++; }
    char tmp[12];
    size_t d = 0;
    uint32_t v = id;
    do {
        tmp[d++] = static_cast<char>('0' + (v % 10u));
        v /= 10u;
    } while (v > 0);
    while (d > 0) buf[n++] = tmp[--d];
    buf[n] = '\0';
    return n;
}

/* Scenario A & B: Multi-segment RPC ClusterSnapshot with packed zero-compression round-trip */
uint64_t runMultiSegmentClusterRound(uint64_t seed, uint32_t nodeCount) {
    uint64_t rng = seed;
    /* Intentionally modest segment sizes (40 words) so multi-segment far & double-far pointers fire! */
    MessageBuilder builder(40u, 48u);

    /* Root ClusterSnapshot: 4 data words, 5 pointers:
       data[0..7]: clusterId (u64)
       data[8..15]: epochNs (i64)
       data[16..19]: regionCode (i32, default -1)
       data[20..21]: schemaRev (i16, default 7)
       data[22]: quorumState (i8, default -5)
       data[23]: flags bitfield (bool0=healthy default true, bool1=rebalancing)
       data[24..31]: loadFactor (f64, default 0.5)
       ptr0: clusterName (Text)
       ptr1: nodes (InlineComposite List of NodeRecord: 3 data words, 4 pointers)
       ptr2: globalHealthBits (Bit List)
       ptr3: signedDeltasI16 (TwoBytes List)
       ptr4: coordinatorCap (Capability)
    */
    StructBuilder root = initRootStruct(builder, 4u, 5u);
    root.setU64(0u, 0xC4990000ULL | seed);
    root.setI64(8u, 1734567890000000LL + static_cast<int64_t>(seed * 1000ULL));
    root.setI32(16u, -4200 + static_cast<int32_t>(seed), -1);
    root.setI16(20u, static_cast<int16_t>(-312 + static_cast<int32_t>(seed)), 7);
    root.setI8(22u, static_cast<int8_t>(-19), -5);
    root.setBool(23u * 8u + 0u, true, true);
    root.setBool(23u * 8u + 1u, (seed & 1u) != 0u, false);
    root.setF64(24u, 0.78125 + 0.03125 * static_cast<double>(seed), 0.5);

    root.setText(0u, "us-west-capnp-mesh", 18u, true);
    root.setCapability(4u, 77u + static_cast<uint32_t>(seed));

    /* Composite list of NodeRecord (3 data words, 4 pointers each), forced across segments + double-far */
    ListBuilder nodes = root.initCompositeList(1u, nodeCount, 3u, 4u, true, (seed & 1u) != 0u);
    char label[40];

    for (uint32_t i = 0; i < nodeCount; i++) {
        StructBuilder node = nodes.getCompositeStruct(i);
        uint64_t r = glorp_splitmix64(&rng);

        /* data[0..7]: nodeId (u64)
           data[8..11]: cpuTempMilliC (i32)
           data[12..13]: rackOffset (i16)
           data[14]: priorityBias (i8)
           data[15]: statusBits
           data[16..19]: throughputMbps (f32)
           data[20..23]: packetLossPpm (u32) */
        node.setU64(0u, 0xA0000000ULL + (i * 131u) + seed);
        node.setI32(8u, static_cast<int32_t>((r & 0xFFFFu) - 12000));
        node.setI16(12u, static_cast<int16_t>((static_cast<int32_t>((r >> 16) & 0x3FFu)) - 512));
        node.setI8(14u, static_cast<int8_t>((static_cast<int32_t>((r >> 28) & 0x7Fu)) - 64));
        node.setBool(15u * 8u + 0u, (i % 3u) != 0u);
        node.setBool(15u * 8u + 1u, (i % 5u) == 0u);
        node.setF32(16u, 125.5f + static_cast<float>(i & 31u) * 4.25f);
        node.setU32(20u, static_cast<uint32_t>((r >> 40) & 0x3FFu));

        /* ptr0: hostname Text */
        size_t nlen = formatName(label, "node-", i);
        node.setText(0u, label, static_cast<uint32_t>(nlen), (i % 23u) == 0u);

        /* ptr1: byte-delta histogram (Byte list) */
        ListBuilder hist = node.initList(1u, ListElemSize::Byte, 16u, (i % 29u) == 0u);
        for (uint32_t k = 0; k < 16u; k++) {
            hist.setI8(k, static_cast<int8_t>(static_cast<int32_t>((r >> (k * 3u & 56u)) & 0xFFu) - 128));
        }

        /* ptr2: nested RouteTarget sub-struct (force double-far periodically!) */
        StructBuilder route = node.initStruct(2u, 2u, 1u, (i % 19u) == 0u, (i % 13u) == 0u);
        route.setU32(0u, 0x0A000000u | (i + 1u));
        route.setI16(4u, static_cast<int16_t>(-100 + static_cast<int32_t>(i * 3u)));
        route.setI8(6u, static_cast<int8_t>((i & 15u) - 8));
        route.setU64(8u, r ^ 0x55AA55AAULL);
        route.setText(0u, "gw-primary", 10u, false);

        /* ptr3: opaque signed telemetry digest blob (Data) */
        uint8_t blob[12];
        for (uint32_t b = 0; b < 12u; b++) {
            blob[b] = static_cast<uint8_t>((r >> (b * 5u & 56u)) ^ (i + b));
        }
        node.setData(3u, blob, 12u, false);
    }

    /* Bit-packed globalHealthBits list */
    ListBuilder hbits = root.initList(2u, ListElemSize::Bit, nodeCount * 2u, false);
    for (uint32_t b = 0; b < nodeCount * 2u; b++) {
        hbits.setBool(b, ((b * 29u + seed) & 3u) != 0u);
    }

    /* Signed i16 delta list (exercises Wasm sign-extension during read) */
    ListBuilder deltas = root.initList(3u, ListElemSize::TwoBytes, 128u, true);
    for (uint32_t d = 0; d < 128u; d++) {
        int16_t val = static_cast<int16_t>((static_cast<int32_t>(glorp_splitmix64(&rng) & 0x7FFFu)) - 16384);
        deltas.setI16(d, val);
    }

    if (builder.segmentCount() < 3u || builder.singleFarCount() == 0u || builder.doubleFarCount() == 0u) {
        __builtin_trap();
    }

    /* Serialize multi-segment framed message */
    Word *framedWords = nullptr;
    size_t framedCount = builder.serializeFramed(&framedWords);
    if (!framedWords || framedCount == 0u) __builtin_trap();

    /* Cap'n Proto Packed Zero-Compression round-trip */
    size_t packedCap = framedCount * 10u + 64u;
    uint8_t *packedBuf = static_cast<uint8_t *>(glorp_malloc(packedCap));
    Word *unpackedWords = static_cast<Word *>(glorp_malloc(framedCount * sizeof(Word)));
    if (!packedBuf || !unpackedWords) __builtin_trap();

    size_t packedLen = packWords(framedWords, framedCount, packedBuf, packedCap);
    if (packedLen == 0u || packedLen >= framedCount * sizeof(Word)) {
        /* Packed zero-compression should shrink sparse Cap'n Proto messages */
        __builtin_trap();
    }

    size_t unpackedCount = 0;
    if (!unpackWords(packedBuf, packedLen, unpackedWords, framedCount, &unpackedCount)) {
        __builtin_trap();
    }
    if (unpackedCount != framedCount ||
        memcmp(framedWords, unpackedWords, framedCount * sizeof(Word)) != 0) {
        __builtin_trap();
    }

    /* Parse unpacked multi-segment stream & traverse with TraversalLimit */
    MessageReader reader;
    if (!reader.parseFramed(unpackedWords, unpackedCount)) __builtin_trap();

    TraversalLimit limit(262144ULL, 64u);
    StructReader rRoot;
    if (readRootStruct(reader, limit, rRoot) != DecodeStatus::Ok) __builtin_trap();

    uint64_t h = XXH64(packedBuf, packedLen, 0xCA947000ULL ^ seed);
    h = glorp_fnv1a64_u64(h, rRoot.getU64(0u));
    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(rRoot.getI64(8u)));
    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(sext32(static_cast<uint32_t>(rRoot.getI32(16u, -1)))));
    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(sext16(static_cast<uint16_t>(rRoot.getI16(20u, 7)))));
    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(sext8(static_cast<uint8_t>(rRoot.getI8(22u, -5)))));

    const char *cname = nullptr;
    uint32_t clen = 0;
    if (rRoot.getText(0u, limit, &cname, &clen) != DecodeStatus::Ok) __builtin_trap();
    h = glorp_fnv1a64_bytes(h, cname, clen);

    uint32_t capIdx = 0;
    if (rRoot.getCapability(4u, &capIdx) != DecodeStatus::Ok || capIdx != 77u + static_cast<uint32_t>(seed)) {
        __builtin_trap();
    }
    h = glorp_fnv1a64_u64(h, capIdx);

    ListReader rNodes;
    if (rRoot.getList(1u, limit, rNodes) != DecodeStatus::Ok || rNodes.size() != nodeCount) {
        __builtin_trap();
    }

    int64_t signedAccum = 0;
    for (uint32_t i = 0; i < rNodes.size(); i++) {
        StructReader rn = rNodes.getCompositeStruct(i);
        signedAccum += sext32(static_cast<uint32_t>(rn.getI32(8u)));
        signedAccum += sext16(static_cast<uint16_t>(rn.getI16(12u)));
        signedAccum += sext8(static_cast<uint8_t>(rn.getI8(14u)));
        h = glorp_fnv1a64_u64(h, rn.getU64(0u) ^ static_cast<uint64_t>(rn.getU32(20u)));

        const char *hn = nullptr;
        uint32_t hlen = 0;
        if (rn.getText(0u, limit, &hn, &hlen) != DecodeStatus::Ok) __builtin_trap();
        h = glorp_fnv1a64_bytes(h, hn, hlen);

        ListReader hist;
        if (rn.getList(1u, limit, hist) != DecodeStatus::Ok || hist.size() != 16u) __builtin_trap();
        for (uint32_t k = 0; k < 16u; k++) {
            signedAccum += sext8(static_cast<uint8_t>(hist.getI8(k)));
        }

        StructReader route;
        if (rn.getStruct(2u, limit, route) != DecodeStatus::Ok) __builtin_trap();
        signedAccum += sext16(static_cast<uint16_t>(route.getI16(4u)));
        signedAccum += sext8(static_cast<uint8_t>(route.getI8(6u)));
        h = glorp_fnv1a64_u64(h, route.getU64(8u));

        const uint8_t *blob = nullptr;
        uint32_t blen = 0;
        if (rn.getData(3u, limit, &blob, &blen) != DecodeStatus::Ok || blen != 12u) __builtin_trap();
        h = glorp_fnv1a64_bytes(h, blob, blen);
    }

    ListReader rBits;
    if (rRoot.getList(2u, limit, rBits) != DecodeStatus::Ok) __builtin_trap();
    uint32_t ones = 0;
    for (uint32_t b = 0; b < rBits.size(); b++) {
        if (rBits.getBool(b)) ones++;
    }

    ListReader rDeltas;
    if (rRoot.getList(3u, limit, rDeltas) != DecodeStatus::Ok) __builtin_trap();
    for (uint32_t d = 0; d < rDeltas.size(); d++) {
        signedAccum += sext16(static_cast<uint16_t>(rDeltas.getI16(d)));
    }

    if (limit.farHopsFollowed == 0u || limit.doubleFarHopsFollowed == 0u) __builtin_trap();
    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(signedAccum));
    h = glorp_fnv1a64_u64(h, (static_cast<uint64_t>(ones) << 32) | limit.farHopsFollowed);
    h = glorp_fnv1a64_u64(h, (static_cast<uint64_t>(limit.doubleFarHopsFollowed) << 32) | builder.segmentCount());

    glorp_free(unpackedWords);
    glorp_free(packedBuf);
    glorp_free(framedWords);
    return h;
}

/* Scenario C: Schema Evolution (V1 -> V2 upgrade with XOR defaults, V2 -> V1 downgrade, deep copy) */
uint64_t runSchemaEvolutionTest() {
    uint64_t h = glorp_fnv1a64_init();

    /* 1. Build a V1 message: 2 data words (16B), 1 pointer */
    MessageBuilder v1Builder(16u, 16u);
    StructBuilder v1 = initRootStruct(v1Builder, 2u, 1u);
    v1.setI32(0u, -7777, 100);
    v1.setI16(4u, -45, 12);
    v1.setU64(8u, 0x1122334455667788ULL);
    v1.setText(0u, "schema-v1-payload", 17u);

    Word *v1Words = nullptr;
    size_t v1Count = v1Builder.serializeFramed(&v1Words);
    MessageReader v1Reader;
    if (!v1Reader.parseFramed(v1Words, v1Count)) __builtin_trap();

    /* Read V1 wire bytes using V2 expectations (4 data words, 2 pointers):
       Fields beyond 16 bytes MUST return V2 non-zero defaults cleanly! */
    TraversalLimit lim(4096ULL, 32u);
    StructReader asV2;
    if (readRootStruct(v1Reader, lim, asV2) != DecodeStatus::Ok) __builtin_trap();
    if (asV2.getI32(0u, 100) != -7777) __builtin_trap();
    if (asV2.getI16(4u, 12) != -45) __builtin_trap();
    if (asV2.getI32(16u, -99999) != -99999) __builtin_trap(); /* upgraded V2 default */
    if (asV2.getI64(24u, -123456789LL) != -123456789LL) __builtin_trap(); /* upgraded V2 default */
    if (asV2.hasPointer(1u)) __builtin_trap(); /* absent V2 pointer */

    /* Upgrade-copy V1 struct into a full V2 canonical MessageBuilder */
    MessageBuilder upgraded(32u, 32u);
    StructBuilder v2Dst = initRootStruct(upgraded, 4u, 2u);
    if (copyStruct(asV2, v2Dst, lim) != DecodeStatus::Ok) __builtin_trap();
    v2Dst.setI32(16u, 54321, -99999);
    v2Dst.setText(1u, "upgraded-v2-ext", 15u, true);

    Word *v2Words = nullptr;
    size_t v2Count = upgraded.serializeFramed(&v2Words);
    MessageReader v2Reader;
    if (!v2Reader.parseFramed(v2Words, v2Count)) __builtin_trap();

    /* Read V2 wire bytes with V1 reader expectations (backward compatible prefix!) */
    StructReader asV1;
    if (readRootStruct(v2Reader, lim, asV1) != DecodeStatus::Ok) __builtin_trap();
    if (asV1.getI32(0u, 100) != -7777 || asV1.getI16(4u, 12) != -45) __builtin_trap();
    if (asV1.getI32(16u, -99999) != 54321) __builtin_trap();

    const char *ext = nullptr;
    uint32_t extLen = 0;
    if (asV1.getText(1u, lim, &ext, &extLen) != DecodeStatus::Ok || extLen != 15u) __builtin_trap();

    h = glorp_fnv1a64_bytes(h, ext, extLen);
    h = glorp_fnv1a64_u64(h, XXH64(v2Words, v2Count * sizeof(Word), 0xE70107E2ULL));

    glorp_free(v2Words);
    glorp_free(v1Words);
    return h;
}

/* Scenario D: Adversarial traversal-bomb, cyclic pointer, and malformed stream rejection */
uint64_t runAdversarialSecurityTests() {
    uint64_t mask = 0;

    /* Case 1: Amplification bomb — 16-element pointer list all pointing to the same 64-word struct! */
    {
        Word seg0[84];
        memset(seg0, 0, sizeof(seg0));
        /* Root at word 0 -> struct at word 1 (0 data, 1 ptr) */
        seg0[0] = encodeStructPtr(0, 0u, 1u);
        /* Word 1: ptr0 -> Pointer list of 16 elements at word 2 */
        seg0[1] = encodeListPtr(0, ListElemSize::Pointer, 16u);
        /* Words 2..17: all 16 pointers point to the SAME 64-word struct at word 18! */
        for (uint32_t i = 0; i < 16u; i++) {
            int32_t rel = 18 - static_cast<int32_t>(2u + i) - 1;
            seg0[2u + i] = encodeStructPtr(rel, 64u, 0u);
        }
        SegmentSlice slice{ seg0, 84u };
        MessageReader mr;
        mr.initFromSlices(&slice, 1u);
        /* Tight traversal budget of 200 words MUST stop the 16 * 64 = 1024-word amplification bomb! */
        TraversalLimit lim(200ULL, 64u);
        StructReader r;
        if (readRootStruct(mr, lim, r) != DecodeStatus::Ok) __builtin_trap();
        ListReader lr;
        if (r.getList(0u, lim, lr) != DecodeStatus::Ok) __builtin_trap();
        DecodeStatus bombSt = DecodeStatus::Ok;
        for (uint32_t i = 0; i < lr.size(); i++) {
            StructReader elem;
            bombSt = lr.getPointerStruct(i, lim, elem);
            if (bombSt != DecodeStatus::Ok) break;
        }
        if (bombSt != DecodeStatus::TraversalLimitExceeded) __builtin_trap();
        mask = (mask << 4) | static_cast<uint64_t>(bombSt);
    }

    /* Case 2: Self-referential cyclic struct pointer -> hits DepthLimitExceeded or TraversalLimitExceeded */
    {
        Word seg0[4];
        seg0[0] = encodeStructPtr(0, 0u, 1u);
        /* Word 1 points directly back to word 1 (offset = -1)! */
        seg0[1] = encodeStructPtr(-1, 0u, 1u);
        SegmentSlice slice{ seg0, 4u };
        MessageReader mr;
        mr.initFromSlices(&slice, 1u);
        TraversalLimit lim(10000ULL, 12u);
        StructReader cur;
        if (readRootStruct(mr, lim, cur) != DecodeStatus::Ok) __builtin_trap();
        DecodeStatus cycSt = DecodeStatus::Ok;
        for (uint32_t step = 0; step < 32u; step++) {
            StructReader next;
            cycSt = cur.getStruct(0u, lim, next);
            if (cycSt != DecodeStatus::Ok) break;
            cur = next;
        }
        /* Walking via loop resets curDepth each call, so test recursive copyStruct to hit DepthLimitExceeded! */
        MessageBuilder dummy(8u, 8u);
        StructBuilder dRoot = initRootStruct(dummy, 0u, 1u);
        TraversalLimit lim2(10000ULL, 8u);
        StructReader rootR;
        readRootStruct(mr, lim2, rootR);
        cycSt = copyStruct(rootR, dRoot, lim2);
        if (cycSt != DecodeStatus::DepthLimitExceeded) __builtin_trap();
        mask = (mask << 4) | static_cast<uint64_t>(cycSt);
    }

    /* Case 3: Out-of-bounds far pointer segment ID -> BadSegment */
    {
        Word seg0[2];
        seg0[0] = encodeFarPtr(false, 0u, 99u);
        SegmentSlice slice{ seg0, 2u };
        MessageReader mr;
        mr.initFromSlices(&slice, 1u);
        TraversalLimit lim;
        StructReader r;
        DecodeStatus st = readRootStruct(mr, lim, r);
        if (st != DecodeStatus::BadSegment) __builtin_trap();
        mask = (mask << 4) | static_cast<uint64_t>(st);
    }

    /* Case 4: Illegal triple-far pointer -> BadDoubleFar */
    {
        Word seg0[4];
        seg0[0] = encodeFarPtr(true, 1u, 0u);
        seg0[1] = encodeFarPtr(true, 0u, 0u); /* doubleFar inside pad0 is illegal! */
        seg0[2] = encodeStructPtr(0, 1u, 0u);
        SegmentSlice slice{ seg0, 4u };
        MessageReader mr;
        mr.initFromSlices(&slice, 1u);
        TraversalLimit lim;
        StructReader r;
        DecodeStatus st = readRootStruct(mr, lim, r);
        if (st != DecodeStatus::BadDoubleFar) __builtin_trap();
        mask = (mask << 4) | static_cast<uint64_t>(st);
    }

    /* Case 5: Out-of-bounds struct offset -> OutOfBounds */
    {
        Word seg0[2];
        seg0[0] = encodeStructPtr(50, 2u, 2u);
        SegmentSlice slice{ seg0, 2u };
        MessageReader mr;
        mr.initFromSlices(&slice, 1u);
        TraversalLimit lim;
        StructReader r;
        DecodeStatus st = readRootStruct(mr, lim, r);
        if (st != DecodeStatus::OutOfBounds) __builtin_trap();
        mask = (mask << 4) | static_cast<uint64_t>(st);
    }

    /* Case 6: Truncated packed zero-compression stream -> unpackWords returns false */
    {
        const uint8_t badPacked[3] = { 0xFFu, 0x11u, 0x22u }; /* claims 8 literal bytes + count */
        Word outW[4];
        size_t outCnt = 0;
        if (unpackWords(badPacked, sizeof(badPacked), outW, 4u, &outCnt)) __builtin_trap();
        mask = (mask << 4) | 0xFu;
    }

    return mask;
}

} /* namespace */

uint64_t runCapnpWorkload() {
    uint64_t acc = glorp_fnv1a64_init();
    acc = glorp_fnv1a64_u64(acc, runMultiSegmentClusterRound(1ULL, 96u));
    acc = glorp_fnv1a64_u64(acc, runMultiSegmentClusterRound(2ULL, 144u));
    acc = glorp_fnv1a64_u64(acc, runMultiSegmentClusterRound(3ULL, 180u));
    acc = glorp_fnv1a64_u64(acc, runSchemaEvolutionTest());
    acc = glorp_fnv1a64_u64(acc, runAdversarialSecurityTests());
    return acc;
}

} /* namespace capnp */
