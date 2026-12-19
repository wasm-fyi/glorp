const std = @import("std");

pub const STATIC_KEYWORDS = [_][]const u8{
    // HTTP & Network headers / verbs / MIME types
    "GET ", "POST ", "PUT ", "DELETE ", "PATCH ", "OPTIONS ", "HEAD ",
    "HTTP/1.1", "HTTP/2.0", "HTTP/3", "Host:", "User-Agent:", "Accept:",
    "Accept-Encoding:", "Accept-Language:", "Authorization:", "Bearer ",
    "Content-Type:", "Content-Length:", "Transfer-Encoding:", "chunked",
    "Connection:", "keep-alive", "Cache-Control:", "no-cache", "no-store",
    "Set-Cookie:", "Cookie:", "X-Forwarded-For:", "X-Real-IP:",
    "X-Request-ID:", "X-Content-Type-Options:", "Strict-Transport-Security:",
    "application/json", "application/octet-stream", "application/grpc",
    "text/html", "text/plain", "multipart/form-data", "gzip, deflate, br",
    // Overlapping suffix/prefix chains for dictionary-suffix link stress
    "application", "app", "apple", "apple-touch-icon", "icon", "con",
    "connection", "connect", "ect", "encode", "encoding", "decode", "code",
    "content", "tent", "auth", "authorize", "author", "or", "for", "forward",
    // SQL & Query Engine keywords
    "SELECT ", "SELECT", "DISTINCT", "FROM ", "WHERE ", "INNER JOIN",
    "LEFT OUTER JOIN", "CROSS JOIN", "JOIN", "GROUP BY", "ORDER BY",
    "HAVING ", "LIMIT ", "OFFSET ", "UNION ALL", "UNION ", "INTERSECT",
    "INSERT INTO", "VALUES", "UPDATE ", "SET ", "CREATE TABLE",
    "PRIMARY KEY", "FOREIGN KEY", "REFERENCES", "INFORMATION_SCHEMA",
    "pg_catalog", "sqlite_master", "COALESCE(", "NULLIF(", "CASE WHEN",
    "CURRENT_TIMESTAMP", "WAITFOR DELAY", "BENCHMARK(", "SLEEP(",
    // WebAssembly & Compiler IR tokens
    "module", "func", "param", "result", "local.get", "local.set",
    "local.tee", "global.get", "global.set", "memory.copy", "memory.fill",
    "memory.grow", "memory.size", "table.get", "table.set", "call_indirect",
    "return_call", "br_table", "br_if", "unreachable", "i32.const",
    "i64.const", "i32.load", "i64.load", "i32.store", "i64.store",
    "i8x16.swizzle", "i8x16.shuffle", "v128.load", "v128.store",
    "i32x4.add", "f32x4.mul", "f64x2.sqrt", "comptime", "inline",
    "export", "import", "rdynamic", "FixedBufferAllocator",
    // Security / Log / URL signatures
    "-----BEGIN RSA PRIVATE KEY-----", "-----BEGIN CERTIFICATE-----",
    "ssh-ed25519", "ssh-rsa", "ecdsa-sha2-nistp256", "eval(",
    "document.cookie", "window.location", "onerror=", "onload=",
    "<script>", "</script>", "javascript:", "/etc/passwd", "/etc/shadow",
    "cmd.exe", "powershell", "/bin/sh", "sudo ", "chmod +x",
    "ERROR", "WARN", "INFO", "DEBUG", "TRACE", "CRITICAL", "PANIC",
    "timeout", "connection refused", "out of memory", "stack overflow",
    "segmentation fault", "certificate expired", "tls handshake",
    // Numeric & identifier prefixes
    "0xDEAD", "0xBEEF", "0xCAFE", "0xBABE", "uuid:", "urn:ietf:",
    "sha256:", "blake3:", "ed25519:", "aes-256-gcm", "chacha20-poly1305",
};

