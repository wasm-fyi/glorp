module main;

import bitstream;
import lpc;
import rice;
import audio_gen;

@nogc nothrow:

enum size_t FRAME_SAMPLES = 512;
enum uint NUM_FRAMES = 4;
enum uint BASE_BPS = 16;

ulong fnv1aU64(ulong h, ulong v)
{
    h ^= v;
    return h * 0x0000_0100_0000_01b3UL;
}

ulong fnv1aBytes(ulong h, const(ubyte)* data, size_t len)
{
    for (size_t i = 0; i < len; i++)
    {
        h ^= cast(ulong) data[i];
        h *= 0x0000_0100_0000_01b3UL;
    }
    return h;
}

bool encodeSubframe(
    BitWriter* bw,
    const(int)* samples,
    size_t n,
    uint bps,
    SubframeModel* modelOut,
    RicePlan* planOut
)
{
    int[FRAME_SAMPLES] res = void;
    SubframeModel model = selectBestModel(samples, n, bps, res.ptr);
    RicePlan plan = chooseRicePlan(res.ptr, n, model.order);

    // Subframe header: 1-bit pad(0) + 6-bit type + 1-bit wasted(0)
    // Fixed: 0b001000 | order; LPC: 0b100000 | (order - 1)
    uint sfType = (model.kind == PredictorKind.Fixed)
        ? (0b001000U | model.order)
        : (0b100000U | (model.order - 1));
    if (!bw.writeBits(0, 1) || !bw.writeBits(sfType, 6) || !bw.writeBits(0, 1))
        return false;

    // Warm-up samples
    for (uint i = 0; i < model.order; i++)
    {
        if (!bw.writeSignedBits(samples[i], bps))
            return false;
    }

    // LPC parameters
    if (model.kind == PredictorKind.Lpc)
    {
        if (!bw.writeBits(model.qlpPrecision - 1, 4))
            return false;
        if (!bw.writeSignedBits(model.qlpShift, 5))
            return false;
        for (uint j = 0; j < model.order; j++)
        {
            if (!bw.writeSignedBits(model.qlpCoeffs[j], model.qlpPrecision))
                return false;
        }
    }

    if (!encodeRiceResiduals(bw, res.ptr, n, model.order, &plan))
        return false;

    *modelOut = model;
    *planOut = plan;
    return true;
}

bool decodeSubframe(
    BitReader* br,
    int* samplesOut,
    size_t n,
    uint bps,
    uint* kindOut,
    uint* orderOut,
    uint* pOrderOut,
    ulong* paramHashOut
)
{
    ulong pad = 0;
    ulong sfType = 0;
    ulong wasted = 0;
    if (!br.readBits(1, &pad) || !br.readBits(6, &sfType) || !br.readBits(1, &wasted))
        return false;
    if (pad != 0 || wasted != 0)
        return false;

    PredictorKind kind = PredictorKind.Verbatim;
    uint order = 0;
    if ((sfType & 0b100000U) != 0)
    {
        kind = PredictorKind.Lpc;
        order = cast(uint)(sfType & 0b011111U) + 1;
        if (order == 0 || order > MAX_LPC_ORDER)
            return false;
    }
    else if ((sfType & 0b111000U) == 0b001000U)
    {
        kind = PredictorKind.Fixed;
        order = cast(uint)(sfType & 0b000111U);
        if (order > 4)
            return false;
    }
    else
    {
        return false;
    }

    *kindOut = cast(uint) kind;
    *orderOut = order;

    for (uint i = 0; i < order; i++)
    {
        int w = 0;
        if (!br.readSignedBits(bps, &w))
            return false;
        samplesOut[i] = w;
    }

    int[MAX_LPC_ORDER] qlpCoeffs = 0;
    uint qlpPrecision = 0;
    int qlpShift = 0;
    if (kind == PredictorKind.Lpc)
    {
        ulong precMinus1 = 0;
        if (!br.readBits(4, &precMinus1))
            return false;
        qlpPrecision = cast(uint) precMinus1 + 1;
        if (!br.readSignedBits(5, &qlpShift))
            return false;
        for (uint j = 0; j < order; j++)
        {
            if (!br.readSignedBits(qlpPrecision, &qlpCoeffs[j]))
                return false;
        }
    }

    int[FRAME_SAMPLES] res = void;
    if (!decodeRiceResiduals(br, res.ptr, n, order, pOrderOut, paramHashOut))
        return false;

    if (kind == PredictorKind.Fixed)
        reconstructFixed(samplesOut, n, order, res.ptr);
    else
        reconstructLpc(samplesOut, n, order, qlpCoeffs.ptr, qlpShift, res.ptr);

    return true;
}

