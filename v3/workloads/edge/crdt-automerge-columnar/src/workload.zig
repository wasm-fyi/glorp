const std = @import("std");
const opset = @import("opset.zig");
const merge = @import("merge.zig");

const ActorId = opset.ActorId;
const OpId = opset.OpId;
const Op = opset.Op;
const ColumnarDoc = opset.ColumnarDoc;

fn makeActorId(tag: []const u8, seed: u8) ActorId {
    var out: ActorId = @splat(0);
    for (0..@min(tag.len, 14)) |i| out[i] = tag[i];
    out[14] = seed;
    out[15] = seed ^ 0xA5;
    return out;
}

const ReplicaBuilder = struct {
    alloc: std.mem.Allocator,
    actors: []ActorId,
    self_actor: u32,
    clock: u64,
    ops: std.ArrayList(Op),

    fn init(alloc: std.mem.Allocator, actors: []ActorId, self_actor: u32, start_clock: u64) ReplicaBuilder {
        return .{
            .alloc = alloc,
            .actors = actors,
            .self_actor = self_actor,
            .clock = start_clock,
            .ops = std.ArrayList(Op).empty,
        };
    }

    fn nextId(self: *ReplicaBuilder) OpId {
        self.clock += 1;
        return .{ .counter = self.clock, .actor = self.self_actor };
    }

    fn mapOp(
        self: *ReplicaBuilder,
        obj: OpId,
        key: []const u8,
        action: opset.Action,
        val: opset.ScalarValue,
        preds: []const OpId,
    ) !OpId {
        const id = self.nextId();
        const pcopy = try self.alloc.dupe(OpId, preds);
        try self.ops.append(self.alloc, .{
            .obj = obj,
            .key_str = key,
            .elem_id = null,
            .id = id,
            .insert = false,
            .action = action,
            .val = val,
            .preds = pcopy,
        });
        return id;
    }

    fn seqInsert(
        self: *ReplicaBuilder,
        obj: OpId,
        after: OpId,
        val: opset.ScalarValue,
    ) !OpId {
        const id = self.nextId();
        try self.ops.append(self.alloc, .{
            .obj = obj,
            .key_str = null,
            .elem_id = after,
            .id = id,
            .insert = true,
            .action = .set,
            .val = val,
            .preds = &.{},
        });
        return id;
    }

    fn seqDelete(self: *ReplicaBuilder, obj: OpId, target: OpId) !OpId {
        const id = self.nextId();
        const preds = try self.alloc.dupe(OpId, &[_]OpId{target});
        try self.ops.append(self.alloc, .{
            .obj = obj,
            .key_str = null,
            .elem_id = target,
            .id = id,
            .insert = false,
            .action = .del,
            .val = .null_val,
            .preds = preds,
        });
        return id;
    }

    fn buildDoc(self: *ReplicaBuilder) !ColumnarDoc {
        var heads = try self.alloc.alloc(opset.ChangeHash, 1);
        var doc = ColumnarDoc{
            .actors = self.actors,
            .heads = heads,
            .ops = try self.ops.toOwnedSlice(self.alloc),
        };
        heads[0] = merge.computeOpSetHash(&doc);
        return doc;
    }
};

pub const SyncRunSummary = struct {
    encoded_bytes_total: u64,
    final_wire_bytes: u64,
    ops_total: u64,
    actor_runs_total: u64,
    telemetry_q: u64,
    bloom_popcount: u64,
    mat: merge.MaterializedStats,
};

