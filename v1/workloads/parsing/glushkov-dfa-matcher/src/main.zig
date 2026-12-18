const ast = @import("ast.zig");
const glushkov = @import("glushkov.zig");
const dfa_mod = @import("dfa.zig");

fn fnvU64(h_in: u64, v_in: u64) u64 {
    var h = h_in;
    var v = v_in;
    var i: usize = 0;
    while (i < 8) : (i += 1) {
        h ^= (v & 0xff);
        h *%= 1099511628211;
        v >>= 8;
    }
    return h;
}

const RegexCase = struct {
    pattern: []const u8,
    probes: []const []const u8,
    haystacks: []const []const u8,
};

const cases = [_]RegexCase{
    .{
        .pattern = "(a|b)*abb",
        .probes = &.{ "abb", "aabb", "babb", "abababb", "aba", "abbb", "" },
        .haystacks = &.{ "xxxyyyaababbbzz", "aaaaaab" },
    },
    .{
        .pattern = "[a-zA-Z_][a-zA-Z0-9_]{0,10}",
        .probes = &.{ "foo_bar1", "_x", "1bad", "hello_world", "a-b" },
        .haystacks = &.{ "123 + foo_42 * bar", "999!" },
    },
    .{
        .pattern = "\\d{4}-\\d{2}-\\d{2}(T\\d{2}:\\d{2}:\\d{2}(Z|[+-]\\d{2}:\\d{2}))?",
        .probes = &.{ "2026-12-18", "2026-12-18T15:30:00Z", "2026-12-18T08:00:00-08:00", "2026-1-1", "2026-12-18T99" },
        .haystacks = &.{ "ts=2026-12-18T15:30:00+02:00 ok" },
    },
    .{
        .pattern = "-?(0|[1-9][0-9]*)(\\.[0-9]+)?([eE][+-]?[0-9]+)?",
        .probes = &.{ "0", "-42", "3.14159", "1.5e-10", "01", ".5", "1." },
        .haystacks = &.{ "val=-123.45e+6;" },
    },
    .{
        .pattern = "(0|[1-9]\\d*)\\.(0|[1-9]\\d*)\\.(0|[1-9]\\d*)(-[a-z0-9.-]+)?",
        .probes = &.{ "1.0.0", "2.14.3-rc.1", "01.2.3", "1.2" },
        .haystacks = &.{ "version=10.2.3-beta.4!" },
    },
    .{
        .pattern = "(GET|POST|PUT|DELETE|HEAD) /[a-z0-9/_.-]* HTTP/1\\.[01]",
        .probes = &.{ "GET /api/v1/users HTTP/1.1", "POST /login HTTP/1.0", "PATCH /x HTTP/1.1", "GET /bad HTTP/2.0" },
        .haystacks = &.{ "req: DELETE /items/42 HTTP/1.1\r\n" },
    },
    .{
        .pattern = "[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}",
        .probes = &.{ "550e8400-e29b-41d4-a716-446655440000", "550e8400-e29b-41d4-a716-44665544000g", "1234" },
        .haystacks = &.{ "id=550e8400-e29b-41d4-a716-446655440000;" },
    },
    .{
        .pattern = "[a-z0-9._%+-]+@[a-z0-9.-]+\\.[a-z]{2,4}",
        .probes = &.{ "alice@example.com", "bob.1+tag@sub.domain.org", "@bad.com", "user@host.x" },
        .haystacks = &.{ "mail to: dev_team@wasm.fyi!" },
    },
    .{
        .pattern = "(https?|wss)://[a-z0-9.-]+(:\\d{1,5})?(/[a-zA-Z0-9._~:/?#\\[\\]@!$&'()*+,;=-]*)?",
        .probes = &.{ "https://wasm.fyi:8443/v1/bench", "http://localhost/test", "ftp://host/a" },
        .haystacks = &.{ "go to wss://stream.example.org/ws?token=abc" },
    },
    .{
        .pattern = "[^/\\s]+(/[^/\\s]+)*\\.wasm",
        .probes = &.{ "out.wasm", "v1/parsing/out.wasm", "/abs/out.wasm", "a/b.wat" },
        .haystacks = &.{ "  build/glorp/out.wasm  " },
    },
};

export fn benchmark() u64 {
    var h: u64 = 14695981039346656037;

    var iter: usize = 0;
    while (iter < 12) : (iter += 1) {
        for (cases) |c| {
            var parser = ast.Parser.init(c.pattern);
            const root_id = parser.parse() orelse {
                h = fnvU64(h, 0xDEAD);
                continue;
            };
            const nfa = glushkov.buildGlushkov(&parser, root_id);
            const raw_dfa = dfa_mod.determinize(&nfa);
            const min_dfa = dfa_mod.minimizeHopcroft(&raw_dfa);

            h = fnvU64(h, @intFromBool(nfa.ok));
            h = fnvU64(h, nfa.num_pos);
            h = fnvU64(h, @intFromBool(raw_dfa.ok));
            h = fnvU64(h, raw_dfa.num_states);
            h = fnvU64(h, raw_dfa.num_classes);
            h = fnvU64(h, @intFromBool(min_dfa.ok));
            h = fnvU64(h, min_dfa.num_states);

            for (c.probes) |p| {
                const m_raw = raw_dfa.matchFull(p);
                const m_min = min_dfa.matchFull(p);
                // Verify equivalence between raw and minimized DFA
                if (m_raw != m_min) return 0xBAD00001;
                h = fnvU64(h, @intFromBool(m_min));
            }
            for (c.haystacks) |hs| {
                const f = min_dfa.findFirst(hs);
                h = fnvU64(h, @intFromBool(f.found));
                h = fnvU64(h, f.start);
                h = fnvU64(h, f.end);
            }
        }
    }

    return h;
}