bool encodeStereoFrame(
    uint frameIdx,
    const(short)* left,
    const(short)* right,
    ubyte* outBuf,
    size_t outCap,
    size_t* outLen,
    uint* chModeOut,
    ulong* modelHashOut
)
{
    int[FRAME_SAMPLES] ch0 = void;
    int[FRAME_SAMPLES] ch1 = void;
    int[FRAME_SAMPLES] mid = void;
    int[FRAME_SAMPLES] side = void;

    for (size_t i = 0; i < FRAME_SAMPLES; i++)
    {
        int l = cast(int) left[i];
        int r = cast(int) right[i];
        ch0[i] = l;
        ch1[i] = r;
        int s = l - r;
        int m = (l + r) >> 1;
        mid[i] = m;
        side[i] = s;
    }

    // Try Independent (ch0=L, ch1=R) vs Mid-Side (ch0=Mid 16-bit, ch1=Side 17-bit)
    ubyte[8192] bufInd = void;
    ubyte[8192] bufMs = void;
    BitWriter bwInd = void;
    BitWriter bwMs = void;
    bwInd.init(bufInd.ptr, 8192);
    bwMs.init(bufMs.ptr, 8192);

    SubframeModel m0 = void;
    SubframeModel m1 = void;
    SubframeModel mm = void;
    SubframeModel ms = void;
    RicePlan p0 = void;
    RicePlan p1 = void;
    RicePlan pm = void;
    RicePlan ps = void;

    if (!encodeSubframe(&bwInd, ch0.ptr, FRAME_SAMPLES, BASE_BPS, &m0, &p0))
        return false;
    if (!encodeSubframe(&bwInd, ch1.ptr, FRAME_SAMPLES, BASE_BPS, &m1, &p1))
        return false;

    if (!encodeSubframe(&bwMs, mid.ptr, FRAME_SAMPLES, BASE_BPS, &mm, &pm))
        return false;
    if (!encodeSubframe(&bwMs, side.ptr, FRAME_SAMPLES, BASE_BPS + 1, &ms, &ps))
        return false;

    bool useMidSide = bwMs.totalBits < bwInd.totalBits;
    uint chAssign = useMidSide ? 0b1010U : 0b0001U; // 1010 = mid/side, 0001 = 2ch independent
    *chModeOut = chAssign;

    // Write full FLAC-style frame: sync(14b=0x3ffe)+res(1b=0)+blocking(1b=0)+bs(4b)+sr(4b)+ch(4b)+bps(3b)+res(1b=0)+frameNo(8b)+crc8(8b)
    BitWriter fw = void;
    fw.init(outBuf, outCap);
    if (!fw.writeBits(0x3FFEUL, 14) || !fw.writeBits(0, 1) || !fw.writeBits(0, 1))
        return false;
    if (!fw.writeBits(0b1010U, 4) || !fw.writeBits(0b1001U, 4)) // 512 samples, 44.1 kHz
        return false;
    if (!fw.writeBits(chAssign, 4) || !fw.writeBits(0b100U, 3) || !fw.writeBits(0, 1)) // 16-bit
        return false;
    if (!fw.writeBits(frameIdx & 0x7fU, 8)) // UTF-8 single-byte frame number
        return false;
    fw.alignByte();
    ubyte hdrCrc = crc8Update(0, outBuf, fw.bytePos);
    if (!fw.writeBits(hdrCrc, 8))
        return false;

    if (useMidSide)
    {
        if (!encodeSubframe(&fw, mid.ptr, FRAME_SAMPLES, BASE_BPS, &mm, &pm))
            return false;
        if (!encodeSubframe(&fw, side.ptr, FRAME_SAMPLES, BASE_BPS + 1, &ms, &ps))
            return false;
        *modelHashOut = fnv1aU64(*modelHashOut, (cast(ulong) mm.order << 8) | ms.order);
    }
    else
    {
        if (!encodeSubframe(&fw, ch0.ptr, FRAME_SAMPLES, BASE_BPS, &m0, &p0))
            return false;
        if (!encodeSubframe(&fw, ch1.ptr, FRAME_SAMPLES, BASE_BPS, &m1, &p1))
            return false;
        *modelHashOut = fnv1aU64(*modelHashOut, (cast(ulong) m0.order << 8) | m1.order);
    }

    if (!fw.alignByte())
        return false;
    ushort frameCrc = crc16Update(0, outBuf, fw.bytePos);
    if (!fw.writeBits(frameCrc, 16))
        return false;

    *outLen = fw.bytePos;
    return true;
}

