module snapshot;

import delta_types;

@nogc nothrow:

void initSnapshot(ref DeltaSnapshot snap, size_t cap) {
    snap.ver = 0;
    snap.min_reader = 0;
    snap.min_writer = 0;
    snap.schema_version = 0;
    snap.files = cast(ActiveFile*) glorp_malloc(cap * ActiveFile.sizeof);
    memset(snap.files, 0, cap * ActiveFile.sizeof);
    snap.file_count = 0;
    snap.file_cap = cap;
    snap.txn_count = 0;
}

void freeSnapshot(ref DeltaSnapshot snap) {
    if (snap.files !is null) {
        glorp_free(snap.files);
        snap.files = null;
    }
    snap.file_count = 0;
    snap.file_cap = 0;
}

private void applyAction(ref DeltaSnapshot snap, const(DeltaActionRaw)* act) {
    if (act.kind == DeltaActionKind.ACT_PROTOCOL) {
        snap.min_reader = act.min_reader;
        snap.min_writer = act.min_writer;
    } else if (act.kind == DeltaActionKind.ACT_METADATA) {
        snap.schema_version = act.schema_version;
    } else if (act.kind == DeltaActionKind.ACT_ADD) {
        size_t plen = cstrLen(act.path.ptr, 64);
        ulong ph = XXH64(act.path.ptr, plen, 0x50415448UL);
        // Update in-place if path already exists (add-over-add idempotence)
        for (size_t i = 0; i < snap.file_count; i++) {
            if (snap.files[i].path_hash == ph && cstrEq(snap.files[i].path.ptr, act.path.ptr, 64)) {
                snap.files[i].alive = true;
                snap.files[i].size_bytes = act.size_bytes;
                snap.files[i].mod_time = act.mod_time;
                snap.files[i].num_records = act.num_records;
                snap.files[i].min_ts = act.min_ts;
                snap.files[i].max_ts = act.max_ts;
                snap.files[i].min_amount = act.min_amount;
                snap.files[i].max_amount = act.max_amount;
                snap.files[i].null_count = act.null_count;
                memcpy(snap.files[i].region.ptr, act.region.ptr, 16);
                memcpy(snap.files[i].dt.ptr, act.dt.ptr, 16);
                return;
            }
        }
        if (snap.file_count >= snap.file_cap) {
            size_t nc = snap.file_cap * 2;
            ActiveFile* nf = cast(ActiveFile*) glorp_malloc(nc * ActiveFile.sizeof);
            memcpy(nf, snap.files, snap.file_count * ActiveFile.sizeof);
            glorp_free(snap.files);
            snap.files = nf;
            snap.file_cap = nc;
        }
        ActiveFile* f = &snap.files[snap.file_count++];
        f.alive = true;
        f.path_hash = ph;
        f.size_bytes = act.size_bytes;
        f.mod_time = act.mod_time;
        f.num_records = act.num_records;
        f.min_ts = act.min_ts;
        f.max_ts = act.max_ts;
        f.min_amount = act.min_amount;
        f.max_amount = act.max_amount;
        f.null_count = act.null_count;
        memcpy(f.path.ptr, act.path.ptr, 64);
        memcpy(f.region.ptr, act.region.ptr, 16);
        memcpy(f.dt.ptr, act.dt.ptr, 16);
    } else if (act.kind == DeltaActionKind.ACT_REMOVE) {
        size_t plen = cstrLen(act.path.ptr, 64);
        ulong ph = XXH64(act.path.ptr, plen, 0x50415448UL);
        for (size_t i = 0; i < snap.file_count; i++) {
            if (snap.files[i].alive && snap.files[i].path_hash == ph && cstrEq(snap.files[i].path.ptr, act.path.ptr, 64)) {
                snap.files[i].alive = false;
                return;
            }
        }
    } else if (act.kind == DeltaActionKind.ACT_TXN) {
        for (size_t i = 0; i < snap.txn_count; i++) {
            if (cstrEq(snap.txns[i].app_id.ptr, act.app_id.ptr, 24)) {
                if (act.txn_version > snap.txns[i].txn_version) {
                    snap.txns[i].txn_version = act.txn_version;
                }
                return;
            }
        }
        if (snap.txn_count < 8) {
            memcpy(snap.txns[snap.txn_count].app_id.ptr, act.app_id.ptr, 24);
            snap.txns[snap.txn_count].txn_version = act.txn_version;
            snap.txn_count++;
        }
    }
}

