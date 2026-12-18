module merge_join;

import types;
import extsort;

extern(C) @nogc nothrow:

enum uint MARK_BUF_CAP = 512;

/// Streaming inner cursor supporting mark() and restore() across duplicate-key groups.
struct MarkRestoreCursor {
@nogc nothrow:
    KWayMerger* merger;
    Tuple[MARK_BUF_CAP] buf;
    uint bufLen;
    uint bufPos;
    bool marked;
    bool hasCurrent;
    Tuple current;

    void setup(KWayMerger* m) {
        merger = m;
        bufLen = 0;
        bufPos = 0;
        marked = false;
        hasCurrent = merger.next(&current);
    }

    void mark() {
        marked = true;
        bufLen = 0;
        bufPos = 0;
        if (hasCurrent) {
            buf[0] = current;
            bufLen = 1;
            bufPos = 1;
        }
    }

    bool advance() {
        if (marked && bufPos < bufLen) {
            current = buf[bufPos++];
            hasCurrent = true;
            return true;
        }
        hasCurrent = merger.next(&current);
        if (hasCurrent && marked && bufLen < MARK_BUF_CAP) {
            buf[bufLen++] = current;
            bufPos = bufLen;
        }
        return hasCurrent;
    }

    void restore() {
        if (!marked || bufLen == 0) return;
        bufPos = 0;
        current = buf[0];
        bufPos = 1;
        hasCurrent = true;
    }

    void clearMark() {
        marked = false;
        bufLen = 0;
        bufPos = 0;
    }
}

private ulong mix64(ulong h, ulong x) {
    h ^= x;
    h *= 0x100000001b3UL;
    h ^= h >> 31;
    return h;
}

JoinStats executeSortMergeJoin(KWayMerger* leftMerger, KWayMerger* rightMerger, MarkRestoreCursor* sCur) {
    JoinStats stats;
    stats.matchCount = 0;
    stats.payloadSum = 0;
    stats.pairHash = 0xcbf29ce484222325UL;
    stats.backtracks = 0;
    stats.restoreSteps = 0;

    Tuple rCur;
    bool rValid = leftMerger.next(&rCur);
    sCur.setup(rightMerger);

    int prevLeftKey = int.min;
    bool prevLeftValid = false;

    while (rValid) {
        if (prevLeftValid && rCur.key == prevLeftKey && sCur.marked) {
            sCur.restore();
            stats.backtracks++;
        } else if (!sCur.hasCurrent) {
            break;
        }

        if (rCur.key < sCur.current.key) {
            sCur.clearMark();
            int oldKey = rCur.key;
            rValid = leftMerger.next(&rCur);
            if (rValid && rCur.key < oldKey) {
                stats.pairHash = 0xDEAD000100000001UL;
                return stats;
            }
        } else if (rCur.key > sCur.current.key) {
            sCur.clearMark();
            int oldKey = sCur.current.key;
            sCur.advance();
            if (sCur.hasCurrent && sCur.current.key < oldKey) {
                stats.pairHash = 0xDEAD000100000002UL;
                return stats;
            }
        } else {
            // Matching key group: mark start of inner S group on first R tuple for this key
            if (!prevLeftValid || rCur.key != prevLeftKey) {
                sCur.mark();
                prevLeftKey = rCur.key;
                prevLeftValid = true;
            }

            int joinKey = rCur.key;
            while (sCur.hasCurrent && sCur.current.key == joinKey) {
                stats.matchCount++;
                stats.payloadSum += cast(long)rCur.payload + cast(long)sCur.current.payload;
                ulong pair = (cast(ulong)rCur.rowId << 32) | cast(ulong)sCur.current.rowId;
                stats.pairHash = mix64(stats.pairHash, pair ^ cast(ulong)(rCur.payload ^ sCur.current.payload));
                stats.restoreSteps++;
                sCur.advance();
            }

            rValid = leftMerger.next(&rCur);
        }
    }

    return stats;
}