fn splitmix64(x_in: u64) u64 {
    var z = x_in +% 0x9E3779B97F4A7C15;
    z = (z ^ (z >> 30)) *% 0xBF58476D1CE4E5B9;
    z = (z ^ (z >> 27)) *% 0x94D049BB133111EB;
    return z ^ (z >> 31);
}

pub fn buildKeywordDictionary(allocator: std.mem.Allocator) ![]const []const u8 {
    // Combine 170+ curated real keywords with 240 procedural hierarchical API/signature tokens
    // totaling ~410 distinct patterns exercising deep trie branches and failure links.
    const extra_count: usize = 240;
    const total = STATIC_KEYWORDS.len + extra_count;
    const list = try allocator.alloc([]const u8, total);
    for (STATIC_KEYWORDS, 0..) |kw, i| {
        list[i] = kw;
    }

    const stems = [_][]const u8{
        "/api/v2/", "svc.", "wasm.", "sql.", "idx_", "metric_", "log_", "pkt_",
    };
    const mids = [_][]const u8{
        "users", "orders", "index", "search", "cache", "shard", "auth", "token",
    };
    const tails = [_][]const u8{
        ".read", ".write", ".scan", ".compact", ".verify", ".flush",
    };

    var rng: u64 = 0x5A17C0FFEE123456;
    for (0..extra_count) |i| {
        rng = splitmix64(rng);
        const s = stems[i % stems.len];
        const m = mids[(i / stems.len) % mids.len];
        const t = tails[@as(usize, @intCast((rng >> 8) % tails.len))];
        const buf = try allocator.alloc(u8, s.len + m.len + t.len + 3);
        @memcpy(buf[0..s.len], s);
        @memcpy(buf[s.len .. s.len + m.len], m);
        @memcpy(buf[s.len + m.len .. s.len + m.len + t.len], t);
        const tag_off = s.len + m.len + t.len;
        buf[tag_off] = '0' + @as(u8, @intCast((i / 100) % 10));
        buf[tag_off + 1] = '0' + @as(u8, @intCast((i / 10) % 10));
        buf[tag_off + 2] = '0' + @as(u8, @intCast(i % 10));
        list[STATIC_KEYWORDS.len + i] = buf;
    }
    return list;
}

pub fn synthesizeCorpus(
    allocator: std.mem.Allocator,
    keywords: []const []const u8,
    regime: usize,
    length: usize,
) ![]const u8 {
    const buf = try allocator.alloc(u8, length);
    var rng: u64 = 0x13579BDF2468ACE0 +% @as(u64, regime) *% 0x9E3779B97F4A7C15;
    var pos: usize = 0;

    while (pos < length) {
        rng = splitmix64(rng);
        const roll = rng % 100;
        if (regime == 0 and roll < 22) {
            // Long whitespace runs to exercise SIMD128 state-0 skipping
            const ws_len = @min(length - pos, 16 + @as(usize, @intCast(rng % 32)));
            @memset(buf[pos .. pos + ws_len], ' ');
            pos += ws_len;
        } else if (roll < 55) {
            // Inject a real keyword (with occasional prefix truncation in regime 2 for failure-link stress)
            const kw = keywords[@as(usize, @intCast((rng >> 16) % keywords.len))];
            var copy_len = kw.len;
            if (regime == 2 and (rng & 1) == 0 and copy_len > 2) {
                copy_len -= 1; // near-miss forces deep fail-link traversal
            }
            const n = @min(length - pos, copy_len);
            @memcpy(buf[pos .. pos + n], kw[0..n]);
            pos += n;
            if (pos < length) {
                buf[pos] = if (regime == 1) '\n' else ' ';
                pos += 1;
            }
        } else {
            const fill_chars = "abcdefghijklmnopqrstuvwxyz0123456789_.:/- ";
            const chunk = @min(length - pos, 4 + @as(usize, @intCast(rng % 12)));
            for (0..chunk) |j| {
                rng = splitmix64(rng);
                buf[pos + j] = fill_chars[@as(usize, @intCast(rng % fill_chars.len))];
            }
            pos += chunk;
        }
    }
    return buf;
}
