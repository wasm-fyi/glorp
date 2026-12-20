module deque;

extern(C) void* memcpy(void* dst, const void* src, size_t n);
extern(C) void* memset(void* dst, int c, size_t n);

extern(C) alias TaskFn = void function(void* rt, uint workerId, TaskFrame* frame);

struct TaskFrame {
    TaskFn fn;
    uint   arg0;
    uint   arg1;
    uint   joinId;
    uint   actorId;
    uint   depth;
    ulong[2] payload;
}

enum uint DEQUE_CAP = 1024;
enum uint DEQUE_MASK = DEQUE_CAP - 1;

struct ChaseLevDeque {
    long top;
    long bottom;
    uint mask;
    uint pushes;
    uint pops;
    uint steals;
    uint batchSteals;
    ulong bulkBytesMoved;
    TaskFrame[DEQUE_CAP] ring;
}

void dequeInit(ref ChaseLevDeque d) {
    d.top = 0;
    d.bottom = 0;
    d.mask = DEQUE_MASK;
    d.pushes = 0;
    d.pops = 0;
    d.steals = 0;
    d.batchSteals = 0;
    d.bulkBytesMoved = 0;
}

long dequeSize(const ref ChaseLevDeque d) {
    long sz = d.bottom - d.top;
    return sz > 0 ? sz : 0;
}

bool dequePushBottom(ref ChaseLevDeque d, const ref TaskFrame frame) {
    long b = d.bottom;
    long t = d.top;
    if (b - t >= DEQUE_CAP) {
        return false;
    }
    memcpy(&d.ring[cast(uint)b & d.mask], &frame, TaskFrame.sizeof);
    d.bulkBytesMoved += TaskFrame.sizeof;
    d.bottom = b + 1;
    d.pushes++;
    return true;
}

bool dequePopBottom(ref ChaseLevDeque d, TaskFrame* outFrame) {
    long b = d.bottom - 1;
    d.bottom = b;
    long t = d.top;
    if (t <= b) {
        memcpy(outFrame, &d.ring[cast(uint)b & d.mask], TaskFrame.sizeof);
        d.bulkBytesMoved += TaskFrame.sizeof;
        if (t == b) {
            d.bottom = t + 1;
            d.top = t + 1;
        }
        d.pops++;
        return true;
    } else {
        d.bottom = t;
        return false;
    }
}

bool dequeStealTop(ref ChaseLevDeque d, TaskFrame* outFrame) {
    long t = d.top;
    long b = d.bottom;
    if (t < b) {
        memcpy(outFrame, &d.ring[cast(uint)t & d.mask], TaskFrame.sizeof);
        d.bulkBytesMoved += TaskFrame.sizeof;
        d.top = t + 1;
        d.steals++;
        return true;
    }
    return false;
}

/// Bulk-memory half-steal: steals up to min(size/2, maxBatch) contiguous FIFO frames.
uint dequeStealBatch(ref ChaseLevDeque victim, TaskFrame* dstBuf, uint maxBatch) {
    long t = victim.top;
    long b = victim.bottom;
    long avail = b - t;
    if (avail <= 1) {
        if (avail == 1 && dequeStealTop(victim, dstBuf)) {
            return 1;
        }
        return 0;
    }
    uint take = cast(uint)(avail / 2);
    if (take > maxBatch) take = maxBatch;
    if (take == 0) take = 1;

    uint startIdx = cast(uint)t & victim.mask;
    uint firstPart = DEQUE_CAP - startIdx;
    if (firstPart >= take) {
        memcpy(dstBuf, &victim.ring[startIdx], take * TaskFrame.sizeof);
    } else {
        memcpy(dstBuf, &victim.ring[startIdx], firstPart * TaskFrame.sizeof);
        memcpy(dstBuf + firstPart, &victim.ring[0], (take - firstPart) * TaskFrame.sizeof);
    }
    victim.bulkBytesMoved += cast(ulong)take * TaskFrame.sizeof;
    victim.top = t + cast(long)take;
    victim.batchSteals++;
    victim.steals += take;
    return take;
}
