module occ;

import delta_types;

@nogc nothrow:

enum OccOutcome : uint {
    OCC_COMMIT_CLEAN        = 0,
    OCC_COMMIT_REBASED      = 1,
    OCC_CONFLICT_METADATA   = 2,
    OCC_CONFLICT_DELETE_RD  = 3,
    OCC_CONFLICT_STALE_TXN  = 4,
}

struct TxProposal {
    ulong read_version;
    const(char)* read_region_pred; // null = blind append (no read conflict!)
    bool touches_metadata;
    const(char)* app_id;           // null = none
    long txn_version;
    const(char)* write_region;
}

/// Validates a concurrent transaction proposal read at `read_version` against all
/// intervening commits `(read_version + 1) .. head_version` using Delta Lake OCC rules.
OccOutcome checkOptimisticConflict(
    const(DeltaSnapshot)* headSnap,
    const(CommitFile)* commits,
    size_t headVersion,
    const(TxProposal)* prop) {

    // 1. Streaming txn idempotency check
    if (prop.app_id !is null) {
        for (size_t t = 0; t < headSnap.txn_count; t++) {
            if (cstrEq(headSnap.txns[t].app_id.ptr, prop.app_id, 24)) {
                if (prop.txn_version <= headSnap.txns[t].txn_version) {
                    return OccOutcome.OCC_CONFLICT_STALE_TXN;
                }
            }
        }
    }

    if (prop.read_version >= headVersion) {
        return OccOutcome.OCC_COMMIT_CLEAN;
    }

    // 2. Replay actions in intervening commits (read_version + 1 .. headVersion)
    for (size_t v = prop.read_version + 1; v <= headVersion; v++) {
        const(char)* data = commits[v].ndjson;
        size_t n = commits[v].ndjson_len;
        size_t pos = 0;
        while (pos < n) {
            size_t ls = pos;
            while (pos < n && data[pos] != '\n') pos++;
            size_t ll = pos - ls;
            if (pos < n && data[pos] == '\n') pos++;
            if (ll == 0) continue;

            DeltaActionRaw act;
            if (delta_parse_action_json(data + ls, ll, &act) != 0) continue;

            if (act.kind == DeltaActionKind.ACT_METADATA || act.kind == DeltaActionKind.ACT_PROTOCOL) {
                return OccOutcome.OCC_CONFLICT_METADATA;
            }
            if (act.kind == DeltaActionKind.ACT_REMOVE && prop.read_region_pred !is null) {
                // If reader scanned files in `read_region_pred` and intervening commit removed
                // a file whose path matches that partition prefix, conflict!
                // (Check substring match for "region=<read_region_pred>")
                char[24] pat;
                pat[0] = 'r'; pat[1] = 'e'; pat[2] = 'g'; pat[3] = 'i';
                pat[4] = 'o'; pat[5] = 'n'; pat[6] = '=';
                size_t rn = cstrLen(prop.read_region_pred, 15);
                memcpy(pat.ptr + 7, prop.read_region_pred, rn);
                pat[7 + rn] = '\0';
                if (cstrEq(act.path.ptr, pat.ptr, 7 + rn)) {
                    // Notice `act.path` starts with "region=..."!
                    // Check exact prefix length 7 + rn:
                    bool pfxMatch = true;
                    for (size_t k = 0; k < 7 + rn; k++) {
                        if (act.path[k] != pat[k]) { pfxMatch = false; break; }
                    }
                    if (pfxMatch) return OccOutcome.OCC_CONFLICT_DELETE_RD;
                }
                // Also handle cstrEq check properly when prefix stops before '/'
                bool pfx = true;
                for (size_t k = 0; k < 7 + rn; k++) {
                    if (act.path[k] != pat[k]) { pfx = false; break; }
                }
                if (pfx) return OccOutcome.OCC_CONFLICT_DELETE_RD;
            }
            if (act.kind == DeltaActionKind.ACT_ADD && prop.read_region_pred !is null) {
                // Append-only conflict check if reader read the exact partition being appended to
                if (cstrEq(act.region.ptr, prop.read_region_pred, 16) && prop.touches_metadata) {
                    return OccOutcome.OCC_CONFLICT_METADATA;
                }
            }
        }
    }

    return OccOutcome.OCC_COMMIT_REBASED;
}
