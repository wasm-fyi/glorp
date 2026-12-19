module json_log;

import delta_types;

@nogc nothrow:

private ulong splitmix(ref ulong state) {
    state += 0x9e3779b97f4a7c15UL;
    ulong z = state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

private void formatFilePath(char* dst, size_t cap, uint ver, uint idx, const(char)[] reg, const(char)[] dt) {
    // e.g. "region=us-east/dt=2026-12-01/part-0003-0012.parquet"
    size_t pos = 0;
    void appendSlice(const(char)[] s) {
        for (size_t i = 0; i < s.length && pos + 1 < cap; i++) {
            dst[pos++] = s[i];
        }
    }
    void appendDec4(uint v) {
        if (pos + 4 >= cap) return;
        dst[pos++] = cast(char)('0' + (v / 1000) % 10);
        dst[pos++] = cast(char)('0' + (v / 100) % 10);
        dst[pos++] = cast(char)('0' + (v / 10) % 10);
        dst[pos++] = cast(char)('0' + (v % 10));
    }
    appendSlice("region=");
    appendSlice(reg);
    appendSlice("/dt=");
    appendSlice(dt);
    appendSlice("/part-");
    appendDec4(ver);
    appendSlice("-");
    appendDec4(idx);
    appendSlice(".parquet");
    dst[pos] = '\0';
}

private DeltaActionRaw makeAddAction(
    uint ver, uint idx, ref ulong rng, const(char)[] reg, const(char)[] dt,
    long baseTs, long baseAmount, long numRecs) {
    DeltaActionRaw a;
    memset(&a, 0, DeltaActionRaw.sizeof);
    a.kind = DeltaActionKind.ACT_ADD;
    formatFilePath(a.path.ptr, a.path.length, ver, idx, reg, dt);
    writeCstr(a.region.ptr, a.region.length, reg);
    writeCstr(a.dt.ptr, a.dt.length, dt);
    ulong r = splitmix(rng);
    a.size_bytes = 65536UL + (r % 262144UL);
    a.mod_time = 1765000000L + cast(long)ver * 600L + cast(long)idx;
    a.data_change = 1;
    a.num_records = numRecs;
    a.min_ts = baseTs;
    a.max_ts = baseTs + 3600L + cast(long)(r % 1800UL);
    a.min_amount = baseAmount;
    a.max_amount = baseAmount + 45000L + cast(long)((r >> 12) % 25000UL);
    a.null_count = cast(long)(r % 5UL);
    return a;
}

private void appendActionJson(ref ByteBuf buf, const(DeltaActionRaw)* act) {
    char[1024] lineBuf;
    size_t n = delta_serialize_action_json(act, lineBuf.ptr, lineBuf.length);
    if (n > 0) {
        buf.putBytes(cast(const(ubyte)*)lineBuf.ptr, n);
    }
}

/// Generates 16 realistic Delta Lake NDJSON commit files (versions 0..15)
/// including protocol, metaData, Z-ordered adds, OPTIMIZE compaction removes, and txn checkpoints.
void buildDeltaCommitLog(CommitFile* outCommits, size_t numCommits) {
    static immutable char[7][4] REGIONS = ["us-east", "eu-west", "ap-sout", "us-west"];
    static immutable char[10][4] DATES = ["2026-12-01", "2026-12-02", "2026-12-10", "2026-12-15"];

    ulong rng = 0xDE17A_1A4E_2026UL;

    // Keep track of added paths so later OPTIMIZE/DELETE commits can remove real existing paths!
    char[64][64] activePaths;
    uint pathCnt = 0;

    for (uint v = 0; v < numCommits; v++) {
        ByteBuf buf;
        buf.initCap(2048);

        if (v == 0) {
            DeltaActionRaw p;
            memset(&p, 0, DeltaActionRaw.sizeof);
            p.kind = DeltaActionKind.ACT_PROTOCOL;
            p.min_reader = 2;
            p.min_writer = 5;
            appendActionJson(buf, &p);

            DeltaActionRaw m;
            memset(&m, 0, DeltaActionRaw.sizeof);
            m.kind = DeltaActionKind.ACT_METADATA;
            m.schema_version = 1;
            appendActionJson(buf, &m);

            // Initial 20 partitioned Parquet files
            for (uint i = 0; i < 20; i++) {
                const(char)[] reg = REGIONS[i % 4];
                const(char)[] dt = DATES[(i / 4) % 4];
                long bts = 1764500000L + cast(long)((i / 4) % 4) * 86400L + cast(long)(i % 4) * 1800L;
                long bamt = 1000L + cast(long)(i % 5) * 12000L;
                DeltaActionRaw a = makeAddAction(v, i, rng, reg, dt, bts, bamt, 4096L);
                appendActionJson(buf, &a);
                if (pathCnt < 64) {
                    memcpy(activePaths[pathCnt].ptr, a.path.ptr, 64);
                    pathCnt++;
                }
            }
        } else if (v % 4 == 3) {
            // OPTIMIZE ZORDER compaction commit: removes 3 older small files & writes 1 coalesced file
            uint remCount = pathCnt >= 3 ? 3 : 0;
            for (uint r = 0; r < remCount; r++) {
                DeltaActionRaw rem;
                memset(&rem, 0, DeltaActionRaw.sizeof);
                rem.kind = DeltaActionKind.ACT_REMOVE;
                memcpy(rem.path.ptr, activePaths[r].ptr, 64);
                rem.mod_time = 1765000000L + cast(long)v * 600L;
                rem.data_change = 0; // compaction doesn't change logical data
                appendActionJson(buf, &rem);
            }
            if (remCount > 0) {
                for (uint k = remCount; k < pathCnt; k++) {
                    memcpy(activePaths[k - remCount].ptr, activePaths[k].ptr, 64);
                }
                pathCnt -= remCount;
            }
            const(char)[] reg = REGIONS[v % 4];
            const(char)[] dt = DATES[(v / 4) % 4];
            DeltaActionRaw optAdd = makeAddAction(v, 99, rng, reg, dt, 1764550000L, 15000L, 12288L);
            appendActionJson(buf, &optAdd);
            if (pathCnt < 64) {
                memcpy(activePaths[pathCnt].ptr, optAdd.path.ptr, 64);
                pathCnt++;
            }
        } else {
            // Streaming micro-batch append + txn idempotency marker
            DeltaActionRaw tx;
            memset(&tx, 0, DeltaActionRaw.sizeof);
            tx.kind = DeltaActionKind.ACT_TXN;
            writeCstr(tx.app_id.ptr, tx.app_id.length, (v % 2 == 0) ? "stream-ingestor-A" : "stream-ingestor-B");
            tx.txn_version = cast(long)v * 10L;
            appendActionJson(buf, &tx);

            for (uint j = 0; j < 3; j++) {
                uint regIdx = (v + j) % 4;
                uint dtIdx = (v + j * 2) % 4;
                long bts = 1764500000L + cast(long)dtIdx * 86400L + cast(long)(v * 900);
                long bamt = 5000L + cast(long)((v * 3 + j) % 7) * 15000L;
                DeltaActionRaw a = makeAddAction(v, j, rng, REGIONS[regIdx], DATES[dtIdx], bts, bamt, 2048L + cast(long)j * 512L);
                appendActionJson(buf, &a);
                if (pathCnt < 64) {
                    memcpy(activePaths[pathCnt].ptr, a.path.ptr, 64);
                    pathCnt++;
                }
            }
        }

        outCommits[v].ver = v;
        outCommits[v].ndjson = cast(char*)buf.ptr;
        outCommits[v].ndjson_len = buf.len;
        outCommits[v].xxh64 = XXH64(buf.ptr, buf.len, 0x44454C54415F4C4FUL + v);
    }
}
