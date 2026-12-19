module ack_tracker;

import varint;
import frames;

@nogc nothrow:

enum size_t MAX_INTERVALS = 64;

struct PnInterval {
    ulong start; // inclusive
    ulong end;   // inclusive
}

// Maintains sorted disjoint received packet-number intervals and RFC 9002 RTT state
struct AckTracker {
    @nogc nothrow:
    PnInterval[MAX_INTERVALS] intervals; // sorted ascending by start
    size_t count;
    ulong ect0Count;
    ulong ect1Count;
    ulong ecnCeCount;

    // RFC 9002 RTT estimator state (microseconds)
    double smoothedRttUs;
    double rttVarUs;
    double minRttUs;
    bool hasRttSample;

    void reset() {
        count = 0;
        ect0Count = 0;
        ect1Count = 0;
        ecnCeCount = 0;
        smoothedRttUs = 333000.0; // RFC 9002 kInitialRtt = 333ms
        rttVarUs = 166500.0;
        minRttUs = 1e12;
        hasRttSample = false;
    }

    void recordEcn(ubyte ecnCode) {
        if (ecnCode == 1) ect1Count++;
        else if (ecnCode == 2) ect0Count++;
        else if (ecnCode == 3) ecnCeCount++;
    }

    void updateRtt(double latestRttUs, double ackDelayUs, double maxAckDelayUs) {
        if (latestRttUs < minRttUs) minRttUs = latestRttUs;
        if (!hasRttSample) {
            smoothedRttUs = latestRttUs;
            rttVarUs = latestRttUs * 0.5;
            hasRttSample = true;
            return;
        }
        double adj = latestRttUs;
        double cappedDelay = ackDelayUs < maxAckDelayUs ? ackDelayUs : maxAckDelayUs;
        if (latestRttUs >= minRttUs + cappedDelay) {
            adj = latestRttUs - cappedDelay;
        }
        double diff = smoothedRttUs > adj ? (smoothedRttUs - adj) : (adj - smoothedRttUs);
        rttVarUs = 0.75 * rttVarUs + 0.25 * diff;
        smoothedRttUs = 0.875 * smoothedRttUs + 0.125 * adj;
    }

    // Quantize current PTO timeout in microseconds via saturating float-to-int
    long quantizedPtoUs(uint ptoCount) {
        double pto = smoothedRttUs + (rttVarUs * 4.0 > 1000.0 ? rttVarUs * 4.0 : 1000.0);
        double mult = cast(double)(1u << (ptoCount > 8 ? 8 : ptoCount));
        return satQuantizeI64(pto * mult);
    }

    void insertPn(ulong pn) {
        // Find insertion point
        size_t idx = 0;
        while (idx < count && intervals[idx].end + 1UL < pn) {
            idx++;
        }
        if (idx < count && pn >= intervals[idx].start && pn <= intervals[idx].end) {
            return; // duplicate
        }
        bool mergeLeft = (idx < count && intervals[idx].end + 1UL == pn);
        bool mergeRight = (idx < count && pn + 1UL == intervals[idx].start);

        if (mergeLeft && idx + 1 < count && pn + 1UL == intervals[idx + 1].start) {
            // Bridge two intervals
            intervals[idx].end = intervals[idx + 1].end;
            for (size_t k = idx + 1; k + 1 < count; k++) {
                intervals[k] = intervals[k + 1];
            }
            count--;
        } else if (mergeLeft) {
            intervals[idx].end = pn;
        } else if (mergeRight) {
            intervals[idx].start = pn;
        } else {
            if (count >= MAX_INTERVALS) {
                // Drop oldest interval to keep bounded
                for (size_t k = 0; k + 1 < count; k++) intervals[k] = intervals[k + 1];
                count--;
                if (idx > 0) idx--;
            }
            for (size_t k = count; k > idx; k--) {
                intervals[k] = intervals[k - 1];
            }
            intervals[idx] = PnInterval(pn, pn);
            count++;
        }
    }

    // Build RFC 9000 Section 19.3 ACK_ECN frame from highest-to-lowest intervals
    void buildAckEcnFrame(QuicFrame* outF, ulong ackDelayEncoded) {
        memset(outF, 0, QuicFrame.sizeof);
        outF.frameType = FRAME_ACK_ECN;
        if (count == 0) return;

        size_t top = count - 1;
        outF.largestAcked = intervals[top].end;
        outF.ackDelay = ackDelayEncoded;
        outF.firstAckRange = intervals[top].end - intervals[top].start;

        uint extras = 0;
        ulong prevSmallest = intervals[top].start;
        for (size_t i = top; i > 0 && extras < MAX_ACK_RANGES; i--) {
            size_t cur = i - 1;
            // RFC 9000 Section 19.3.1: gap = prevSmallest - cur.end - 2
            ulong gap = prevSmallest - intervals[cur].end - 2UL;
            ulong rlen = intervals[cur].end - intervals[cur].start;
            outF.extraRanges[extras++] = AckGapRange(gap, rlen);
            prevSmallest = intervals[cur].start;
        }
        outF.extraRangeCount = extras;
        outF.ect0 = ect0Count;
        outF.ect1 = ect1Count;
        outF.ecnCe = ecnCeCount;
    }
}
