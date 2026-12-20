module rice;

import bitstream;

@nogc nothrow:

enum uint MAX_PARTITION_ORDER = 4;
enum uint MAX_PARTITIONS = 1 << MAX_PARTITION_ORDER; // 16
enum uint MAX_RICE_PARAM = 14; // 4-bit Rice parameter (0..14; 15 = verbatim escape)

struct RicePlan
{
    uint partitionOrder;
    uint[MAX_PARTITIONS] riceParams;
    uint[MAX_PARTITIONS] escapeBps;
    ulong totalBits;
}

ulong evalPartitionBits(const(int)* res, size_t count, uint* bestKOut, uint* escapeBpsOut)
{
    if (count == 0)
    {
        *bestKOut = 0;
        *escapeBpsOut = 0;
        return 4;
    }

    ulong bestBits = ulong.max;
    uint bestK = 0;

    // Search optimal Rice parameter k in 0..14
    for (uint k = 0; k <= MAX_RICE_PARAM; k++)
    {
        ulong bits = 4; // 4-bit Rice parameter header
        for (size_t i = 0; i < count; i++)
        {
            uint u = zigzagEncode(res[i]);
            bits += cast(ulong)(u >> k) + 1 + k;
            if (bits >= bestBits)
                break;
        }
        if (bits < bestBits)
        {
            bestBits = bits;
            bestK = k;
        }
    }

    // Also evaluate unencoded escape (k = 15 + 5-bit bps) in case of large impulse spikes
    int maxMag = 0;
    for (size_t i = 0; i < count; i++)
    {
        int v = res[i];
        int mag = v < 0 ? -v - 1 : v;
        if (mag > maxMag)
            maxMag = mag;
    }
    uint rawBps = 1;
    while ((1 << (rawBps - 1)) <= maxMag && rawBps < 24)
        rawBps++;
    ulong escBits = 4 + 5 + cast(ulong) count * rawBps;

    if (escBits < bestBits)
    {
        *bestKOut = 15;
        *escapeBpsOut = rawBps;
        return escBits;
    }

    *bestKOut = bestK;
    *escapeBpsOut = 0;
    return bestBits;
}

RicePlan chooseRicePlan(const(int)* res, size_t blockSize, uint predictorOrder)
{
    RicePlan best = RicePlan.init;
    best.totalBits = ulong.max;

    for (uint pOrder = 0; pOrder <= MAX_PARTITION_ORDER; pOrder++)
    {
        uint nParts = 1U << pOrder;
        size_t partLen = blockSize >> pOrder;
        if (partLen <= predictorOrder)
            break;

        RicePlan plan = RicePlan.init;
        plan.partitionOrder = pOrder;
        plan.totalBits = 2 + 4; // 2-bit method + 4-bit partition order

        size_t offset = 0;
        for (uint p = 0; p < nParts; p++)
        {
            size_t len = (p == 0) ? (partLen - predictorOrder) : partLen;
            uint k = 0;
            uint esc = 0;
            plan.totalBits += evalPartitionBits(res + offset, len, &k, &esc);
            plan.riceParams[p] = k;
            plan.escapeBps[p] = esc;
            offset += len;
        }

        if (plan.totalBits < best.totalBits)
            best = plan;
    }

    return best;
}

bool encodeRiceResiduals(
    BitWriter* bw,
    const(int)* res,
    size_t blockSize,
    uint predictorOrder,
    const(RicePlan)* plan
)
{
    // Residual coding method 00 (4-bit Rice parameters)
    if (!bw.writeBits(0, 2))
        return false;
    if (!bw.writeBits(plan.partitionOrder, 4))
        return false;

    uint nParts = 1U << plan.partitionOrder;
    size_t partLen = blockSize >> plan.partitionOrder;
    size_t offset = 0;

    for (uint p = 0; p < nParts; p++)
    {
        size_t len = (p == 0) ? (partLen - predictorOrder) : partLen;
        uint k = plan.riceParams[p];
        if (!bw.writeBits(k, 4))
            return false;

        if (k == 15)
        {
            uint bps = plan.escapeBps[p];
            if (!bw.writeBits(bps, 5))
                return false;
            for (size_t i = 0; i < len; i++)
            {
                if (!bw.writeSignedBits(res[offset + i], bps))
                    return false;
            }
        }
        else
        {
            uint remMask = (1U << k) - 1U;
            for (size_t i = 0; i < len; i++)
            {
                uint u = zigzagEncode(res[offset + i]);
                uint q = u >> k;
                uint r = u & remMask;
                if (!bw.writeUnary(q))
                    return false;
                if (k > 0 && !bw.writeBits(r, k))
                    return false;
            }
        }
        offset += len;
    }
    return true;
}

bool decodeRiceResiduals(
    BitReader* br,
    int* resOut,
    size_t blockSize,
    uint predictorOrder,
    uint* pOrderOut,
    ulong* paramHashOut
)
{
    ulong method = 0;
    ulong pOrder64 = 0;
    if (!br.readBits(2, &method) || !br.readBits(4, &pOrder64))
        return false;
    if (method != 0 || pOrder64 > MAX_PARTITION_ORDER)
        return false;

    uint pOrder = cast(uint) pOrder64;
    *pOrderOut = pOrder;
    uint nParts = 1U << pOrder;
    size_t partLen = blockSize >> pOrder;
    if (partLen <= predictorOrder)
        return false;

    size_t offset = 0;
    ulong ph = *paramHashOut;
    for (uint p = 0; p < nParts; p++)
    {
        size_t len = (p == 0) ? (partLen - predictorOrder) : partLen;
        ulong k64 = 0;
        if (!br.readBits(4, &k64))
            return false;
        uint k = cast(uint) k64;
        ph = (ph ^ k) * 0x0000_0100_0000_01b3UL;

        if (k == 15)
        {
            ulong bps64 = 0;
            if (!br.readBits(5, &bps64))
                return false;
            uint bps = cast(uint) bps64;
            for (size_t i = 0; i < len; i++)
            {
                int val = 0;
                if (!br.readSignedBits(bps, &val))
                    return false;
                resOut[offset + i] = val;
            }
        }
        else
        {
            for (size_t i = 0; i < len; i++)
            {
                uint q = 0;
                if (!br.readUnary(&q))
                    return false;
                ulong rem = 0;
                if (k > 0 && !br.readBits(k, &rem))
                    return false;
                uint u = (q << k) | cast(uint) rem;
                resOut[offset + i] = zigzagDecode(u);
            }
        }
        offset += len;
    }
    *paramHashOut = ph;
    return true;
}
