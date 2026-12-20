module types;

extern(C) @nogc nothrow:

enum uint RUN_CAP = 256;
enum uint MAX_RUNS = 16;
enum uint REL_CAP = RUN_CAP * MAX_RUNS; // 4096 tuples per relation

struct Tuple {
    uint rowId;
    int  key;
    int  payload;
    uint tag;
}

struct RunSlab {
    Tuple[RUN_CAP] items;
    uint len;
}

struct RelationRuns {
    RunSlab[MAX_RUNS] runs;
    uint numRuns;
}

struct JoinStats {
    ulong matchCount;
    long  payloadSum;
    ulong pairHash;
    ulong backtracks;
    ulong restoreSteps;
}
