module rrd_db;

import ring_tier;

@nogc nothrow:

enum size_t TIER_1S_CAP = 300;   // 5 minutes at 1s
enum size_t TIER_1M_CAP = 120;   // 2 hours at 1m
enum size_t TIER_1H_CAP = 72;    // 3 days at 1h
enum long STEP_1S = 1;
enum long STEP_1M = 60;
enum long STEP_1H = 3600;
enum long HEARTBEAT_SEC = 5;

struct MetricSeries
{
    @nogc nothrow:
    RingBuffer!TIER_1S_CAP tier1s;
    RingBuffer!TIER_1M_CAP tier1m;
    RingBuffer!TIER_1H_CAP tier1h;

    RollupAccum acc1s;
    RollupAccum acc1m;
    RollupAccum acc1h;

    long lastSampleTs;
    ulong ingestedSamples;
    ulong cascades1m;
    ulong cascades1h;

    void init()
    {
        tier1s.init(STEP_1S);
        tier1m.init(STEP_1M);
        tier1h.init(STEP_1H);
        acc1s.reset();
        acc1m.reset();
        acc1h.reset();
        lastSampleTs = -1;
        ingestedSamples = 0;
        cascades1m = 0;
        cascades1h = 0;
    }

    private void emit1mSlot(long b1m, const ref RollupAccum a)
    {
        if (acc1h.active != 0)
        {
            long hBucket = (b1m / STEP_1H) * STEP_1H;
            long prevHBucket = (acc1h.bucketTs / STEP_1H) * STEP_1H;
            if (hBucket > prevHBucket)
            {
                tier1h.pushSlot(prevHBucket, acc1h.sum, acc1h.minVal, acc1h.maxVal, acc1h.lastVal, acc1h.count, 1);
                cascades1h += 1;
                acc1h.reset();

                // Insert invalid gap slots in 1h ring if >1h gap occurred
                long gapH = (hBucket - prevHBucket) / STEP_1H;
                long fillCap = (gapH - 1 < cast(long)TIER_1H_CAP) ? (gapH - 1) : cast(long)TIER_1H_CAP;
                for (long g = 1; g <= fillCap; g++)
                {
                    long missTs = prevHBucket + g * STEP_1H;
                    tier1h.pushSlot(missTs, 0.0, 0.0, 0.0, 0.0, 0, 0);
                }
            }
        }

        RollupSlot tmp;
        tmp.bucketTs = (b1m / STEP_1H) * STEP_1H;
        tmp.sum = a.sum;
        tmp.minVal = a.minVal;
        tmp.maxVal = a.maxVal;
        tmp.lastVal = a.lastVal;
        tmp.count = a.count;
        tmp.valid = 1;
        acc1h.addSlot(tmp);

        tier1m.pushSlot(b1m, a.sum, a.minVal, a.maxVal, a.lastVal, a.count, 1);
        cascades1m += 1;
    }

    private void emit1sSlot(long b1s, const ref RollupAccum a)
    {
        long mBucket = (b1s / STEP_1M) * STEP_1M;
        if (acc1m.active != 0)
        {
            long prevMBucket = (acc1m.bucketTs / STEP_1M) * STEP_1M;
            if (mBucket > prevMBucket)
            {
                emit1mSlot(prevMBucket, acc1m);
                acc1m.reset();

                long gapM = (mBucket - prevMBucket) / STEP_1M;
                long fillCap = (gapM - 1 < cast(long)TIER_1M_CAP) ? (gapM - 1) : cast(long)TIER_1M_CAP;
                for (long g = 1; g <= fillCap; g++)
                {
                    long missTs = prevMBucket + g * STEP_1M;
                    tier1m.pushSlot(missTs, 0.0, 0.0, 0.0, 0.0, 0, 0);
                }
            }
        }

        RollupSlot tmp;
        tmp.bucketTs = mBucket;
        tmp.sum = a.sum;
        tmp.minVal = a.minVal;
        tmp.maxVal = a.maxVal;
        tmp.lastVal = a.lastVal;
        tmp.count = a.count;
        tmp.valid = 1;
        acc1m.addSlot(tmp);

        tier1s.pushSlot(b1s, a.sum, a.minVal, a.maxVal, a.lastVal, a.count, 1);
    }