/// Run a complete 4-replica Automerge columnar CRDT sync benchmark:
/// - Base document creation + columnar RLE encoding
/// - 4 edge POPs diverge concurrently (map MVR conflicts, RGA text interleaving, CRDT counters, deletes)
/// - Encode each replica -> Sync Bloom filter exchange -> Decode columnar wire chunks
/// - Merge in TWO independent associative/commutative trees: ((R0 ⊔ R1) ⊔ (R2 ⊔ R3)) and (((R3 ⊔ R2) ⊔ R1) ⊔ R0)
/// - Verify bit-exact CRDT convergence + Epoch 2 conflict resolution + columnar round-trip decode identity
pub fn runColumnarSyncScenario(alloc: std.mem.Allocator) !SyncRunSummary {
    const a_us = makeActorId("edge-us-west01", 0x11);
    const a_eu = makeActorId("edge-eu-cent02", 0x22);
    const a_ap = makeActorId("edge-ap-toky03", 0x33);
    const a_sa = makeActorId("edge-sa-saop04", 0x44);

    // Base replica (only knows a_us)
    const base_actors = try alloc.dupe(ActorId, &[_]ActorId{a_us});
    var base = ReplicaBuilder.init(alloc, base_actors, 0, 0);

    const routing_obj = try base.mapOp(OpId.ROOT, "routing", .make_map, .null_val, &.{});
    const counters_obj = try base.mapOp(OpId.ROOT, "req_counters", .make_map, .null_val, &.{});
    const log_text_obj = try base.mapOp(OpId.ROOT, "incident_log", .make_text, .null_val, &.{});
    const waf_list_obj = try base.mapOp(OpId.ROOT, "waf_rules", .make_list, .null_val, &.{});

    const route_primary = try base.mapOp(routing_obj, "primary_origin", .set, .{ .str_val = "us-east-1.origin" }, &.{});
    const route_ttl = try base.mapOp(routing_obj, "cache_ttl_sec", .set, .{ .uint_val = 300 }, &.{});
    _ = try base.mapOp(routing_obj, "http3_enabled", .set, .{ .bool_val = true }, &.{});
    _ = try base.mapOp(routing_obj, "canary_ratio", .set, .{ .f64_val = 0.15 }, &.{});

    const ctr_hits = try base.mapOp(counters_obj, "cache_hits", .set, .{ .counter_val = 1000 }, &.{});
    const ctr_waf = try base.mapOp(counters_obj, "waf_blocks", .set, .{ .counter_val = 42 }, &.{});
    const ctr_err = try base.mapOp(counters_obj, "origin_5xx", .set, .{ .counter_val = 3 }, &.{});

    // Initial collaborative incident log RGA sequence
    var cursor = OpId.ROOT;
    const seed_words = [_][]const u8{ "INC-2026:", "edge", "mesh", "sync", "init", "ok;" };
    var word_ids: [seed_words.len]OpId = undefined;
    for (seed_words, 0..) |w, idx| {
        cursor = try base.seqInsert(log_text_obj, cursor, .{ .str_val = w });
        word_ids[idx] = cursor;
    }

    // Initial WAF rule list
    var waf_cur = OpId.ROOT;
    const base_rules = [_][]const u8{ "rule-sqli-942", "rule-xss-941", "rule-lfi-930", "rule-rce-932" };
    var waf_ids: [base_rules.len]OpId = undefined;
    for (base_rules, 0..) |rname, idx| {
        waf_cur = try base.seqInsert(waf_list_obj, waf_cur, .{ .str_val = rname });
        waf_ids[idx] = waf_cur;
    }

    // Add 32 config keys to exercise RLE & DeltaRLE compression across columns
    const region_keys = [_][]const u8{
        "pop_sjc", "pop_lax", "pop_iad", "pop_ord", "pop_dfw", "pop_sea", "pop_fra", "pop_ams",
        "pop_lhr", "pop_cdg", "pop_nrt", "pop_sin", "pop_hkg", "pop_syd", "pop_gru", "pop_ewr",
    };
    for (region_keys, 0..) |rk, idx| {
        _ = try base.mapOp(routing_obj, rk, .set, .{ .int_val = @as(i64, @intCast(100 + idx * 17)) }, &.{});
    }

    const base_doc = try base.buildDoc();
    const base_enc = try opset.encodeDocument(alloc, &base_doc);
    var encoded_bytes_total: u64 = base_enc.bytes.len;
    var actor_runs_total: u64 = base_enc.actor_runs;
    var col_score_acc: u64 = base_enc.col_score;

    // Decode base doc into each of the 4 edge replicas and apply concurrent partitioned edits
    var replica_wires: [4][]u8 = undefined;
    var blooms: [4]merge.SyncBloom = .{ .{}, .{}, .{}, .{} };
    const peer_actors = [_]ActorId{ a_us, a_eu, a_ap, a_sa };
    const peer_origins = [_][]const u8{
        "us-west-2.origin",
        "eu-central-1.origin",
        "ap-northeast-1.origin",
        "sa-east-1.origin",
    };
    const peer_tags = [_][]const u8{ "us:", "eu:", "ap:", "sa:" };

    for (0..4) |r_idx| {
        const decoded_base = try opset.decodeDocument(alloc, base_enc.bytes);
        // Each replica appends its own actor (if not a_us) in sorted actor table order
        var r_actors_list = std.ArrayList(ActorId).empty;
        try r_actors_list.appendSlice(alloc, decoded_base.actors);
        if (r_idx > 0) {
            try r_actors_list.append(alloc, peer_actors[r_idx]);
        }
        std.mem.sort(ActorId, r_actors_list.items, {}, struct {
            fn lt(_: void, a: ActorId, b: ActorId) bool {
                return opset.compareActorBytes(a, b) == .lt;
            }
        }.lt);
        const r_actors = try r_actors_list.toOwnedSlice(alloc);

        // Locate self actor index and base actor (a_us) index in sorted r_actors
        var self_idx: u32 = 0;
        var us_idx: u32 = 0;
        for (r_actors, 0..) |act, idx| {
            if (std.mem.eql(u8, &act, &peer_actors[r_idx])) self_idx = @intCast(idx);
            if (std.mem.eql(u8, &act, &a_us)) us_idx = @intCast(idx);
        }

        // Remap base ops to r_actors namespace
        const remapBaseId = struct {
            fn f(id: OpId, new_us: u32) OpId {
                if (id.isRoot()) return OpId.ROOT;
                return .{ .counter = id.counter, .actor = new_us };
            }
        }.f;

        var rb = ReplicaBuilder.init(alloc, r_actors, self_idx, base.clock + @as(u64, @intCast(r_idx * 5)));
        for (decoded_base.ops) |op| {
            var new_preds = try alloc.alloc(OpId, op.preds.len);
            for (op.preds, 0..) |p, pi| new_preds[pi] = remapBaseId(p, us_idx);
            try rb.ops.append(alloc, .{
                .obj = remapBaseId(op.obj, us_idx),
                .key_str = op.key_str,
                .elem_id = if (op.elem_id) |e| remapBaseId(e, us_idx) else null,
                .id = remapBaseId(op.id, us_idx),
                .insert = op.insert,
                .action = op.action,
                .val = op.val,
                .preds = new_preds,
            });
        }

        const r_routing = remapBaseId(routing_obj, us_idx);
        const r_counters = remapBaseId(counters_obj, us_idx);
        const r_log = remapBaseId(log_text_obj, us_idx);
        const r_waf = remapBaseId(waf_list_obj, us_idx);
        const r_primary = remapBaseId(route_primary, us_idx);
        const r_ttl = remapBaseId(route_ttl, us_idx);

        // 1. Concurrent conflicting overwrite of primary_origin (creates 4-way MVR conflict!)
        _ = try rb.mapOp(r_routing, "primary_origin", .set, .{ .str_val = peer_origins[r_idx] }, &[_]OpId{r_primary});

        // 2. Concurrent TTL tuning + replica-specific health keys
        _ = try rb.mapOp(r_routing, "cache_ttl_sec", .set, .{ .uint_val = 120 + @as(u64, @intCast(r_idx * 60)) }, &[_]OpId{r_ttl});
        for (0..24) |k| {
            const rk = region_keys[(k + r_idx * 3) % region_keys.len];
            _ = try rb.mapOp(r_routing, rk, .set, .{ .int_val = @as(i64, @intCast((r_idx + 1) * 1000 + k * 13)) }, &.{});
        }

        // 3. Concurrent CRDT counter increments across all 4 replicas
        const r_hits = remapBaseId(ctr_hits, us_idx);
        const r_waf_c = remapBaseId(ctr_waf, us_idx);
        const r_err = remapBaseId(ctr_err, us_idx);
        for (0..18) |step| {
            _ = try rb.mapOp(r_counters, "cache_hits", .inc, .{ .int_val = @as(i64, @intCast(15 + step + r_idx * 7)) }, &[_]OpId{r_hits});
            _ = try rb.mapOp(r_counters, "waf_blocks", .inc, .{ .int_val = @as(i64, @intCast(1 + (step % 4))) }, &[_]OpId{r_waf_c});
            if (step % 3 == 0) {
                _ = try rb.mapOp(r_counters, "origin_5xx", .inc, .{ .int_val = 1 }, &[_]OpId{r_err});
            }
        }

        // 4. Concurrent RGA text insertions at overlapping anchor positions (tests Lamport RGA interleaving!)
        var ins_anchor = remapBaseId(word_ids[r_idx % word_ids.len], us_idx);
        for (0..14) |w| {
            const token = if (w % 2 == 0) peer_tags[r_idx] else region_keys[(w + r_idx) % region_keys.len];
            ins_anchor = try rb.seqInsert(r_log, ins_anchor, .{ .str_val = token });
        }
        // Delete one overlapping word concurrently on replicas 1 and 3
        if (r_idx == 1 or r_idx == 3) {
            _ = try rb.seqDelete(r_log, remapBaseId(word_ids[2], us_idx));
        }

        // 5. Concurrent WAF rule list insertions and deletions
        var waf_anchor = remapBaseId(waf_ids[r_idx % waf_ids.len], us_idx);
        for (0..8) |w| {
            waf_anchor = try rb.seqInsert(r_waf, waf_anchor, .{ .str_val = peer_origins[(r_idx + w) % 4] });
        }
        if (r_idx == 2) {
            _ = try rb.seqDelete(r_waf, remapBaseId(waf_ids[1], us_idx));
        }

        const r_doc = try rb.buildDoc();
        blooms[r_idx].insertHash(r_doc.heads[0]);
        const r_enc = try opset.encodeDocument(alloc, &r_doc);
        replica_wires[r_idx] = r_enc.bytes;
        encoded_bytes_total += r_enc.bytes.len;
        actor_runs_total += r_enc.actor_runs;
        col_score_acc +%= r_enc.col_score;
    }

    // Exchange Bloom sync filters using SIMD 128-bit OR
    var global_bloom = blooms[0];
    for (1..4) |i| global_bloom.mergeFrom(&blooms[i]);
    var bloom_popcount: u64 = 0;
    for (global_bloom.bits) |byte| bloom_popcount += @popCount(byte);

    // Decode all 4 columnar wire chunks back from 64-bit linear memory
    var dec_docs: [4]ColumnarDoc = undefined;
    for (0..4) |i| {
        dec_docs[i] = try opset.decodeDocument(alloc, replica_wires[i]);
    }

    // Merge Order A (balanced tree): ((R0 ⊔ R1) ⊔ (R2 ⊔ R3))
    const m01 = try merge.mergeDocuments(alloc, &dec_docs[0], &dec_docs[1]);
    const m23 = try merge.mergeDocuments(alloc, &dec_docs[2], &dec_docs[3]);
    const merged_a = try merge.mergeDocuments(alloc, &m01, &m23);
    const mat_a = merge.materializeState(&merged_a);

    // Merge Order B (reverse sequential): (((R3 ⊔ R2) ⊔ R1) ⊔ R0)
    const m32 = try merge.mergeDocuments(alloc, &dec_docs[3], &dec_docs[2]);
    const m321 = try merge.mergeDocuments(alloc, &m32, &dec_docs[1]);
    const merged_b = try merge.mergeDocuments(alloc, &m321, &dec_docs[0]);
    const mat_b = merge.materializeState(&merged_b);

    // Strict CRDT Commutativity & Associativity assertion!
    if (mat_a.state_hash != mat_b.state_hash or
        mat_a.counter_sum != mat_b.counter_sum or
        mat_a.live_seq_elems != mat_b.live_seq_elems or
        mat_a.mvr_conflicts != mat_b.mvr_conflicts)
    {
        @trap();
    }

    // Re-encode final merged columnar document, then round-trip decode & verify bit-exact identity
    const final_enc = try opset.encodeDocument(alloc, &merged_a);
    encoded_bytes_total += final_enc.bytes.len;
    actor_runs_total += final_enc.actor_runs;
    col_score_acc +%= final_enc.col_score;

    const roundtrip_doc = try opset.decodeDocument(alloc, final_enc.bytes);
    // Re-run overwrite marking on decoded doc by merging with itself (idempotence check: X ⊔ X == X!)
    const idemp_doc = try merge.mergeDocuments(alloc, &roundtrip_doc, &merged_b);
    const mat_final = merge.materializeState(&idemp_doc);
    if (mat_final.state_hash != mat_a.state_hash or mat_final.counter_sum != mat_a.counter_sum) {
        @trap();
    }

    return .{
        .encoded_bytes_total = encoded_bytes_total,
        .final_wire_bytes = final_enc.bytes.len,
        .ops_total = idemp_doc.ops.len,
        .actor_runs_total = actor_runs_total,
        .telemetry_q = col_score_acc,
        .bloom_popcount = bloom_popcount,
        .mat = mat_final,
    };
}