int replayCommitsRange(
    ref DeltaSnapshot snap,
    const(CommitFile)* commits,
    size_t startVer,
    size_t endVerInclusive) {

    for (size_t v = startVer; v <= endVerInclusive; v++) {
        const(char)* data = commits[v].ndjson;
        size_t n = commits[v].ndjson_len;
        size_t pos = 0;
        while (pos < n) {
            size_t lineStart = pos;
            while (pos < n && data[pos] != '\n') pos++;
            size_t lineLen = pos - lineStart;
            if (pos < n && data[pos] == '\n') pos++;
            if (lineLen == 0) continue;

            DeltaActionRaw act;
            if (delta_parse_action_json(data + lineStart, lineLen, &act) != 0) {
                return -1;
            }
            applyAction(snap, &act);
        }
        snap.ver = commits[v].ver;
    }
    return 0;
}

/// Columnar Parquet-like checkpoint frame compressed with LZ4 and signed with XXH64.
struct CheckpointBlob {
    ubyte* data;
    size_t len;
}

CheckpointBlob writeCheckpoint(const(DeltaSnapshot)* snap) {
    // Count alive files
    uint aliveN = 0;
    for (size_t i = 0; i < snap.file_count; i++) {
        if (snap.files[i].alive) aliveN++;
    }

    // Serialize header + columnar arrays into raw buffer, then LZ4 compress!
    ByteBuf raw;
    raw.initCap(aliveN * 160 + 256);
    raw.putU64(snap.ver);
    raw.putU32(snap.min_reader);
    raw.putU32(snap.min_writer);
    raw.putU32(snap.schema_version);
    raw.putU32(aliveN);
    raw.putU32(cast(uint)snap.txn_count);
    for (size_t t = 0; t < snap.txn_count; t++) {
        raw.putBytes(cast(const(ubyte)*)snap.txns[t].app_id.ptr, 24);
        raw.putU64(cast(ulong)snap.txns[t].txn_version);
    }

    // Columnar layout: paths, regions, dts, sizes, num_records, min_ts, max_ts, min_amount, max_amount, null_count
    for (size_t i = 0; i < snap.file_count; i++) if (snap.files[i].alive) raw.putBytes(cast(const(ubyte)*)snap.files[i].path.ptr, 64);
    for (size_t i = 0; i < snap.file_count; i++) if (snap.files[i].alive) raw.putBytes(cast(const(ubyte)*)snap.files[i].region.ptr, 16);
    for (size_t i = 0; i < snap.file_count; i++) if (snap.files[i].alive) raw.putBytes(cast(const(ubyte)*)snap.files[i].dt.ptr, 16);
    for (size_t i = 0; i < snap.file_count; i++) if (snap.files[i].alive) raw.putU64(snap.files[i].size_bytes);
    for (size_t i = 0; i < snap.file_count; i++) if (snap.files[i].alive) raw.putU64(cast(ulong)snap.files[i].num_records);
    for (size_t i = 0; i < snap.file_count; i++) if (snap.files[i].alive) raw.putU64(cast(ulong)snap.files[i].min_ts);
    for (size_t i = 0; i < snap.file_count; i++) if (snap.files[i].alive) raw.putU64(cast(ulong)snap.files[i].max_ts);
    for (size_t i = 0; i < snap.file_count; i++) if (snap.files[i].alive) raw.putU64(cast(ulong)snap.files[i].min_amount);
    for (size_t i = 0; i < snap.file_count; i++) if (snap.files[i].alive) raw.putU64(cast(ulong)snap.files[i].max_amount);
    for (size_t i = 0; i < snap.file_count; i++) if (snap.files[i].alive) raw.putU64(cast(ulong)snap.files[i].null_count);

    int maxComp = cast(int)(raw.len + raw.len / 255 + 32);
    ubyte* comp = cast(ubyte*) glorp_malloc(16 + maxComp);
    int compLen = LZ4_compress_default(cast(const(char)*)raw.ptr, cast(char*)(comp + 16), cast(int)raw.len, maxComp);
    uint rawLen32 = cast(uint)raw.len;
    uint compLen32 = cast(uint)compLen;
    memcpy(comp + 8, &rawLen32, 4);
    memcpy(comp + 12, &compLen32, 4);
    ulong ck = XXH64(comp + 8, 8 + compLen32, 0x43484B5054UL);
    memcpy(comp + 0, &ck, 8);

    glorp_free(raw.ptr);
    return CheckpointBlob(comp, 16 + compLen32);
}

