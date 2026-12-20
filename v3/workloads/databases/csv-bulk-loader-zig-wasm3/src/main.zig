const std = @import("std");
const csv_mod = @import("csv_fsm.zig");
const batch_mod = @import("batch.zig");

const CsvFsm = csv_mod.CsvFsm;
const ColumnBatch = batch_mod.ColumnBatch;

var csv_input_buf: [192 * 1024]u8 = undefined;
var page_out_buf: [32 * 1024]u8 = undefined;
var scratch_mem: [64 * 1024]u8 = undefined;

const LoaderCtx = struct {
    header_seen: bool,
    batch: *ColumnBatch,
    batch_id: u32,
    total_rows: u64,
    null_notes: u64,
    active_true: u64,
    id_sum: i64,
    amount_cents_sum: i64,
    pages_packed: u64,
    total_page_bytes: u64,
    hasher: std.hash.Fnv1a_64,
};

fn flushBatch(ctx: *LoaderCtx) !void {
    if (ctx.batch.row_count == 0) return;
    const res = try ctx.batch.packTuplePage(ctx.batch_id, &page_out_buf);
    ctx.batch_id += 1;
    ctx.pages_packed += 1;
    ctx.total_page_bytes += res.bytes;

    var buf: [8]u8 = undefined;
    std.mem.writeInt(u32, buf[0..4], res.crc32, .little);
    ctx.hasher.update(buf[0..4]);
    std.mem.writeInt(u32, buf[0..4], @intCast(res.bytes), .little);
    ctx.hasher.update(buf[0..4]);

    ctx.batch.reset();
}

fn handleCsvRow(ctx: *LoaderCtx, fsm: *const CsvFsm) !void {
    if (fsm.col_idx != csv_mod.NUM_COLS) return error.BadColCount;
    if (!ctx.header_seen) {
        ctx.header_seen = true;
        return;
    }

    const id_str = fsm.getCol(0);
    const sku_str = fsm.getCol(1);
    const amt_str = fsm.getCol(2);
    const act_str = fsm.getCol(3);
    const note_str = fsm.getCol(4);

    const id = try std.fmt.parseInt(i64, id_str, 10);
    const amount = try std.fmt.parseFloat(f64, amt_str);
    const active = std.mem.eql(u8, act_str, "true");
    const note: ?[]const u8 = if (note_str.len == 0) null else note_str;

    ctx.total_rows += 1;
    ctx.id_sum +%= id;
    ctx.amount_cents_sum +%= @intFromFloat(@round(amount * 100.0));
    if (active) ctx.active_true += 1;
    if (note == null) ctx.null_notes += 1;

    try ctx.batch.appendRow(id, sku_str, amount, active, note);
    if (ctx.batch.row_count == batch_mod.BATCH_CAP) {
        try flushBatch(ctx);
    }
}

fn buildDeterministicCsv(buf: []u8) ![]const u8 {
    var pos: usize = 0;
    const header = "id,sku,amount,active,note\r\n";
    @memcpy(buf[pos .. pos + header.len], header);
    pos += header.len;

    const skus = [_][]const u8{
        "SKU-100",
        "\"Widget, \"\"Pro\"\"\"",
        "\"Bolt\nM6-20\"",
        "VALVE-X9",
        "\"Sensor, \"\"Ultra\"\"\"",
    };
    const notes = [_][]const u8{
        "",
        "standard",
        "\"expedite, \"\"fragile\"\"\"",
        "\"multi\nline\nnote\"",
        "warehouse-B",
    };

    const TOTAL_ROWS: usize = 1400;
    var i: usize = 0;
    while (i < TOTAL_ROWS) : (i += 1) {
        const id: i64 = @as(i64, @intCast(i)) * 7 - 500;
        const sku = skus[i % skus.len];
        const cents: u64 = ((i *% 313 + 99) % 50000) + 100;
        const whole = cents / 100;
        const frac = cents % 100;
        const active = if ((i % 3) != 0) "true" else "false";
        const note = notes[(i * 3 + 1) % notes.len];
        const eol = if ((i & 1) == 0) "\r\n" else "\n";

        const written = try std.fmt.bufPrint(
            buf[pos..],
            "{d},{s},{d}.{d:0>2},{s},{s}{s}",
            .{ id, sku, whole, frac, active, note, eol },
        );
        pos += written.len;
    }

    return buf[0..pos];
}

fn runCore() !u64 {
    var fba = std.heap.FixedBufferAllocator.init(&scratch_mem);
    const alloc = fba.allocator();

    const csv_data = try buildDeterministicCsv(&csv_input_buf);

    const batch = try alloc.create(ColumnBatch);
    batch.reset();

    var ctx = LoaderCtx{
        .header_seen = false,
        .batch = batch,
        .batch_id = 0,
        .total_rows = 0,
        .null_notes = 0,
        .active_true = 0,
        .id_sum = 0,
        .amount_cents_sum = 0,
        .pages_packed = 0,
        .total_page_bytes = 0,
        .hasher = std.hash.Fnv1a_64.init(),
    };

    const fsm = try alloc.create(CsvFsm);
    fsm.* = CsvFsm.init();

    // Stream CSV in unaligned 137-byte chunks to exercise FSM state across chunk boundaries
    var off: usize = 0;
    const CHUNK: usize = 137;
    while (off < csv_data.len) {
        const end = @min(off + CHUNK, csv_data.len);
        try fsm.feedChunk(csv_data[off..end], &ctx, handleCsvRow);
        off = end;
    }
    try fsm.finishStream(&ctx, handleCsvRow);
    try flushBatch(&ctx);

    if (ctx.total_rows != 1400) return 0xDEAD_0001;

    var buf: [8]u8 = undefined;
    for ([_]u64{
        ctx.total_rows,
        ctx.null_notes,
        ctx.active_true,
        @bitCast(ctx.id_sum),
        @bitCast(ctx.amount_cents_sum),
        ctx.pages_packed,
        ctx.total_page_bytes,
    }) |v| {
        std.mem.writeInt(u64, &buf, v, .little);
        ctx.hasher.update(&buf);
    }

    return ctx.hasher.final();
}

export fn benchmark() u64 {
    return runCore() catch 0xDEAD_FFFF;
}
