const std = @import("std");
const wire = @import("wire.zig");
const schema_mod = @import("schema.zig");
const datum_mod = @import("datum.zig");
const codec = @import("codec.zig");
const corpus = @import("corpus.zig");

var g_arena: [1024 * 1024]u8 = undefined;
var g_wire_a: [65536]u8 = undefined;
var g_wire_b: [65536]u8 = undefined;
var g_reg_v1: schema_mod.SchemaRegistry = undefined;
var g_reg_v2: schema_mod.SchemaRegistry = undefined;
var g_reg_tree: schema_mod.SchemaRegistry = undefined;

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena);
    const alloc = fba.allocator();

    var hasher = std.hash.Fnv1a_64.init();
    if (!corpus.verifyAvroSpecVectors(alloc, &hasher)) {
        return 0xDEAD0001;
    }

    g_reg_v1 = schema_mod.SchemaRegistry.init();
    g_reg_v2 = schema_mod.SchemaRegistry.init();
    g_reg_tree = schema_mod.SchemaRegistry.init();

    const v1_id = schema_mod.parseSchemaJson(alloc, &g_reg_v1, corpus.TELEMETRY_V1_JSON) catch return 0xDEAD0002;
    const v2_id = schema_mod.parseSchemaJson(alloc, &g_reg_v2, corpus.TELEMETRY_V2_JSON) catch return 0xDEAD0003;
    const tree_id = schema_mod.parseSchemaJson(alloc, &g_reg_tree, corpus.TREE_NODE_JSON) catch return 0xDEAD0004;

    var fp_buf: [8]u8 = undefined;
    std.mem.writeInt(u64, &fp_buf, g_reg_v1.fingerprint64(v1_id), .little);
    hasher.update(&fp_buf);
    std.mem.writeInt(u64, &fp_buf, g_reg_v2.fingerprint64(v2_id), .little);
    hasher.update(&fp_buf);
    std.mem.writeInt(u64, &fp_buf, g_reg_tree.fingerprint64(tree_id), .little);
    hasher.update(&fp_buf);

    const checkpoint_pos = fba.end_index;

    // 1. Multi-round v1 encode -> decode -> re-encode -> v1-to-v2 schema evolution decode
    for (0..12) |round| {
        fba.end_index = checkpoint_pos;
        const seed: u64 = 0xA740_0001_2233_4455 +% @as(u64, round) *% 0x9e3779b97f4a7c15;
        const batch_v1 = corpus.buildTelemetryBatchV1(alloc, seed) catch return 0xDEAD0005;

        // Alternate between standard positive-count blocks and negative byte-sized blocks
        const use_blk = (round & 1) == 1;
        var w1 = wire.Writer.init(&g_wire_a);
        codec.encodeDatum(&w1, &g_reg_v1, v1_id, batch_v1, use_blk) catch return 0xDEAD0006;
        hasher.update(w1.written());

        // Exact round-trip decode under v1
        var r1 = wire.Reader.init(w1.written());
        const dec_v1 = codec.decodeDatum(alloc, &r1, &g_reg_v1, v1_id) catch return 0xDEAD0007;
        if (r1.remaining() != 0) return 0xDEAD0008;
        if (!datum_mod.datumEql(batch_v1, dec_v1)) return 0xDEAD0009;

        // Canonical re-encode must match byte-for-byte
        var w2 = wire.Writer.init(&g_wire_b);
        codec.encodeDatum(&w2, &g_reg_v1, v1_id, dec_v1, use_blk) catch return 0xDEAD000A;
        if (!std.mem.eql(u8, w1.written(), w2.written())) return 0xDEAD000B;

        // Schema evolution: decode v1 wire stream directly against v2 reader schema!
        var r_evo = wire.Reader.init(w1.written());
        const evolved_v2 = codec.resolveDatum(alloc, &r_evo, &g_reg_v1, v1_id, &g_reg_v2, v2_id) catch return 0xDEAD000C;
        if (r_evo.remaining() != 0) return 0xDEAD000D;

        // Verify v2 default values and promoted fields, then re-encode under v2!
        const rec_v2 = evolved_v2.record;
        if (rec_v2[2].int != 2) return 0xDEAD000E; // schema_rev default == 2
        if (rec_v2[1].long != @as(i64, batch_v1.record[0].int)) return 0xDEAD000F; // batch_id int -> long promotion

        var w_v2 = wire.Writer.init(&g_wire_b);
        codec.encodeDatum(&w_v2, &g_reg_v2, v2_id, evolved_v2, false) catch return 0xDEAD0010;
        hasher.update(w_v2.written());
        datum_mod.hashDatum(evolved_v2, &hasher);
    }

    // 2. Recursive TreeNode AST encode -> skipDatum -> decode -> verify
    for (0..6) |round| {
        fba.end_index = checkpoint_pos;
        var tseed: u64 = 0x77EE_1234_5678_9ABC +% @as(u64, round) *% 0xbf58476d1ce4e5b9;
        const tree = corpus.buildRecursiveTree(alloc, &tseed, 0, 4) catch return 0xDEAD0011;

        var wt = wire.Writer.init(&g_wire_a);
        codec.encodeDatum(&wt, &g_reg_tree, tree_id, tree, true) catch return 0xDEAD0012;
        hasher.update(wt.written());

        var rs = wire.Reader.init(wt.written());
        codec.skipDatum(&rs, &g_reg_tree, tree_id) catch return 0xDEAD0013;
        if (rs.remaining() != 0) return 0xDEAD0014;

        var rd = wire.Reader.init(wt.written());
        const dec_tree = codec.decodeDatum(alloc, &rd, &g_reg_tree, tree_id) catch return 0xDEAD0015;
        if (rd.remaining() != 0 or !datum_mod.datumEql(tree, dec_tree)) return 0xDEAD0016;
        datum_mod.hashDatum(dec_tree, &hasher);
    }

    return hasher.final();
}