int loadCheckpoint(const(CheckpointBlob)* blob, ref DeltaSnapshot snap) {
    ulong expCk;
    uint rawLen, compLen;
    memcpy(&expCk, blob.data + 0, 8);
    memcpy(&rawLen, blob.data + 8, 4);
    memcpy(&compLen, blob.data + 12, 4);
    ulong actCk = XXH64(blob.data + 8, 8 + compLen, 0x43484B5054UL);
    if (expCk != actCk) return -1;

    ubyte* raw = cast(ubyte*) glorp_malloc(rawLen);
    int dec = LZ4_decompress_safe(cast(const(char)*)(blob.data + 16), cast(char*)raw, cast(int)compLen, cast(int)rawLen);
    if (dec != cast(int)rawLen) {
        glorp_free(raw);
        return -2;
    }

    size_t pos = 0;
    uint aliveN = 0, txnN = 0;
    memcpy(&snap.ver, raw + pos, 8); pos += 8;
    memcpy(&snap.min_reader, raw + pos, 4); pos += 4;
    memcpy(&snap.min_writer, raw + pos, 4); pos += 4;
    memcpy(&snap.schema_version, raw + pos, 4); pos += 4;
    memcpy(&aliveN, raw + pos, 4); pos += 4;
    memcpy(&txnN, raw + pos, 4); pos += 4;

    initSnapshot(snap, aliveN + 32);
    // Restore version/protocol/schema overwritten by initSnapshot
    pos = 0;
    memcpy(&snap.ver, raw + pos, 8); pos += 8;
    memcpy(&snap.min_reader, raw + pos, 4); pos += 4;
    memcpy(&snap.min_writer, raw + pos, 4); pos += 4;
    memcpy(&snap.schema_version, raw + pos, 4); pos += 4;
    pos += 8; // skip aliveN, txnN already read

    snap.txn_count = txnN;
    for (size_t t = 0; t < txnN; t++) {
        memcpy(snap.txns[t].app_id.ptr, raw + pos, 24); pos += 24;
        memcpy(&snap.txns[t].txn_version, raw + pos, 8); pos += 8;
    }

    snap.file_count = aliveN;
    for (size_t i = 0; i < aliveN; i++) {
        snap.files[i].alive = true;
        memcpy(snap.files[i].path.ptr, raw + pos, 64); pos += 64;
        snap.files[i].path_hash = XXH64(snap.files[i].path.ptr, cstrLen(snap.files[i].path.ptr, 64), 0x50415448UL);
    }
    for (size_t i = 0; i < aliveN; i++) { memcpy(snap.files[i].region.ptr, raw + pos, 16); pos += 16; }
    for (size_t i = 0; i < aliveN; i++) { memcpy(snap.files[i].dt.ptr, raw + pos, 16); pos += 16; }
    for (size_t i = 0; i < aliveN; i++) { memcpy(&snap.files[i].size_bytes, raw + pos, 8); pos += 8; }
    for (size_t i = 0; i < aliveN; i++) { memcpy(&snap.files[i].num_records, raw + pos, 8); pos += 8; }
    for (size_t i = 0; i < aliveN; i++) { memcpy(&snap.files[i].min_ts, raw + pos, 8); pos += 8; }
    for (size_t i = 0; i < aliveN; i++) { memcpy(&snap.files[i].max_ts, raw + pos, 8); pos += 8; }
    for (size_t i = 0; i < aliveN; i++) { memcpy(&snap.files[i].min_amount, raw + pos, 8); pos += 8; }
    for (size_t i = 0; i < aliveN; i++) { memcpy(&snap.files[i].max_amount, raw + pos, 8); pos += 8; }
    for (size_t i = 0; i < aliveN; i++) { memcpy(&snap.files[i].null_count, raw + pos, 8); pos += 8; }

    glorp_free(raw);
    return 0;
}

