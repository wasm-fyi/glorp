module ring_tier;

@nogc nothrow:

enum ConsolidationFn : ubyte
{
    AVG = 0,
    MIN = 1,
    MAX = 2,
    LAST = 3,
}

struct RollupSlot
{
    long bucketTs;
    double sum;
    double minVal;
    double maxVal;
    double lastVal;
    uint count;
    ubyte valid;
}

struct RollupAccum
{
    @nogc nothrow:
    long bucketTs;
    double sum;
    double minVal;
    double maxVal;
    double lastVal;
    uint count;
    ubyte active;

    void reset()
    {
        bucketTs = 0;
        sum = 0.0;
        minVal = 0.0;
        maxVal = 0.0;
        lastVal = 0.0;
        count = 0;
        active = 0;
    }

    void addSample(long bTs, double v)
    {
        if (active == 0)
        {
            bucketTs = bTs;
            sum = v;
            minVal = v;
            maxVal = v;
            lastVal = v;
            count = 1;
            active = 1;
        }
        else
        {
            sum += v;
            if (v < minVal) minVal = v;
            if (v > maxVal) maxVal = v;
            lastVal = v;
            count += 1;
        }
    }

    void addSlot(const ref RollupSlot s)
    {
        if (s.valid == 0 || s.count == 0) return;
        if (active == 0)
        {
            bucketTs = s.bucketTs;
            sum = s.sum;
            minVal = s.minVal;
            maxVal = s.maxVal;
            lastVal = s.lastVal;
            count = s.count;
            active = 1;
        }
        else
        {
            sum += s.sum;
            if (s.minVal < minVal) minVal = s.minVal;
            if (s.maxVal > maxVal) maxVal = s.maxVal;
            lastVal = s.lastVal;
            count += s.count;
        }
    }
}

struct RingBuffer(size_t CAP)
{
    @nogc nothrow:
    RollupSlot[CAP] slots;
    long stepSec;
    long lastBucket;
    size_t writePos;
    size_t filled;
    ulong overwrites;

    void init(long step)
    {
        stepSec = step;
        lastBucket = -1;
        writePos = 0;
        filled = 0;
        overwrites = 0;
        for (size_t i = 0; i < CAP; i++)
        {
            slots[i].bucketTs = 0;
            slots[i].sum = 0.0;
            slots[i].minVal = 0.0;
            slots[i].maxVal = 0.0;
            slots[i].lastVal = 0.0;
            slots[i].count = 0;
            slots[i].valid = 0;
        }
    }

    void pushSlot(long bTs, double sum, double minV, double maxV, double lastV, uint cnt, ubyte isValid)
    {
        if (filled == CAP)
        {
            overwrites += 1;
        }
        else
        {
            filled += 1;
        }

        slots[writePos].bucketTs = bTs;
        slots[writePos].sum = sum;
        slots[writePos].minVal = minV;
        slots[writePos].maxVal = maxV;
        slots[writePos].lastVal = lastV;
        slots[writePos].count = cnt;
        slots[writePos].valid = isValid;

        writePos = (writePos + 1) % CAP;
        lastBucket = bTs;
    }

    long earliestValidTs() const
    {
        if (filled == 0 || lastBucket < 0) return long.max;
        long span = cast(long)(filled - 1) * stepSec;
        return lastBucket - span;
    }

    bool queryRange(long startTs, long endTs, ConsolidationFn cf, out double outVal, out uint outSamples) const
    {
        outVal = 0.0;
        outSamples = 0;
        if (filled == 0) return false;

        double accSum = 0.0;
        double accMin = 0.0;
        double accMax = 0.0;
        double accLast = 0.0;
        long bestLastTs = long.min;
        uint totalCount = 0;
        bool any = false;

        // Iterate from oldest slot to newest slot
        size_t startIdx = (filled == CAP) ? writePos : 0;
        for (size_t i = 0; i < filled; i++)
        {
            size_t idx = (startIdx + i) % CAP;
            const slot = &slots[idx];
            if (slot.valid == 0 || slot.count == 0) continue;
            if (slot.bucketTs < startTs || slot.bucketTs > endTs) continue;

            if (!any)
            {
                accSum = slot.sum;
                accMin = slot.minVal;
                accMax = slot.maxVal;
                accLast = slot.lastVal;
                bestLastTs = slot.bucketTs;
                totalCount = slot.count;
                any = true;
            }
            else
            {
                accSum += slot.sum;
                if (slot.minVal < accMin) accMin = slot.minVal;
                if (slot.maxVal > accMax) accMax = slot.maxVal;
                if (slot.bucketTs >= bestLastTs)
                {
                    bestLastTs = slot.bucketTs;
                    accLast = slot.lastVal;
                }
                totalCount += slot.count;
            }
        }

        if (!any || totalCount == 0) return false;
        outSamples = totalCount;

        final switch (cf)
        {
            case ConsolidationFn.AVG:
                outVal = accSum / cast(double)totalCount;
                break;
            case ConsolidationFn.MIN:
                outVal = accMin;
                break;
            case ConsolidationFn.MAX:
                outVal = accMax;
                break;
            case ConsolidationFn.LAST:
                outVal = accLast;
                break;
        }
        return true;
    }
}
