const std = @import("std");
const types = @import("types.zig");
const lexer = @import("lexer.zig");
const parser = @import("parser.zig");
const session = @import("session.zig");
const corpus = @import("corpus.zig");

var g_heap_buf: [65536]u8 = undefined;
var g_lexer: lexer.StreamLexer = undefined;
var g_table: types.TaggedCommandTable = undefined;
var g_session: session.ImapSession = undefined;
var g_tokens: [lexer.MAX_CMD_TOKENS]lexer.Token = undefined;

fn runStreamPass(wire: []const u8, chunk_size: usize) u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_heap_buf);
    const alloc = fba.allocator();

    g_lexer.reset();
    g_table.reset();
    g_session.reset();

    var sent: usize = 0;
    while (sent < wire.len) {
        const take = @min(chunk_size, wire.len - sent);
        g_lexer.feed(wire[sent .. sent + take]) catch return 0;
        sent += take;

        while (true) {
            const frame_end = (g_lexer.probeCompleteCommand() catch {
                g_table.parse_errors += 1;
                break;
            }) orelse break;

            const ntok = g_lexer.tokenizeFrame(frame_end, alloc, &g_tokens) catch {
                g_table.parse_errors += 1;
                continue;
            };
            const cmd = parser.parseCommandTokens(g_tokens[0..ntok]) catch {
                g_table.parse_errors += 1;
                continue;
            };
            _ = g_table.push(cmd) catch return 0;
            g_session.execute(&cmd);
            g_lexer.compact();
        }
    }

    if (g_table.parse_errors != 0 or g_table.count != 22) return 0;

    var h = g_session.result_acc;
    h = (h ^ g_table.count) *% 0x100000001b3;
    h = (h ^ g_table.total_literals) *% 0x100000001b3;
    h = (h ^ g_table.total_literal_bytes) *% 0x100000001b3;
    h = (h ^ g_lexer.sync_continuations_sent) *% 0x100000001b3;
    h = (h ^ g_session.ok_responses) *% 0x100000001b3;
    h = (h ^ g_session.msg_count) *% 0x100000001b3;
    return h;
}

fn testAdversarialLines() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_heap_buf);
    const alloc = fba.allocator();
    var h: u64 = 0xcbf29ce484222325;

    var lines = std.mem.splitSequence(u8, corpus.IMAP_ADVERSARIAL_CORPUS, "\r\n");
    while (lines.next()) |line| {
        if (line.len == 0) continue;
        g_lexer.reset();
        var tmp: [256]u8 = undefined;
        @memcpy(tmp[0..line.len], line);
        tmp[line.len] = '\r';
        tmp[line.len + 1] = '\n';

        g_lexer.feed(tmp[0 .. line.len + 2]) catch return 0;
        const fend = (g_lexer.probeCompleteCommand() catch return 0) orelse return 0;
        const ntok = g_lexer.tokenizeFrame(fend, alloc, &g_tokens) catch return 0;
        if (parser.parseCommandTokens(g_tokens[0..ntok])) |_| {
            return 0; // adversarial line should NOT succeed!
        } else |err| {
            h = (h ^ @intFromError(err)) *% 0x100000001b3;
        }
    }
    return h;
}

export fn benchmark() u64 {
    var checksum = testAdversarialLines();
    if (checksum == 0) return 0;

    // Verify chunk-size invariance across streaming TCP segmentations
    const ref_hash = runStreamPass(corpus.IMAP_SESSION_CORPUS, 11);
    if (ref_hash == 0) return 0;

    const chunk_sizes = [_]usize{ 3, 7, 17, 31, 64, 137, 256, 512 };
    for (0..32) |iter| {
        const cs = chunk_sizes[iter & 7];
        const h = runStreamPass(corpus.IMAP_SESSION_CORPUS, cs);
        if (h != ref_hash) return 0;
        checksum = (checksum ^ h) *% 0x100000001b3;
    }

    return checksum;
}
