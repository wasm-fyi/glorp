module main;

import deque;
import scheduler;

extern(C):

private __gshared Runtime gRt;

private ulong splitmix64(ref ulong state) {
    state += 0x9E3779B97F4A7C15UL;
    ulong z = state;
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL;
    return z ^ (z >> 31);
}

private ulong fnvMix(ulong h, ulong v) {
    return (h ^ v) * 1099511628211UL;
}

export ulong benchmark() {
    ulong rng = 0xAC704_DE00_57EA1_01UL;
    ulong h = 14695981039346656037UL;

    for (uint epoch = 0; epoch < 3; epoch++) {
        runtimeInit(gRt, 0x13572468u + epoch * 97u);

        // Fill sortData deterministically
        for (uint i = 0; i < SORT_LEN; i++) {
            gRt.sortData[i] = cast(int)(splitmix64(rng) & 0x7FFFFFu) - 4194304;
        }

        // 1. Seed parallel fork-join Quicksort on Worker 0 (forces work-stealing)
        uint qsortJoin = allocJoin(gRt, 1, 0, null);
        TaskFrame qf;
        qf.fn = &taskQSort;
        qf.arg0 = 0;
        qf.arg1 = SORT_LEN;
        qf.joinId = qsortJoin;
        qf.depth = 0;
        dequePushBottom(gRt.deques[0], qf);

        // 2. Seed parallel prime reduction tree on Worker 2
        uint primeJoin = allocJoin(gRt, 1, 0, null);
        TaskFrame pf;
        pf.fn = &taskPrimeReduce;
        pf.arg0 = 2;
        pf.arg1 = 4096 + epoch * 512;
        pf.joinId = primeJoin;
        pf.depth = 0;
        dequePushBottom(gRt.deques[2], pf);

        // 3. Seed 32 actor message chains across workers
        uint actorJoin = allocJoin(gRt, 32, 0, null);
        for (uint a = 0; a < 32; a++) {
            TaskFrame af;
            af.fn = &taskActorMsg;
            af.actorId = a;
            af.arg0 = 24;
            af.joinId = actorJoin;
            af.payload[0] = splitmix64(rng);
            dequePushBottom(gRt.deques[a & (NUM_WORKERS - 1)], af);
        }

        runWorkStealingLoop(gRt);

        // Verify all join barriers finished cleanly
        if (gRt.joins[qsortJoin].pending != 0 ||
            gRt.joins[primeJoin].pending != 0 ||
            gRt.joins[actorJoin].pending != 0) {
            return 0xDEAD0001UL;
        }

        // Verify sorted order of sortData
        for (uint i = 1; i < SORT_LEN; i++) {
            if (gRt.sortData[i] < gRt.sortData[i - 1]) {
                return 0xDEAD0002UL;
            }
            h = fnvMix(h, cast(ulong)cast(uint)gRt.sortData[i]);
        }

        h = fnvMix(h, gRt.joins[primeJoin].acc);
        h = fnvMix(h, gRt.joins[actorJoin].acc);
        h = fnvMix(h, gRt.tasksExecuted);
        h = fnvMix(h, gRt.actorHops);

        for (uint w = 0; w < NUM_WORKERS; w++) {
            h = fnvMix(h, gRt.deques[w].steals);
            h = fnvMix(h, gRt.deques[w].batchSteals);
            h = fnvMix(h, gRt.deques[w].bulkBytesMoved);
        }
    }

    return h;
}
