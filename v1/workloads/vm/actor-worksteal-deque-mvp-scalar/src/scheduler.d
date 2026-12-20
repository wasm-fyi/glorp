module scheduler;

import deque;

enum uint NUM_WORKERS = 8;
enum uint MAX_JOINS = 2048;
enum uint MAX_ACTORS = 64;
enum uint SORT_LEN = 2048;

struct JoinNode {
    int pending;
    ulong acc;
    uint parentJoin;
    TaskFn contFn;
}

struct ActorState {
    uint id;
    uint hopCount;
    ulong accum;
    uint targetActor;
}

struct Runtime {
    ChaseLevDeque[NUM_WORKERS] deques;
    JoinNode[MAX_JOINS] joins;
    uint nextJoin;
    ActorState[MAX_ACTORS] actors;
    int[SORT_LEN] sortData;
    uint[NUM_WORKERS] rngs;
    ulong tasksExecuted;
    ulong actorHops;
    ulong checksum;
}

private uint xorshift32(ref uint s) {
    s ^= s << 13;
    s ^= s >> 17;
    s ^= s << 5;
    return s;
}

void runtimeInit(ref Runtime rt, uint seed) {
    for (uint w = 0; w < NUM_WORKERS; w++) {
        dequeInit(rt.deques[w]);
        rt.rngs[w] = seed ^ (0x9E3779B9u * (w + 1));
    }
    rt.nextJoin = 1;
    rt.tasksExecuted = 0;
    rt.actorHops = 0;
    rt.checksum = 14695981039346656037UL;

    for (uint a = 0; a < MAX_ACTORS; a++) {
        rt.actors[a].id = a;
        rt.actors[a].hopCount = 0;
        rt.actors[a].accum = 0;
        rt.actors[a].targetActor = (a + 7) % MAX_ACTORS;
    }
}

uint allocJoin(ref Runtime rt, int pending, uint parentJoin, TaskFn contFn) {
    uint id = rt.nextJoin++;
    rt.joins[id].pending = pending;
    rt.joins[id].acc = 0;
    rt.joins[id].parentJoin = parentJoin;
    rt.joins[id].contFn = contFn;
    return id;
}

private void completeJoin(Runtime* rt, uint workerId, uint joinId, ulong val) {
    if (joinId == 0) return;
    rt.joins[joinId].acc += val;
    rt.joins[joinId].pending--;
    if (rt.joins[joinId].pending == 0) {
        if (rt.joins[joinId].contFn !is null) {
            TaskFrame cont;
            cont.fn = rt.joins[joinId].contFn;
            cont.arg0 = joinId;
            cont.arg1 = 0;
            cont.joinId = rt.joins[joinId].parentJoin;
            cont.payload[0] = rt.joins[joinId].acc;
            dequePushBottom(rt.deques[workerId], cont);
        } else if (rt.joins[joinId].parentJoin != 0) {
            completeJoin(rt, workerId, rt.joins[joinId].parentJoin, rt.joins[joinId].acc);
        }
    }
}

private void insertionSort(int* arr, uint lo, uint hi) {
    for (uint i = lo + 1; i < hi; i++) {
        int key = arr[i];
        int j = cast(int)i - 1;
        while (j >= cast(int)lo && arr[j] > key) {
            arr[j + 1] = arr[j];
            j--;
        }
        arr[j + 1] = key;
    }
}

extern(C) void taskQSort(void* rtPtr, uint workerId, TaskFrame* frame) {
    Runtime* rt = cast(Runtime*)rtPtr;
    uint lo = frame.arg0;
    uint hi = frame.arg1;
    if (hi - lo <= 32) {
        insertionSort(&rt.sortData[0], lo, hi);
        completeJoin(rt, workerId, frame.joinId, cast(ulong)(hi - lo));
        return;
    }
    uint mid = lo + (hi - lo) / 2;
    int pivot = rt.sortData[mid];
    uint i = lo;
    uint j = hi - 1;
    while (i <= j) {
        while (rt.sortData[i] < pivot) i++;
        while (rt.sortData[j] > pivot) {
            if (j == 0) break;
            j--;
        }
        if (i <= j) {
            int tmp = rt.sortData[i];
            rt.sortData[i] = rt.sortData[j];
            rt.sortData[j] = tmp;
            i++;
            if (j == 0) break;
            j--;
        }
    }

    uint childPending = 0;
    TaskFrame rightF, leftF;
    if (i < hi) childPending++;
    if (lo < j + 1) childPending++;

    if (childPending == 0) {
        completeJoin(rt, workerId, frame.joinId, 1);
        return;
    }
    uint jid = allocJoin(*rt, cast(int)childPending, frame.joinId, null);
    if (i < hi) {
        rightF.fn = &taskQSort;
        rightF.arg0 = i;
        rightF.arg1 = hi;
        rightF.joinId = jid;
        rightF.depth = frame.depth + 1;
        dequePushBottom(rt.deques[workerId], rightF);
    }
    if (lo < j + 1) {
        leftF.fn = &taskQSort;
        leftF.arg0 = lo;
        leftF.arg1 = j + 1;
        leftF.joinId = jid;
        leftF.depth = frame.depth + 1;
        dequePushBottom(rt.deques[workerId], leftF);
    }
}