    void record(long ts, double value)
    {
        if (lastSampleTs >= 0 && ts < lastSampleTs)
        {
            return;
        }
        lastSampleTs = ts;
        ingestedSamples += 1;

        long b1s = ts;
        if (acc1s.active != 0 && b1s > acc1s.bucketTs)
        {
            long prevB1s = acc1s.bucketTs;
            emit1sSlot(prevB1s, acc1s);
            long gap = b1s - prevB1s;
            if (gap > 1 && gap <= HEARTBEAT_SEC)
            {
                // Carry-forward within heartbeat
                double carry = acc1s.lastVal;
                for (long t = prevB1s + 1; t < b1s; t++)
                {
                    RollupAccum cAcc;
                    cAcc.reset();
                    cAcc.addSample(t, carry);
                    emit1sSlot(t, cAcc);
                }
            }
            else if (gap > HEARTBEAT_SEC)
            {
                long missStart = prevB1s + 1;
                long missCount = gap - 1;
                if (missCount > cast(long)TIER_1S_CAP)
                {
                    // Fast-forward: flush missing 1m / 1h buckets without spinning billions of iterations
                    long cur1m = (missStart / STEP_1M) * STEP_1M;
                    long dst1m = (b1s / STEP_1M) * STEP_1M;
                    if (dst1m > cur1m)
                    {
                        if (acc1m.active != 0)
                        {
                            emit1mSlot(cur1m, acc1m);
                            acc1m.reset();
                        }
                        long skipM = (dst1m - cur1m) / STEP_1M;
                        long fillM = (skipM - 1 < cast(long)TIER_1M_CAP) ? (skipM - 1) : cast(long)TIER_1M_CAP;
                        for (long g = 1; g <= fillM; g++)
                        {
                            tier1m.pushSlot(cur1m + g * STEP_1M, 0.0, 0.0, 0.0, 0.0, 0, 0);
                        }
                    }
                    missStart = b1s - cast(long)TIER_1S_CAP;
                }
                for (long t = missStart; t < b1s; t++)
                {
                    tier1s.pushSlot(t, 0.0, 0.0, 0.0, 0.0, 0, 0);
                }
            }
            acc1s.reset();
        }

        acc1s.addSample(b1s, value);
    }

    void flush()
    {
        if (acc1s.active != 0)
        {
            emit1sSlot(acc1s.bucketTs, acc1s);
            acc1s.reset();
        }
        if (acc1m.active != 0)
        {
            long mb = (acc1m.bucketTs / STEP_1M) * STEP_1M;
            emit1mSlot(mb, acc1m);
            acc1m.reset();
        }
        if (acc1h.active != 0)
        {
            long hb = (acc1h.bucketTs / STEP_1H) * STEP_1H;
            tier1h.pushSlot(hb, acc1h.sum, acc1h.minVal, acc1h.maxVal, acc1h.lastVal, acc1h.count, 1);
            cascades1h += 1;
            acc1h.reset();
        }
    }

    // Select finest tier whose retention window covers startTs..endTs
    int queryAuto(long startTs, long endTs, ConsolidationFn cf, out double outVal, out uint outSamples) const
    {
        if (startTs >= tier1s.earliestValidTs())
        {
            if (tier1s.queryRange(startTs, endTs, cf, outVal, outSamples)) return 0;
        }
        if (startTs >= tier1m.earliestValidTs())
        {
            if (tier1m.queryRange(startTs, endTs, cf, outVal, outSamples)) return 1;
        }
        if (tier1h.queryRange(startTs, endTs, cf, outVal, outSamples)) return 2;
        outVal = 0.0;
        outSamples = 0;
        return -1;
    }
}