bool decodeStereoFrame(
    uint expectedFrameIdx,
    const(ubyte)* frameBuf,
    size_t frameLen,
    short* leftOut,
    short* rightOut,
    ulong* decodeMetaHash
)
{
    if (frameLen < 8)
        return false;

    BitReader br = void;
    br.init(frameBuf, frameLen);

    ulong sync = 0;
    ulong pad0 = 0;
    ulong blk = 0;
    ulong bsCode = 0;
    ulong srCode = 0;
    ulong chAssign = 0;
    ulong bpsCode = 0;
    ulong pad1 = 0;
    ulong frameNo = 0;
    ulong hdrCrc = 0;

    if (!br.readBits(14, &sync) || !br.readBits(1, &pad0) || !br.readBits(1, &blk))
        return false;
    if (sync != 0x3FFEUL || pad0 != 0 || blk != 0)
        return false;
    if (!br.readBits(4, &bsCode) || !br.readBits(4, &srCode))
        return false;
    if (!br.readBits(4, &chAssign) || !br.readBits(3, &bpsCode) || !br.readBits(1, &pad1))
        return false;
    if (!br.readBits(8, &frameNo))
        return false;
    if (frameNo != expectedFrameIdx)
        return false;

    ubyte expectedCrc8 = crc8Update(0, frameBuf, br.bytePos);
    if (!br.readBits(8, &hdrCrc) || hdrCrc != expectedCrc8)
        return false;

    bool isMidSide = (chAssign == 0b1010U);
    if (!isMidSide && chAssign != 0b0001U)
        return false;

    int[FRAME_SAMPLES] ch0 = void;
    int[FRAME_SAMPLES] ch1 = void;

    uint k0 = 0, o0 = 0, p0 = 0;
    uint k1 = 0, o1 = 0, p1 = 0;
    if (!decodeSubframe(&br, ch0.ptr, FRAME_SAMPLES, BASE_BPS, &k0, &o0, &p0, decodeMetaHash))
        return false;
    uint ch1Bps = isMidSide ? (BASE_BPS + 1) : BASE_BPS;
    if (!decodeSubframe(&br, ch1.ptr, FRAME_SAMPLES, ch1Bps, &k1, &o1, &p1, decodeMetaHash))
        return false;

    br.alignByte();
    if (br.bytePos + 2 != frameLen)
        return false;
    ushort expectedCrc16 = crc16Update(0, frameBuf, br.bytePos);
    ulong gotCrc16 = 0;
    if (!br.readBits(16, &gotCrc16) || gotCrc16 != expectedCrc16)
        return false;

    *decodeMetaHash = fnv1aU64(*decodeMetaHash, (cast(ulong) k0 << 24) | (o0 << 16) | (p0 << 8) | o1);

    for (size_t i = 0; i < FRAME_SAMPLES; i++)
    {
        if (isMidSide)
        {
            int m = ch0[i];
            int s = ch1[i];
            int m2 = (m << 1) | (s & 1);
            leftOut[i] = cast(short)((m2 + s) >> 1);
            rightOut[i] = cast(short)((m2 - s) >> 1);
        }
        else
        {
            leftOut[i] = cast(short) ch0[i];
            rightOut[i] = cast(short) ch1[i];
        }
    }
    return true;
}

extern (C) ulong benchmark()
{
    short[FRAME_SAMPLES] leftSrc = void;
    short[FRAME_SAMPLES] rightSrc = void;
    short[FRAME_SAMPLES] leftDec = void;
    short[FRAME_SAMPLES] rightDec = void;
    ubyte[8192] frameBuf = void;

    ulong hash = 0xcbf2_9ce4_8422_2325UL;

    for (uint f = 0; f < NUM_FRAMES; f++)
    {
        generateStereoFrame(f, leftSrc.ptr, rightSrc.ptr, FRAME_SAMPLES);

        size_t frameLen = 0;
        uint chMode = 0;
        if (!encodeStereoFrame(f, leftSrc.ptr, rightSrc.ptr, frameBuf.ptr, 8192, &frameLen, &chMode, &hash))
            return 0xdead_0001UL + f;

        hash = fnv1aU64(hash, cast(ulong) frameLen);
        hash = fnv1aU64(hash, cast(ulong) chMode);
        hash = fnv1aBytes(hash, frameBuf.ptr, frameLen);

        if (!decodeStereoFrame(f, frameBuf.ptr, frameLen, leftDec.ptr, rightDec.ptr, &hash))
            return 0xdead_0010UL + f;

        // Bit-exact verification of all 512 stereo PCM samples in frame f
        for (size_t i = 0; i < FRAME_SAMPLES; i++)
        {
            if (leftDec[i] != leftSrc[i] || rightDec[i] != rightSrc[i])
                return 0xdead_0020UL + (cast(ulong) f << 12) + i;
            hash = fnv1aU64(hash, (cast(ulong) cast(ushort) leftDec[i] << 16) | cast(ushort) rightDec[i]);
        }
    }

    return hash;
}