private bool isPrime(uint n) {
    if (n < 2) return false;
    if (n == 2 || n == 3) return true;
    if ((n & 1) == 0 || (n % 3) == 0) return false;
    for (uint d = 5; d * d <= n; d += 6) {
        if ((n % d) == 0 || (n % (d + 2)) == 0) return false;
    }
    return true;
}

extern(C) void taskPrimeReduce(void* rtPtr, uint workerId, TaskFrame* frame) {
    Runtime* rt = cast(Runtime*)rtPtr;
    uint lo = frame.arg0;
    uint hi = frame.arg1;
    if (hi - lo <= 64) {
        ulong sum = 0;
        for (uint n = lo; n < hi; n++) {
            if (isPrime(n)) sum += cast(ulong)n * 31UL + 1UL;
        }
        completeJoin(rt, workerId, frame.joinId, sum);
        return;
    }
    uint mid = lo + (hi - lo) / 2;
    uint jid = allocJoin(*rt, 2, frame.joinId, null);

    TaskFrame r;
    r.fn = &taskPrimeReduce;
    r.arg0 = mid;
    r.arg1 = hi;
    r.joinId = jid;
    r.depth = frame.depth + 1;
    dequePushBottom(rt.deques[workerId], r);

    TaskFrame l;
    l.fn = &taskPrimeReduce;
    l.arg0 = lo;
    l.arg1 = mid;
    l.joinId = jid;
    l.depth = frame.depth + 1;
    dequePushBottom(rt.deques[workerId], l);
}

extern(C) void taskActorMsg(void* rtPtr, uint workerId, TaskFrame* frame) {
    Runtime* rt = cast(Runtime*)rtPtr;
    uint aid = frame.actorId % MAX_ACTORS;
    uint hopsLeft = frame.arg0;
    ulong msgVal = frame.payload[0];

    rt.actors[aid].hopCount++;
    rt.actors[aid].accum ^= (msgVal * 6364136223846793005UL + cast(ulong)aid);
    rt.actorHops++;

    if (hopsLeft <= 1) {
        completeJoin(rt, workerId, frame.joinId, rt.actors[aid].accum);
        return;
    }

    uint nextActor = (rt.actors[aid].targetActor + (hopsLeft & 3)) % MAX_ACTORS;
    TaskFrame nextF;
    nextF.fn = &taskActorMsg;
    nextF.actorId = nextActor;
    nextF.arg0 = hopsLeft - 1;
    nextF.joinId = frame.joinId;
    nextF.payload[0] = msgVal ^ (cast(ulong)workerId + 0x9E3779B97F4A7C15UL);
    dequePushBottom(rt.deques[workerId], nextF);
}

void runWorkStealingLoop(ref Runtime rt) {
    TaskFrame[8] stolenBatch;
    TaskFrame frame;

    while (true) {
        bool anyWork = false;
        for (uint w = 0; w < NUM_WORKERS; w++) {
            // Execute up to 4 local LIFO tasks per quantum
            for (uint q = 0; q < 4; q++) {
                if (dequePopBottom(rt.deques[w], &frame)) {
                    anyWork = true;
                    rt.tasksExecuted++;
                    frame.fn(&rt, w, &frame);
                } else {
                    break;
                }
            }

            // If local deque is empty, attempt FIFO steal (batch or single) from peers
            if (dequeSize(rt.deques[w]) == 0) {
                uint start = xorshift32(rt.rngs[w]) % NUM_WORKERS;
                for (uint probe = 0; probe < NUM_WORKERS - 1; probe++) {
                    uint victim = (start + probe) % NUM_WORKERS;
                    if (victim == w) victim = (victim + 1) % NUM_WORKERS;
                    long vsz = dequeSize(rt.deques[victim]);
                    if (vsz > 0) {
                        uint got = dequeStealBatch(rt.deques[victim], &stolenBatch[0], 4);
                        if (got > 0) {
                            anyWork = true;
                            // Execute first stolen frame immediately, push remaining locally
                            for (uint k = 1; k < got; k++) {
                                dequePushBottom(rt.deques[w], stolenBatch[k]);
                            }
                            rt.tasksExecuted++;
                            stolenBatch[0].fn(&rt, w, &stolenBatch[0]);
                            break;
                        }
                    }
                }
            }
        }
        if (!anyWork) break;
    }
}