ulong hashSnapshot(const(DeltaSnapshot)* snap) {
    ulong h = 14695981039346656037UL;
    h = fnvMix(h, snap.ver);
    h = fnvMix(h, snap.min_reader);
    h = fnvMix(h, snap.min_writer);
    h = fnvMix(h, snap.schema_version);

    ulong aliveCnt = 0;
    ulong xorSum = 0;
    ulong addSum = 0;
    for (size_t i = 0; i < snap.file_count; i++) {
        if (!snap.files[i].alive) continue;
        aliveCnt++;
        ulong fh = snap.files[i].path_hash;
        fh = fnvMix(fh, snap.files[i].size_bytes);
        fh = fnvMix(fh, cast(ulong)snap.files[i].num_records);
        fh = fnvMix(fh, cast(ulong)snap.files[i].min_ts);
        fh = fnvMix(fh, cast(ulong)snap.files[i].max_amount);
        xorSum ^= fh;
        addSum += fh;
    }
    h = fnvMix(h, aliveCnt);
    h = fnvMix(h, xorSum);
    h = fnvMix(h, addSum);
    return h;
}

struct ScanFilter {
    const(char)* region;   // null = any
    const(char)* dt_min;   // null = any
    long ts_lo;
    long ts_hi;
    long amount_lo;
    long amount_hi;
}

struct PruneStats {
    uint total_alive;
    uint part_pruned;
    uint stats_pruned;
    uint selected;
    ulong selected_bytes;
    long selected_records;
    ulong digest;
}

PruneStats pruneFilesForQuery(const(DeltaSnapshot)* snap, const(ScanFilter)* flt) {
    PruneStats st;
    memset(&st, 0, PruneStats.sizeof);
    st.digest = 14695981039346656037UL;

    for (size_t i = 0; i < snap.file_count; i++) {
        const(ActiveFile)* f = &snap.files[i];
        if (!f.alive) continue;
        st.total_alive++;

        // 1. Partition pruning (region & dt)
        if (flt.region !is null && !cstrEq(f.region.ptr, flt.region, 16)) {
            st.part_pruned++;
            continue;
        }
        if (flt.dt_min !is null && cstrCmp(f.dt.ptr, flt.dt_min, 16) < 0) {
            st.part_pruned++;
            continue;
        }

        // 2. Z-Order / Min-Max data skipping on event_ts & amount_cents
        if (f.max_ts < flt.ts_lo || f.min_ts > flt.ts_hi ||
            f.max_amount < flt.amount_lo || f.min_amount > flt.amount_hi) {
            st.stats_pruned++;
            continue;
        }

        st.selected++;
        st.selected_bytes += f.size_bytes;
        st.selected_records += f.num_records;
        st.digest ^= f.path_hash;
    }
    return st;
}
