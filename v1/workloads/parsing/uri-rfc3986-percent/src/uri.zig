const std = @import("std");

pub const HostKind = enum(u8) {
    empty = 0,
    reg_name = 1,
    ipv4 = 2,
    ipv6 = 3,
    ipv_future = 4,
};

pub const UriComponents = struct {
    scheme: ?[]const u8 = null,
    has_authority: bool = false,
    userinfo: ?[]const u8 = null,
    host: []const u8 = "",
    host_kind: HostKind = .empty,
    port: ?u16 = null,
    port_str: ?[]const u8 = null,
    path: []const u8 = "",
    query: ?[]const u8 = null,
    frag: ?[]const u8 = null,
};

pub const UriError = error{
    InvalidScheme,
    InvalidAuthority,
    InvalidHost,
    InvalidIpv6,
    InvalidPort,
    InvalidPercentEncoding,
    InvalidCharacter,
    OutOfMemory,
};

inline fn isAlpha(c: u8) bool {
    return (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z');
}

inline fn isDigit(c: u8) bool {
    return c >= '0' and c <= '9';
}

inline fn isHex(c: u8) bool {
    return isDigit(c) or (c >= 'a' and c <= 'f') or (c >= 'A' and c <= 'F');
}

inline fn hexVal(c: u8) u8 {
    if (c >= '0' and c <= '9') return c - '0';
    if (c >= 'a' and c <= 'f') return c - 'a' + 10;
    return c - 'A' + 10;
}

inline fn toUpperHex(n: u8) u8 {
    return if (n < 10) '0' + n else 'A' + (n - 10);
}

inline fn toLowerAscii(c: u8) u8 {
    return if (c >= 'A' and c <= 'Z') c + 32 else c;
}

pub fn isUnreserved(c: u8) bool {
    return isAlpha(c) or isDigit(c) or c == '-' or c == '.' or c == '_' or c == '~';
}

pub inline fn isSubDelim(c: u8) bool {
    return switch (c) {
        '!', '$', '&', '\'', '(', ')', '*', '+', ',', ';', '=' => true,
        else => false,
    };
}

inline fn isSchemeChar(c: u8) bool {
    return isAlpha(c) or isDigit(c) or c == '+' or c == '-' or c == '.';
}

inline fn isPcharNonPct(c: u8) bool {
    return isUnreserved(c) or isSubDelim(c) or c == ':' or c == '@';
}

fn validatePctEncoded(s: []const u8, check_fn: *const fn (u8) bool) bool {
    var i: usize = 0;
    while (i < s.len) {
        const c = s[i];
        if (c == '%') {
            if (i + 2 >= s.len) return false;
            if (!isHex(s[i + 1]) or !isHex(s[i + 2])) return false;
            i += 3;
        } else if (check_fn(c)) {
            i += 1;
        } else {
            return false;
        }
    }
    return true;
}

fn isUserinfoChar(c: u8) bool {
    return isUnreserved(c) or isSubDelim(c) or c == ':';
}

fn isRegNameChar(c: u8) bool {
    return isUnreserved(c) or isSubDelim(c);
}

fn isPathChar(c: u8) bool {
    return isPcharNonPct(c) or c == '/';
}

fn isQueryOrFragChar(c: u8) bool {
    return isPcharNonPct(c) or c == '/' or c == '?';
}

pub fn parseIpv4(s: []const u8) bool {
    if (s.len < 7 or s.len > 15) return false;
    var octets: usize = 0;
    var i: usize = 0;
    while (i < s.len) {
        if (octets >= 4) return false;
        const start = i;
        var val: u16 = 0;
        while (i < s.len and s[i] != '.') {
            if (!isDigit(s[i])) return false;
            val = val * 10 + (s[i] - '0');
            if (val > 255) return false;
            i += 1;
        }
        const dlen = i - start;
        if (dlen == 0 or (dlen > 1 and s[start] == '0')) return false;
        octets += 1;
        if (i < s.len) {
            if (s[i] != '.' or i + 1 >= s.len) return false;
            i += 1;
        }
    }
    return octets == 4;
}

/// Validates RFC 3986 IPv6 address (inside brackets, optionally with %25zone per RFC 6874).
pub fn validateIpv6(inner: []const u8) bool {
    if (inner.len < 2) return false;

    // Optional RFC 6874 ZoneID (%25...)
    var addr = inner;
    if (std.mem.indexOfScalar(u8, inner, '%')) |pct_pos| {
        if (pct_pos + 3 >= inner.len) return false;
        if (inner[pct_pos + 1] != '2' or inner[pct_pos + 2] != '5') return false;
        const zone = inner[pct_pos + 3 ..];
        if (!validatePctEncoded(zone, isUnreserved)) return false;
        addr = inner[0..pct_pos];
    }

    var double_colon = false;
    var groups: usize = 0;
    var i: usize = 0;

    if (addr.len >= 2 and addr[0] == ':' and addr[1] == ':') {
        double_colon = true;
        i = 2;
        if (i == addr.len) return true; // "::"
    } else if (addr[0] == ':') {
        return false; // single leading colon invalid
    }

    while (i < addr.len) {
        if (groups >= 8) return false;

        // Check if remaining tail could be IPv4-embedded (e.g., 192.0.2.1)
        const rest = addr[i..];
        if (std.mem.indexOfScalar(u8, rest, ':') == null and std.mem.indexOfScalar(u8, rest, '.') != null) {
            if (!parseIpv4(rest)) return false;
            groups += 2;
            i = addr.len;
            break;
        }

        const start = i;
        while (i < addr.len and isHex(addr[i])) : (i += 1) {}
        const hlen = i - start;
        if (hlen == 0 or hlen > 4) return false;
        groups += 1;

        if (i == addr.len) break;
        if (addr[i] != ':') return false;
        i += 1;
        if (i == addr.len) return false; // trailing single colon invalid
        if (addr[i] == ':') {
            if (double_colon) return false; // at most one "::"
            double_colon = true;
            i += 1;
            if (i == addr.len) break; // trailing "::" valid if groups <= 7
        }
    }

    if (double_colon) {
        return groups <= 7;
    }
    return groups == 8;
}

pub fn validateIpFuture(inner: []const u8) bool {
    if (inner.len < 4 or (inner[0] != 'v' and inner[0] != 'V')) return false;
    var i: usize = 1;
    const hex_start = i;
    while (i < inner.len and isHex(inner[i])) : (i += 1) {}
    if (i == hex_start or i >= inner.len or inner[i] != '.') return false;
    i += 1;
    if (i >= inner.len) return false;
    while (i < inner.len) : (i += 1) {
        const c = inner[i];
        if (!(isUnreserved(c) or isSubDelim(c) or c == ':')) return false;
    }
    return true;
}

fn parseAuthority(auth: []const u8, out: *UriComponents) UriError!void {
    out.has_authority = true;
    var host_port = auth;
    if (std.mem.indexOfScalar(u8, auth, '@')) |at| {
        const ui = auth[0..at];
        if (!validatePctEncoded(ui, isUserinfoChar)) return error.InvalidAuthority;
        out.userinfo = ui;
        host_port = auth[at + 1 ..];
    }

    if (host_port.len == 0) {
        out.host = "";
        out.host_kind = .empty;
        return;
    }

    if (host_port[0] == '[') {
        const close_idx = std.mem.indexOfScalar(u8, host_port, ']') orelse return error.InvalidIpv6;
        const inner = host_port[1..close_idx];
        if (inner.len == 0) return error.InvalidIpv6;
        if (inner[0] == 'v' or inner[0] == 'V') {
            if (!validateIpFuture(inner)) return error.InvalidIpv6;
            out.host_kind = .ipv_future;
        } else {
            if (!validateIpv6(inner)) return error.InvalidIpv6;
            out.host_kind = .ipv6;
        }
        out.host = host_port[0 .. close_idx + 1];
        const rem = host_port[close_idx + 1 ..];
        if (rem.len > 0) {
            if (rem[0] != ':') return error.InvalidAuthority;
            try parsePort(rem[1..], out);
        }
    } else {
        var host_slice = host_port;
        if (std.mem.indexOfScalar(u8, host_port, ':')) |colon| {
            host_slice = host_port[0..colon];
            try parsePort(host_port[colon + 1 ..], out);
        }
        out.host = host_slice;
        if (host_slice.len == 0) {
            out.host_kind = .empty;
        } else if (parseIpv4(host_slice)) {
            out.host_kind = .ipv4;
        } else {
            if (!validatePctEncoded(host_slice, isRegNameChar)) return error.InvalidHost;
            out.host_kind = .reg_name;
        }
    }
}

fn parsePort(ps: []const u8, out: *UriComponents) UriError!void {
    out.port_str = ps;
    if (ps.len == 0) {
        out.port = null;
        return;
    }
    var val: u32 = 0;
    for (ps) |c| {
        if (!isDigit(c)) return error.InvalidPort;
        val = val * 10 + (c - '0');
        if (val > 65535) return error.InvalidPort;
    }
    out.port = @intCast(val);
}

/// Decomposes a URI-reference per RFC 3986 Section 3 & 4.1.
pub fn parseUriReference(input: []const u8) UriError!UriComponents {
    var out = UriComponents{};
    var rest = input;

    // Fragment: '#' ...
    if (std.mem.indexOfScalar(u8, rest, '#')) |hash| {
        const frag = rest[hash + 1 ..];
        if (!validatePctEncoded(frag, isQueryOrFragChar)) return error.InvalidCharacter;
        out.frag = frag;
        rest = rest[0..hash];
    }

    // Query: '?' ...
    if (std.mem.indexOfScalar(u8, rest, '?')) |qmark| {
        const q = rest[qmark + 1 ..];
        if (!validatePctEncoded(q, isQueryOrFragChar)) return error.InvalidCharacter;
        out.query = q;
        rest = rest[0..qmark];
    }

    // Scheme: ALPHA *( ALPHA / DIGIT / "+" / "-" / "." ) ":"
    // Only valid if ':' appears before '/', '?', '#'
    if (std.mem.indexOfScalar(u8, rest, ':')) |colon| {
        const slash_opt = std.mem.indexOfScalar(u8, rest, '/');
        if (slash_opt == null or colon < slash_opt.?) {
            const cand = rest[0..colon];
            if (cand.len == 0 or !isAlpha(cand[0])) return error.InvalidScheme;
            for (cand[1..]) |c| {
                if (!isSchemeChar(c)) return error.InvalidScheme;
            }
            out.scheme = cand;
            rest = rest[colon + 1 ..];
        }
    }

    // Authority: "//" authority
    if (rest.len >= 2 and rest[0] == '/' and rest[1] == '/') {
        const after_slashes = rest[2..];
        if (std.mem.indexOfScalar(u8, after_slashes, '/')) |slash| {
            try parseAuthority(after_slashes[0..slash], &out);
            rest = after_slashes[slash..];
        } else {
            try parseAuthority(after_slashes, &out);
            rest = "";
        }
    }

    if (!validatePctEncoded(rest, isPathChar)) return error.InvalidCharacter;
    out.path = rest;
    return out;
}

/// RFC 3986 Section 5.2.4 `remove_dot_segments`.
pub fn removeDotSegments(alloc: std.mem.Allocator, path: []const u8) UriError![]u8 {
    var in_buf = try alloc.alloc(u8, path.len + 2);
    var in_len: usize = path.len;
    @memcpy(in_buf[0..path.len], path);
    var in_pos: usize = 0;

    var out_buf = try alloc.alloc(u8, path.len + 4);
    var out_len: usize = 0;

    while (in_pos < in_len) {
        const rem = in_buf[in_pos..in_len];
        // Rule 2A: "../" or "./" prefix -> remove prefix
        if (std.mem.startsWith(u8, rem, "../")) {
            in_pos += 3;
        } else if (std.mem.startsWith(u8, rem, "./")) {
            in_pos += 2;
        } else if (std.mem.startsWith(u8, rem, "/./")) {
            // Rule 2B: "/./" -> "/"
            in_pos += 2; // leaves '/' at in_buf[in_pos]
        } else if (std.mem.eql(u8, rem, "/.")) {
            // Rule 2B: "/." -> "/"
            in_buf[in_pos + 1] = '/';
            in_pos += 1;
            in_len = in_pos + 1;
        } else if (std.mem.startsWith(u8, rem, "/../")) {
            // Rule 2C: "/../" -> "/" and remove last segment from output
            in_pos += 3;
            while (out_len > 0 and out_buf[out_len - 1] != '/') : (out_len -= 1) {}
            if (out_len > 0) out_len -= 1;
        } else if (std.mem.eql(u8, rem, "/..")) {
            // Rule 2C: "/.." -> "/" and remove last segment from output
            in_buf[in_pos + 2] = '/';
            in_pos += 2;
            in_len = in_pos + 1;
            while (out_len > 0 and out_buf[out_len - 1] != '/') : (out_len -= 1) {}
            if (out_len > 0) out_len -= 1;
        } else if (std.mem.eql(u8, rem, ".") or std.mem.eql(u8, rem, "..")) {
            // Rule 2D
            in_pos = in_len;
        } else {
            // Rule 2E: move first path segment (including initial '/' if any) to output
            var seg_end: usize = 0;
            if (rem[0] == '/') seg_end = 1;
            while (seg_end < rem.len and rem[seg_end] != '/') : (seg_end += 1) {}
            @memcpy(out_buf[out_len .. out_len + seg_end], rem[0..seg_end]);
            out_len += seg_end;
            in_pos += seg_end;
        }
    }
    return out_buf[0..out_len];
}

fn mergePaths(alloc: std.mem.Allocator, base: UriComponents, ref_path: []const u8) UriError![]u8 {
    if (base.has_authority and base.path.len == 0) {
        const res = try alloc.alloc(u8, 1 + ref_path.len);
        res[0] = '/';
        @memcpy(res[1..], ref_path);
        return res;
    }
    if (std.mem.lastIndexOfScalar(u8, base.path, '/')) |last_slash| {
        const prefix = base.path[0 .. last_slash + 1];
        const res = try alloc.alloc(u8, prefix.len + ref_path.len);
        @memcpy(res[0..prefix.len], prefix);
        @memcpy(res[prefix.len..], ref_path);
        return res;
    }
    const res = try alloc.alloc(u8, ref_path.len);
    @memcpy(res, ref_path);
    return res;
}

/// RFC 3986 Section 5.2.2 reference resolution.
pub fn resolveReference(alloc: std.mem.Allocator, base: UriComponents, ref_str: []const u8, strict: bool) UriError!UriComponents {
    var r = try parseUriReference(ref_str);
    if (!strict and r.scheme != null and base.scheme != null and std.ascii.eqlIgnoreCase(r.scheme.?, base.scheme.?)) {
        r.scheme = null;
    }

    var target = UriComponents{};
    if (r.scheme != null) {
        target.scheme = r.scheme;
        target.has_authority = r.has_authority;
        target.userinfo = r.userinfo;
        target.host = r.host;
        target.host_kind = r.host_kind;
        target.port = r.port;
        target.port_str = r.port_str;
        target.path = try removeDotSegments(alloc, r.path);
        target.query = r.query;
    } else {
        if (r.has_authority) {
            target.has_authority = true;
            target.userinfo = r.userinfo;
            target.host = r.host;
            target.host_kind = r.host_kind;
            target.port = r.port;
            target.port_str = r.port_str;
            target.path = try removeDotSegments(alloc, r.path);
            target.query = r.query;
        } else {
            if (r.path.len == 0) {
                target.path = base.path;
                target.query = if (r.query != null) r.query else base.query;
            } else {
                if (r.path[0] == '/') {
                    target.path = try removeDotSegments(alloc, r.path);
                } else {
                    const merged = try mergePaths(alloc, base, r.path);
                    target.path = try removeDotSegments(alloc, merged);
                }
                target.query = r.query;
            }
            target.has_authority = base.has_authority;
            target.userinfo = base.userinfo;
            target.host = base.host;
            target.host_kind = base.host_kind;
            target.port = base.port;
            target.port_str = base.port_str;
        }
        target.scheme = base.scheme;
    }
    target.frag = r.frag;
    return target;
}

pub fn recomposeUri(alloc: std.mem.Allocator, u: UriComponents) UriError![]u8 {
    var total: usize = u.path.len;
    if (u.scheme) |s| total += s.len + 1;
    if (u.has_authority) {
        total += 2 + u.host.len;
        if (u.userinfo) |ui| total += ui.len + 1;
        if (u.port_str) |ps| total += 1 + ps.len;
    }
    if (u.query) |q| total += 1 + q.len;
    if (u.frag) |f| total += 1 + f.len;

    const out = try alloc.alloc(u8, total);
    var pos: usize = 0;
    if (u.scheme) |s| {
        @memcpy(out[pos .. pos + s.len], s);
        pos += s.len;
        out[pos] = ':';
        pos += 1;
    }
    if (u.has_authority) {
        out[pos] = '/';
        out[pos + 1] = '/';
        pos += 2;
        if (u.userinfo) |ui| {
            @memcpy(out[pos .. pos + ui.len], ui);
            pos += ui.len;
            out[pos] = '@';
            pos += 1;
        }
        @memcpy(out[pos .. pos + u.host.len], u.host);
        pos += u.host.len;
        if (u.port_str) |ps| {
            out[pos] = ':';
            pos += 1;
            @memcpy(out[pos .. pos + ps.len], ps);
            pos += ps.len;
        }
    }
    @memcpy(out[pos .. pos + u.path.len], u.path);
    pos += u.path.len;
    if (u.query) |q| {
        out[pos] = '?';
        pos += 1;
        @memcpy(out[pos .. pos + q.len], q);
        pos += q.len;
    }
    if (u.frag) |f| {
        out[pos] = '#';
        pos += 1;
        @memcpy(out[pos .. pos + f.len], f);
        pos += f.len;
    }
    return out[0..pos];
}

pub fn percentDecode(alloc: std.mem.Allocator, input: []const u8, strict: bool) UriError![]u8 {
    const out = try alloc.alloc(u8, input.len);
    var out_len: usize = 0;
    var i: usize = 0;
    while (i < input.len) {
        if (input[i] == '%') {
            if (i + 2 < input.len and isHex(input[i + 1]) and isHex(input[i + 2])) {
                out[out_len] = (hexVal(input[i + 1]) << 4) | hexVal(input[i + 2]);
                out_len += 1;
                i += 3;
            } else {
                if (strict) return error.InvalidPercentEncoding;
                out[out_len] = '%';
                out_len += 1;
                i += 1;
            }
        } else {
            out[out_len] = input[i];
            out_len += 1;
            i += 1;
        }
    }
    return out[0..out_len];
}

/// RFC 3986 Section 6.2.2 Syntax-Based Normalization:
/// - Lowercases scheme and reg-name host
/// - Decodes percent-encoded unreserved characters
/// - Uppercases remaining percent-encoding hex digits
pub fn normalizeUri(alloc: std.mem.Allocator, u: UriComponents) UriError![]u8 {
    var norm = u;
    if (u.scheme) |s| {
        const ls = try alloc.alloc(u8, s.len);
        for (s, 0..) |c, i| ls[i] = toLowerAscii(c);
        norm.scheme = ls;
    }
    if (u.has_authority and u.host_kind == .reg_name) {
        const lh = try normalizePctComponent(alloc, u.host, true);
        norm.host = lh;
    }
    if (u.userinfo) |ui| {
        norm.userinfo = try normalizePctComponent(alloc, ui, false);
    }
    const clean_path = try normalizePctComponent(alloc, u.path, false);
    norm.path = try removeDotSegments(alloc, clean_path);
    if (u.query) |q| {
        norm.query = try normalizePctComponent(alloc, q, false);
    }
    if (u.frag) |f| {
        norm.frag = try normalizePctComponent(alloc, f, false);
    }
    return recomposeUri(alloc, norm);
}

fn normalizePctComponent(alloc: std.mem.Allocator, s: []const u8, lowercase: bool) UriError![]u8 {
    const out = try alloc.alloc(u8, s.len);
    var out_len: usize = 0;
    var i: usize = 0;
    while (i < s.len) {
        if (s[i] == '%' and i + 2 < s.len and isHex(s[i + 1]) and isHex(s[i + 2])) {
            const byte = (hexVal(s[i + 1]) << 4) | hexVal(s[i + 2]);
            if (isUnreserved(byte)) {
                out[out_len] = if (lowercase) toLowerAscii(byte) else byte;
                out_len += 1;
            } else {
                out[out_len] = '%';
                out[out_len + 1] = toUpperHex(byte >> 4);
                out[out_len + 2] = toUpperHex(byte & 0x0F);
                out_len += 3;
            }
            i += 3;
        } else {
            out[out_len] = if (lowercase) toLowerAscii(s[i]) else s[i];
            out_len += 1;
            i += 1;
        }
    }
    return out[0..out_len];
}
