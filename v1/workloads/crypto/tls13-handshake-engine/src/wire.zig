const std = @import("std");
const mem = std.mem;

pub const WireError = error{
    BufferTooSmall,
    UnexpectedEof,
    TrailingBytes,
    InvalidProtocolVersion,
    InvalidContentType,
    InvalidHandshakeType,
    InvalidCipherSuite,
    InvalidExtension,
    InvalidCertificate,
    MissingExtension,
    UnsupportedVersion,
    IllegalParameter,
    DecodeError,
};

pub const ContentType = enum(u8) {
    change_cipher_spec = 20,
    alert = 21,
    handshake = 22,
    application_data = 23,

    pub fn fromByte(b: u8) WireError!ContentType {
        return switch (b) {
            20 => .change_cipher_spec,
            21 => .alert,
            22 => .handshake,
            23 => .application_data,
            else => error.InvalidContentType,
        };
    }
};

pub const ProtocolVersion = struct {
    pub const tls10: u16 = 0x0301;
    pub const tls12: u16 = 0x0303;
    pub const tls13: u16 = 0x0304;
};

pub const CipherSuite = enum(u16) {
    tls_aes_128_gcm_sha256 = 0x1301,
    tls_aes_256_gcm_sha256 = 0x1302,
    tls_chacha20_poly1305_sha256 = 0x1303,

    pub fn fromU16(v: u16) WireError!CipherSuite {
        return switch (v) {
            0x1301 => .tls_aes_128_gcm_sha256,
            0x1302 => .tls_aes_256_gcm_sha256,
            0x1303 => .tls_chacha20_poly1305_sha256,
            else => error.InvalidCipherSuite,
        };
    }

    pub fn keyLength(self: CipherSuite) usize {
        return switch (self) {
            .tls_aes_128_gcm_sha256 => 16,
            .tls_aes_256_gcm_sha256 => 32,
            .tls_chacha20_poly1305_sha256 => 32,
        };
    }

    pub fn ivLength(_: CipherSuite) usize {
        return 12;
    }

    pub fn tagLength(_: CipherSuite) usize {
        return 16;
    }
};

pub const NamedGroup = enum(u16) {
    secp256r1 = 0x0017,
    secp384r1 = 0x0018,
    x25519 = 0x001d,
    x448 = 0x001e,
};

pub const SignatureScheme = enum(u16) {
    ecdsa_secp256r1_sha256 = 0x0403,
    rsa_pss_rsae_sha256 = 0x0804,
    ed25519 = 0x0807,
};

pub const HandshakeType = enum(u8) {
    client_hello = 1,
    server_hello = 2,
    new_session_ticket = 4,
    encrypted_extensions = 8,
    certificate = 11,
    certificate_request = 13,
    certificate_verify = 15,
    finished = 20,
    key_update = 24,
    message_hash = 254,

    pub fn fromByte(b: u8) WireError!HandshakeType {
        return switch (b) {
            1 => .client_hello,
            2 => .server_hello,
            4 => .new_session_ticket,
            8 => .encrypted_extensions,
            11 => .certificate,
            13 => .certificate_request,
            15 => .certificate_verify,
            20 => .finished,
            24 => .key_update,
            254 => .message_hash,
            else => error.InvalidHandshakeType,
        };
    }
};

pub const ExtensionType = enum(u16) {
    server_name = 0,
    max_fragment_length = 1,
    supported_groups = 10,
    signature_algorithms = 13,
    alpn = 16,
    pre_shared_key = 41,
    early_data = 42,
    supported_versions = 43,
    cookie = 44,
    psk_key_exchange_modes = 45,
    key_share = 51,
};

pub const PskKeyExchangeMode = enum(u8) {
    psk_ke = 0,
    psk_dhe_ke = 1,
};

pub const KeyUpdateRequest = enum(u8) {
    update_not_requested = 0,
    update_requested = 1,

    pub fn fromByte(b: u8) WireError!KeyUpdateRequest {
        return switch (b) {
            0 => .update_not_requested,
            1 => .update_requested,
            else => error.IllegalParameter,
        };
    }
};

pub const AlertLevel = enum(u8) {
    warning = 1,
    fatal = 2,
};

pub const AlertDescription = enum(u8) {
    close_notify = 0,
    unexpected_message = 10,
    bad_record_mac = 20,
    record_overflow = 22,
    handshake_failure = 40,
    bad_certificate = 42,
    certificate_expired = 45,
    illegal_parameter = 47,
    decode_error = 50,
    decrypt_error = 51,
    protocol_version = 70,
    missing_extension = 109,
    unsupported_extension = 110,
    no_application_protocol = 120,
};

/// RFC 8446 Section 4.1.3: SHA-256("HelloRetryRequest")
pub const HELLO_RETRY_REQUEST_RANDOM: [32]u8 = .{
    0xCF, 0x21, 0xAD, 0x74, 0xE5, 0x9A, 0x61, 0x11,
    0xBE, 0x1D, 0x8C, 0x02, 0x1E, 0x65, 0xB8, 0x91,
    0xC2, 0xA2, 0x11, 0x16, 0x7A, 0xBB, 0x8C, 0x5E,
    0x07, 0x9E, 0x09, 0xE2, 0xC8, 0xA8, 0x33, 0x9C,
};

pub const BufWriter = struct {
    buf: []u8,
    pos: usize = 0,

    pub fn init(buf: []u8) BufWriter {
        return .{ .buf = buf, .pos = 0 };
    }

    pub fn written(self: *const BufWriter) []const u8 {
        return self.buf[0..self.pos];
    }

    pub fn writtenMut(self: *BufWriter) []u8 {
        return self.buf[0..self.pos];
    }

    pub fn writeU8(self: *BufWriter, v: u8) WireError!void {
        if (self.pos + 1 > self.buf.len) return error.BufferTooSmall;
        self.buf[self.pos] = v;
        self.pos += 1;
    }

    pub fn writeU16(self: *BufWriter, v: u16) WireError!void {
        if (self.pos + 2 > self.buf.len) return error.BufferTooSmall;
        mem.writeInt(u16, self.buf[self.pos..][0..2], v, .big);
        self.pos += 2;
    }

    pub fn writeU24(self: *BufWriter, v: u24) WireError!void {
        if (self.pos + 3 > self.buf.len) return error.BufferTooSmall;
        self.buf[self.pos] = @intCast((v >> 16) & 0xff);
        self.buf[self.pos + 1] = @intCast((v >> 8) & 0xff);
        self.buf[self.pos + 2] = @intCast(v & 0xff);
        self.pos += 3;
    }

    pub fn writeU32(self: *BufWriter, v: u32) WireError!void {
        if (self.pos + 4 > self.buf.len) return error.BufferTooSmall;
        mem.writeInt(u32, self.buf[self.pos..][0..4], v, .big);
        self.pos += 4;
    }

    pub fn writeU64(self: *BufWriter, v: u64) WireError!void {
        if (self.pos + 8 > self.buf.len) return error.BufferTooSmall;
        mem.writeInt(u64, self.buf[self.pos..][0..8], v, .big);
        self.pos += 8;
    }

    pub fn writeBytes(self: *BufWriter, data: []const u8) WireError!void {
        if (self.pos + data.len > self.buf.len) return error.BufferTooSmall;
        @memcpy(self.buf[self.pos..][0..data.len], data);
        self.pos += data.len;
    }

    pub fn writeVec8(self: *BufWriter, data: []const u8) WireError!void {
        if (data.len > 255) return error.IllegalParameter;
        try self.writeU8(@intCast(data.len));
        try self.writeBytes(data);
    }

    pub fn writeVec16(self: *BufWriter, data: []const u8) WireError!void {
        if (data.len > 65535) return error.IllegalParameter;
        try self.writeU16(@intCast(data.len));
        try self.writeBytes(data);
    }

    pub fn writeVec24(self: *BufWriter, data: []const u8) WireError!void {
        if (data.len > 0xffffff) return error.IllegalParameter;
        try self.writeU24(@intCast(data.len));
        try self.writeBytes(data);
    }

    pub fn reserveU16(self: *BufWriter) WireError!usize {
        const mark = self.pos;
        try self.writeU16(0);
        return mark;
    }

    pub fn patchU16(self: *BufWriter, mark: usize) WireError!void {
        const len = self.pos - (mark + 2);
        if (len > 65535) return error.IllegalParameter;
        mem.writeInt(u16, self.buf[mark..][0..2], @intCast(len), .big);
    }

    pub fn reserveU24(self: *BufWriter) WireError!usize {
        const mark = self.pos;
        try self.writeU24(0);
        return mark;
    }

    pub fn patchU24(self: *BufWriter, mark: usize) WireError!void {
        const len = self.pos - (mark + 3);
        if (len > 0xffffff) return error.IllegalParameter;
        self.buf[mark] = @intCast((len >> 16) & 0xff);
        self.buf[mark + 1] = @intCast((len >> 8) & 0xff);
        self.buf[mark + 2] = @intCast(len & 0xff);
    }
};

pub const BufReader = struct {
    buf: []const u8,
    pos: usize = 0,

    pub fn init(buf: []const u8) BufReader {
        return .{ .buf = buf, .pos = 0 };
    }

    pub fn remaining(self: *const BufReader) usize {
        return self.buf.len - self.pos;
    }

    pub fn readU8(self: *BufReader) WireError!u8 {
        if (self.pos + 1 > self.buf.len) return error.UnexpectedEof;
        const v = self.buf[self.pos];
        self.pos += 1;
        return v;
    }

    pub fn readU16(self: *BufReader) WireError!u16 {
        if (self.pos + 2 > self.buf.len) return error.UnexpectedEof;
        const v = mem.readInt(u16, self.buf[self.pos..][0..2], .big);
        self.pos += 2;
        return v;
    }

    pub fn readU24(self: *BufReader) WireError!u24 {
        if (self.pos + 3 > self.buf.len) return error.UnexpectedEof;
        const b0: u24 = self.buf[self.pos];
        const b1: u24 = self.buf[self.pos + 1];
        const b2: u24 = self.buf[self.pos + 2];
        self.pos += 3;
        return (b0 << 16) | (b1 << 8) | b2;
    }

    pub fn readU32(self: *BufReader) WireError!u32 {
        if (self.pos + 4 > self.buf.len) return error.UnexpectedEof;
        const v = mem.readInt(u32, self.buf[self.pos..][0..4], .big);
        self.pos += 4;
        return v;
    }

    pub fn readU64(self: *BufReader) WireError!u64 {
        if (self.pos + 8 > self.buf.len) return error.UnexpectedEof;
        const v = mem.readInt(u64, self.buf[self.pos..][0..8], .big);
        self.pos += 8;
        return v;
    }

    pub fn readSlice(self: *BufReader, n: usize) WireError![]const u8 {
        if (self.pos + n > self.buf.len) return error.UnexpectedEof;
        const s = self.buf[self.pos..][0..n];
        self.pos += n;
        return s;
    }

    pub fn readArray(self: *BufReader, comptime N: usize) WireError![N]u8 {
        const s = try self.readSlice(N);
        return s[0..N].*;
    }

    pub fn readVec8(self: *BufReader) WireError![]const u8 {
        const n = try self.readU8();
        return self.readSlice(n);
    }

    pub fn readVec16(self: *BufReader) WireError![]const u8 {
        const n = try self.readU16();
        return self.readSlice(n);
    }

    pub fn readVec24(self: *BufReader) WireError![]const u8 {
        const n = try self.readU24();
        return self.readSlice(n);
    }

    pub fn expectEnd(self: *const BufReader) WireError!void {
        if (self.pos != self.buf.len) return error.TrailingBytes;
    }
};

pub const RecordHeader = struct {
    content_type: ContentType,
    legacy_version: u16,
    length: u16,

    pub const size = 5;

    pub fn encode(self: RecordHeader, out: *[5]u8) void {
        out[0] = @intFromEnum(self.content_type);
        mem.writeInt(u16, out[1..3], self.legacy_version, .big);
        mem.writeInt(u16, out[3..5], self.length, .big);
    }

    pub fn decode(in: *const [5]u8) WireError!RecordHeader {
        return .{
            .content_type = try ContentType.fromByte(in[0]),
            .legacy_version = mem.readInt(u16, in[1..3], .big),
            .length = mem.readInt(u16, in[3..5], .big),
        };
    }
};

pub const HandshakeHeader = struct {
    msg_type: HandshakeType,
    length: u24,

    pub const size = 4;

    pub fn decode(in: *const [4]u8) WireError!HandshakeHeader {
        const b0: u24 = in[1];
        const b1: u24 = in[2];
        const b2: u24 = in[3];
        return .{
            .msg_type = try HandshakeType.fromByte(in[0]),
            .length = (b0 << 16) | (b1 << 8) | b2,
        };
    }
};

pub const KeyShareEntry = struct {
    group: u16 = 0,
    key_exchange: [65]u8 = @splat(0),
    key_len: usize = 0,

    pub fn slice(self: *const KeyShareEntry) []const u8 {
        return self.key_exchange[0..self.key_len];
    }
};

pub const PskOffer = struct {
    identity: [64]u8 = @splat(0),
    identity_len: usize = 0,
    obfuscated_ticket_age: u32 = 0,
    binder: [32]u8 = @splat(0),
    present: bool = false,

    pub fn identitySlice(self: *const PskOffer) []const u8 {
        return self.identity[0..self.identity_len];
    }
};

pub const ClientHello = struct {
    random: [32]u8,
    legacy_session_id: [32]u8 = @splat(0),
    legacy_session_id_len: usize = 0,
    cipher_suites: [4]CipherSuite = .{
        .tls_aes_128_gcm_sha256,
        .tls_aes_256_gcm_sha256,
        .tls_chacha20_poly1305_sha256,
        .tls_aes_128_gcm_sha256,
    },
    cipher_suite_count: usize = 3,
    sni: [64]u8 = @splat(0),
    sni_len: usize = 0,
    alpn: [32]u8 = @splat(0),
    alpn_len: usize = 0,
    supported_groups: [4]u16 = .{
        @intFromEnum(NamedGroup.x25519),
        @intFromEnum(NamedGroup.secp256r1),
        0,
        0,
    },
    supported_group_count: usize = 2,
    key_shares: [2]KeyShareEntry = .{ .{}, .{} },
    key_share_count: usize = 0,
    cookie: [64]u8 = @splat(0),
    cookie_len: usize = 0,
    psk_dhe_ke_supported: bool = true,
    psk_offer: PskOffer = .{},
    /// Byte offset inside the encoded handshake message where `binders` list begins
    /// (needed for RFC 8446 Section 4.2.11.2 partial ClientHello transcript hash).
    binders_offset: usize = 0,

    pub fn sniSlice(self: *const ClientHello) []const u8 {
        return self.sni[0..self.sni_len];
    }

    pub fn alpnSlice(self: *const ClientHello) []const u8 {
        return self.alpn[0..self.alpn_len];
    }

    pub fn cookieSlice(self: *const ClientHello) []const u8 {
        return self.cookie[0..self.cookie_len];
    }

    pub fn encode(self: *ClientHello, out: []u8) WireError![]u8 {
        var w = BufWriter.init(out);
        try w.writeU8(@intFromEnum(HandshakeType.client_hello));
        const body_len_mark = try w.reserveU24();

        try w.writeU16(ProtocolVersion.tls12);
        try w.writeBytes(&self.random);
        try w.writeVec8(self.legacy_session_id[0..self.legacy_session_id_len]);

        // Cipher suites
        try w.writeU16(@intCast(self.cipher_suite_count * 2));
        for (self.cipher_suites[0..self.cipher_suite_count]) |cs| {
            try w.writeU16(@intFromEnum(cs));
        }

        // Legacy compression methods: 1 byte [0x00]
        try w.writeU8(1);
        try w.writeU8(0);

        // Extensions
        const ext_len_mark = try w.reserveU16();

        // 1. supported_versions (0x002b)
        try w.writeU16(@intFromEnum(ExtensionType.supported_versions));
        try w.writeU16(3);
        try w.writeU8(2);
        try w.writeU16(ProtocolVersion.tls13);

        // 2. server_name (SNI)
        if (self.sni_len > 0) {
            try w.writeU16(@intFromEnum(ExtensionType.server_name));
            const e_mark = try w.reserveU16();
            const list_mark = try w.reserveU16();
            try w.writeU8(0); // host_name
            try w.writeVec16(self.sniSlice());
            try w.patchU16(list_mark);
            try w.patchU16(e_mark);
        }

        // 3. ALPN
        if (self.alpn_len > 0) {
            try w.writeU16(@intFromEnum(ExtensionType.alpn));
            const e_mark = try w.reserveU16();
            const list_mark = try w.reserveU16();
            try w.writeVec8(self.alpnSlice());
            try w.patchU16(list_mark);
            try w.patchU16(e_mark);
        }

        // 4. supported_groups
        try w.writeU16(@intFromEnum(ExtensionType.supported_groups));
        try w.writeU16(@intCast(2 + self.supported_group_count * 2));
        try w.writeU16(@intCast(self.supported_group_count * 2));
        for (self.supported_groups[0..self.supported_group_count]) |g| {
            try w.writeU16(g);
        }

        // 5. signature_algorithms
        try w.writeU16(@intFromEnum(ExtensionType.signature_algorithms));
        try w.writeU16(6);
        try w.writeU16(4);
        try w.writeU16(@intFromEnum(SignatureScheme.ed25519));
        try w.writeU16(@intFromEnum(SignatureScheme.ecdsa_secp256r1_sha256));

        // 6. psk_key_exchange_modes
        if (self.psk_dhe_ke_supported) {
            try w.writeU16(@intFromEnum(ExtensionType.psk_key_exchange_modes));
            try w.writeU16(2);
            try w.writeU8(1);
            try w.writeU8(@intFromEnum(PskKeyExchangeMode.psk_dhe_ke));
        }

        // 7. cookie (for HelloRetryRequest retry)
        if (self.cookie_len > 0) {
            try w.writeU16(@intFromEnum(ExtensionType.cookie));
            const e_mark = try w.reserveU16();
            try w.writeVec16(self.cookieSlice());
            try w.patchU16(e_mark);
        }

        // 8. key_share
        try w.writeU16(@intFromEnum(ExtensionType.key_share));
        const ks_ext_mark = try w.reserveU16();
        const ks_list_mark = try w.reserveU16();
        for (self.key_shares[0..self.key_share_count]) |*ks| {
            try w.writeU16(ks.group);
            try w.writeVec16(ks.slice());
        }
        try w.patchU16(ks_list_mark);
        try w.patchU16(ks_ext_mark);

        // 9. pre_shared_key MUST be the last extension per RFC 8446 Section 4.2.11!
        if (self.psk_offer.present) {
            try w.writeU16(@intFromEnum(ExtensionType.pre_shared_key));
            const psk_ext_mark = try w.reserveU16();
            const id_list_mark = try w.reserveU16();
            try w.writeVec16(self.psk_offer.identitySlice());
            try w.writeU32(self.psk_offer.obfuscated_ticket_age);
            try w.patchU16(id_list_mark);

            // Binders section starts right here!
            self.binders_offset = w.pos;
            try w.writeU16(33); // 1 byte len (32) + 32 bytes HMAC-SHA256 binder
            try w.writeVec8(&self.psk_offer.binder);
            try w.patchU16(psk_ext_mark);
        } else {
            self.binders_offset = w.pos;
        }

        try w.patchU16(ext_len_mark);
        try w.patchU24(body_len_mark);
        return w.writtenMut();
    }

    pub fn decode(msg: []const u8) WireError!ClientHello {
        var r = BufReader.init(msg);
        const htype = try HandshakeType.fromByte(try r.readU8());
        if (htype != .client_hello) return error.InvalidHandshakeType;
        const body_len = try r.readU24();
        if (body_len != r.remaining()) return error.DecodeError;

        const legacy_ver = try r.readU16();
        if (legacy_ver != ProtocolVersion.tls12) return error.InvalidProtocolVersion;

        var ch = ClientHello{
            .random = try r.readArray(32),
            .cipher_suite_count = 0,
            .supported_group_count = 0,
            .psk_dhe_ke_supported = false,
        };

        const sid = try r.readVec8();
        if (sid.len > 32) return error.IllegalParameter;
        @memcpy(ch.legacy_session_id[0..sid.len], sid);
        ch.legacy_session_id_len = sid.len;

        const cs_bytes = try r.readVec16();
        if (cs_bytes.len == 0 or (cs_bytes.len & 1) != 0) return error.DecodeError;
        var csr = BufReader.init(cs_bytes);
        while (csr.remaining() > 0) {
            const raw_cs = try csr.readU16();
            if (CipherSuite.fromU16(raw_cs)) |cs| {
                if (ch.cipher_suite_count < ch.cipher_suites.len) {
                    ch.cipher_suites[ch.cipher_suite_count] = cs;
                    ch.cipher_suite_count += 1;
                }
            } else |_| {}
        }

        const comp = try r.readVec8();
        if (comp.len != 1 or comp[0] != 0) return error.IllegalParameter;

        const ext_bytes = try r.readVec16();
        const ext_base_offset = r.pos - ext_bytes.len;
        try r.expectEnd();

        var er = BufReader.init(ext_bytes);
        var saw_tls13 = false;
        while (er.remaining() > 0) {
            const etype = try er.readU16();
            const edata = try er.readVec16();
            const edata_abs_start = ext_base_offset + (er.pos - edata.len);
            var sub = BufReader.init(edata);

            switch (etype) {
                @intFromEnum(ExtensionType.supported_versions) => {
                    const vlist = try sub.readVec8();
                    var vr = BufReader.init(vlist);
                    while (vr.remaining() >= 2) {
                        if (try vr.readU16() == ProtocolVersion.tls13) saw_tls13 = true;
                    }
                },
                @intFromEnum(ExtensionType.server_name) => {
                    const list = try sub.readVec16();
                    var lr = BufReader.init(list);
                    if (lr.remaining() > 0) {
                        const name_type = try lr.readU8();
                        const host = try lr.readVec16();
                        if (name_type == 0 and host.len <= ch.sni.len) {
                            @memcpy(ch.sni[0..host.len], host);
                            ch.sni_len = host.len;
                        }
                    }
                },
                @intFromEnum(ExtensionType.alpn) => {
                    const list = try sub.readVec16();
                    var lr = BufReader.init(list);
                    if (lr.remaining() > 0) {
                        const proto = try lr.readVec8();
                        if (proto.len <= ch.alpn.len) {
                            @memcpy(ch.alpn[0..proto.len], proto);
                            ch.alpn_len = proto.len;
                        }
                    }
                },
                @intFromEnum(ExtensionType.supported_groups) => {
                    const glist = try sub.readVec16();
                    var gr = BufReader.init(glist);
                    while (gr.remaining() >= 2 and ch.supported_group_count < ch.supported_groups.len) {
                        ch.supported_groups[ch.supported_group_count] = try gr.readU16();
                        ch.supported_group_count += 1;
                    }
                },
                @intFromEnum(ExtensionType.psk_key_exchange_modes) => {
                    const mlist = try sub.readVec8();
                    for (mlist) |m| {
                        if (m == @intFromEnum(PskKeyExchangeMode.psk_dhe_ke)) {
                            ch.psk_dhe_ke_supported = true;
                        }
                    }
                },
                @intFromEnum(ExtensionType.cookie) => {
                    const c = try sub.readVec16();
                    if (c.len > ch.cookie.len) return error.IllegalParameter;
                    @memcpy(ch.cookie[0..c.len], c);
                    ch.cookie_len = c.len;
                },
                @intFromEnum(ExtensionType.key_share) => {
                    const kslist = try sub.readVec16();
                    var kr = BufReader.init(kslist);
                    while (kr.remaining() > 0) {
                        const grp = try kr.readU16();
                        const kex = try kr.readVec16();
                        if (ch.key_share_count < ch.key_shares.len and kex.len <= 65) {
                            var entry = KeyShareEntry{ .group = grp, .key_len = kex.len };
                            @memcpy(entry.key_exchange[0..kex.len], kex);
                            ch.key_shares[ch.key_share_count] = entry;
                            ch.key_share_count += 1;
                        }
                    }
                },
                @intFromEnum(ExtensionType.pre_shared_key) => {
                    // Must be the last extension in ClientHello!
                    if (er.remaining() != 0) return error.IllegalParameter;
                    const ids = try sub.readVec16();
                    var ir = BufReader.init(ids);
                    const id = try ir.readVec16();
                    const obf_age = try ir.readU32();
                    if (id.len > ch.psk_offer.identity.len) return error.IllegalParameter;
                    ch.binders_offset = edata_abs_start + sub.pos;
                    const binders = try sub.readVec16();
                    var br = BufReader.init(binders);
                    const b0 = try br.readVec8();
                    if (b0.len != 32) return error.DecodeError;
                    @memcpy(ch.psk_offer.identity[0..id.len], id);
                    ch.psk_offer.identity_len = id.len;
                    ch.psk_offer.obfuscated_ticket_age = obf_age;
                    ch.psk_offer.binder = b0[0..32].*;
                    ch.psk_offer.present = true;
                },
                else => {},
            }
        }
        if (!saw_tls13) return error.UnsupportedVersion;
        return ch;
    }
};

pub const ServerHello = struct {
    random: [32]u8,
    legacy_session_id_echo: [32]u8 = @splat(0),
    legacy_session_id_len: usize = 0,
    cipher_suite: CipherSuite,
    is_hrr: bool = false,
    selected_group: u16 = @intFromEnum(NamedGroup.x25519),
    key_share: KeyShareEntry = .{},
    cookie: [64]u8 = @splat(0),
    cookie_len: usize = 0,
    selected_psk_identity: ?u16 = null,

    pub fn isHelloRetryRequest(self: *const ServerHello) bool {
        return mem.eql(u8, &self.random, &HELLO_RETRY_REQUEST_RANDOM);
    }

    pub fn encode(self: *const ServerHello, out: []u8) WireError![]u8 {
        var w = BufWriter.init(out);
        try w.writeU8(@intFromEnum(HandshakeType.server_hello));
        const body_len_mark = try w.reserveU24();

        try w.writeU16(ProtocolVersion.tls12);
        try w.writeBytes(if (self.is_hrr) &HELLO_RETRY_REQUEST_RANDOM else &self.random);
        try w.writeVec8(self.legacy_session_id_echo[0..self.legacy_session_id_len]);
        try w.writeU16(@intFromEnum(self.cipher_suite));
        try w.writeU8(0); // legacy compression

        const ext_mark = try w.reserveU16();
        // supported_versions = TLS 1.3
        try w.writeU16(@intFromEnum(ExtensionType.supported_versions));
        try w.writeU16(2);
        try w.writeU16(ProtocolVersion.tls13);

        // key_share
        try w.writeU16(@intFromEnum(ExtensionType.key_share));
        if (self.is_hrr) {
            try w.writeU16(2);
            try w.writeU16(self.selected_group);
        } else {
            const ks_mark = try w.reserveU16();
            try w.writeU16(self.key_share.group);
            try w.writeVec16(self.key_share.slice());
            try w.patchU16(ks_mark);
        }

        // cookie (in HRR)
        if (self.cookie_len > 0) {
            try w.writeU16(@intFromEnum(ExtensionType.cookie));
            const c_mark = try w.reserveU16();
            try w.writeVec16(self.cookie[0..self.cookie_len]);
            try w.patchU16(c_mark);
        }

        // pre_shared_key (selected identity)
        if (self.selected_psk_identity) |id| {
            try w.writeU16(@intFromEnum(ExtensionType.pre_shared_key));
            try w.writeU16(2);
            try w.writeU16(id);
        }

        try w.patchU16(ext_mark);
        try w.patchU24(body_len_mark);
        return w.writtenMut();
    }

    pub fn decode(msg: []const u8) WireError!ServerHello {
        var r = BufReader.init(msg);
        const htype = try HandshakeType.fromByte(try r.readU8());
        if (htype != .server_hello) return error.InvalidHandshakeType;
        const body_len = try r.readU24();
        if (body_len != r.remaining()) return error.DecodeError;

        if (try r.readU16() != ProtocolVersion.tls12) return error.InvalidProtocolVersion;
        const rand = try r.readArray(32);
        const sid = try r.readVec8();
        if (sid.len > 32) return error.IllegalParameter;
        const cs = try CipherSuite.fromU16(try r.readU16());
        if (try r.readU8() != 0) return error.IllegalParameter;

        var sh = ServerHello{
            .random = rand,
            .cipher_suite = cs,
            .is_hrr = mem.eql(u8, &rand, &HELLO_RETRY_REQUEST_RANDOM),
        };
        @memcpy(sh.legacy_session_id_echo[0..sid.len], sid);
        sh.legacy_session_id_len = sid.len;

        const ext_bytes = try r.readVec16();
        try r.expectEnd();
        var er = BufReader.init(ext_bytes);
        var saw_tls13 = false;
        while (er.remaining() > 0) {
            const etype = try er.readU16();
            const edata = try er.readVec16();
            var sub = BufReader.init(edata);
            switch (etype) {
                @intFromEnum(ExtensionType.supported_versions) => {
                    if (try sub.readU16() == ProtocolVersion.tls13) saw_tls13 = true;
                },
                @intFromEnum(ExtensionType.key_share) => {
                    if (sh.is_hrr) {
                        sh.selected_group = try sub.readU16();
                    } else {
                        const grp = try sub.readU16();
                        const kex = try sub.readVec16();
                        if (kex.len > 65) return error.IllegalParameter;
                        sh.key_share.group = grp;
                        sh.key_share.key_len = kex.len;
                        @memcpy(sh.key_share.key_exchange[0..kex.len], kex);
                    }
                },
                @intFromEnum(ExtensionType.cookie) => {
                    const c = try sub.readVec16();
                    if (c.len > sh.cookie.len) return error.IllegalParameter;
                    @memcpy(sh.cookie[0..c.len], c);
                    sh.cookie_len = c.len;
                },
                @intFromEnum(ExtensionType.pre_shared_key) => {
                    sh.selected_psk_identity = try sub.readU16();
                },
                else => {},
            }
        }
        if (!saw_tls13) return error.UnsupportedVersion;
        return sh;
    }
};

pub const EncryptedExtensions = struct {
    alpn: [32]u8 = @splat(0),
    alpn_len: usize = 0,
    sni_ack: bool = true,
    max_fragment_code: u8 = 0, // 0=default, 1=512, 2=1024, 3=2048

    pub fn encode(self: *const EncryptedExtensions, out: []u8) WireError![]u8 {
        var w = BufWriter.init(out);
        try w.writeU8(@intFromEnum(HandshakeType.encrypted_extensions));
        const body_mark = try w.reserveU24();
        const ext_mark = try w.reserveU16();

        if (self.sni_ack) {
            try w.writeU16(@intFromEnum(ExtensionType.server_name));
            try w.writeU16(0);
        }
        if (self.alpn_len > 0) {
            try w.writeU16(@intFromEnum(ExtensionType.alpn));
            const e_mark = try w.reserveU16();
            const l_mark = try w.reserveU16();
            try w.writeVec8(self.alpn[0..self.alpn_len]);
            try w.patchU16(l_mark);
            try w.patchU16(e_mark);
        }
        if (self.max_fragment_code != 0) {
            try w.writeU16(@intFromEnum(ExtensionType.max_fragment_length));
            try w.writeU16(1);
            try w.writeU8(self.max_fragment_code);
        }

        try w.patchU16(ext_mark);
        try w.patchU24(body_mark);
        return w.writtenMut();
    }

    pub fn decode(msg: []const u8) WireError!EncryptedExtensions {
        var r = BufReader.init(msg);
        if (try HandshakeType.fromByte(try r.readU8()) != .encrypted_extensions) return error.InvalidHandshakeType;
        const body_len = try r.readU24();
        if (body_len != r.remaining()) return error.DecodeError;
        const ext_bytes = try r.readVec16();
        try r.expectEnd();

        var ee = EncryptedExtensions{ .sni_ack = false };
        var er = BufReader.init(ext_bytes);
        while (er.remaining() > 0) {
            const etype = try er.readU16();
            const edata = try er.readVec16();
            var sub = BufReader.init(edata);
            switch (etype) {
                @intFromEnum(ExtensionType.server_name) => {
                    ee.sni_ack = true;
                },
                @intFromEnum(ExtensionType.alpn) => {
                    const list = try sub.readVec16();
                    var lr = BufReader.init(list);
                    const proto = try lr.readVec8();
                    if (proto.len <= ee.alpn.len) {
                        @memcpy(ee.alpn[0..proto.len], proto);
                        ee.alpn_len = proto.len;
                    }
                },
                @intFromEnum(ExtensionType.max_fragment_length) => {
                    ee.max_fragment_code = try sub.readU8();
                },
                else => {},
            }
        }
        return ee;
    }
};

/// Compact ASN.1-DER-framed Ed25519 X.509-style certificate for pure Wasm verification.
/// Wire layout:
///   0x30 <u16 total_len>
///     0x30 <u16 tbs_len> [serial:u64 | not_before:u64 | not_after:u64 | is_ca:u8 |
///                         subject_cn:vec8 | issuer_cn:vec8 | ed25519_pubkey:32]
///     0x03 0x41 0x00 <ed25519_sig:64>
pub const CompactCert = struct {
    serial: u64,
    not_before: u64,
    not_after: u64,
    is_ca: bool,
    subject_cn: [64]u8 = @splat(0),
    subject_len: usize = 0,
    issuer_cn: [64]u8 = @splat(0),
    issuer_len: usize = 0,
    public_key: [32]u8,
    signature: [64]u8 = @splat(0),

    pub fn subjectSlice(self: *const CompactCert) []const u8 {
        return self.subject_cn[0..self.subject_len];
    }

    pub fn issuerSlice(self: *const CompactCert) []const u8 {
        return self.issuer_cn[0..self.issuer_len];
    }

    pub fn encodeTbs(self: *const CompactCert, out: []u8) WireError![]const u8 {
        var w = BufWriter.init(out);
        try w.writeU8(0x30); // SEQUENCE tag
        const tbs_mark = try w.reserveU16();
        try w.writeU64(self.serial);
        try w.writeU64(self.not_before);
        try w.writeU64(self.not_after);
        try w.writeU8(if (self.is_ca) 1 else 0);
        try w.writeVec8(self.subjectSlice());
        try w.writeVec8(self.issuerSlice());
        try w.writeBytes(&self.public_key);
        try w.patchU16(tbs_mark);
        return w.written();
    }

    pub fn encode(self: *const CompactCert, out: []u8) WireError![]const u8 {
        var tbs_buf: [256]u8 = undefined;
        const tbs = try self.encodeTbs(&tbs_buf);
        var w = BufWriter.init(out);
        try w.writeU8(0x30);
        const total_mark = try w.reserveU16();
        try w.writeBytes(tbs);
        try w.writeU8(0x03); // BIT STRING tag
        try w.writeU8(65);
        try w.writeU8(0); // unused bits
        try w.writeBytes(&self.signature);
        try w.patchU16(total_mark);
        return w.written();
    }

    pub const DecodedCert = struct {
        cert: CompactCert,
        tbs_bytes: []const u8,
    };

    pub fn decode(raw: []const u8) WireError!DecodedCert {
        var r = BufReader.init(raw);
        if (try r.readU8() != 0x30) return error.InvalidCertificate;
        const total_len = try r.readU16();
        if (total_len != r.remaining()) return error.InvalidCertificate;

        const tbs_start = r.pos;
        if (try r.readU8() != 0x30) return error.InvalidCertificate;
        const tbs_len = try r.readU16();
        const tbs_body = try r.readSlice(tbs_len);
        const tbs_end = r.pos;

        var tr = BufReader.init(tbs_body);
        const serial = try tr.readU64();
        const not_before = try tr.readU64();
        const not_after = try tr.readU64();
        const is_ca = (try tr.readU8()) != 0;
        const subj = try tr.readVec8();
        const iss = try tr.readVec8();
        const pk = try tr.readArray(32);
        try tr.expectEnd();

        if (try r.readU8() != 0x03) return error.InvalidCertificate;
        if (try r.readU8() != 65) return error.InvalidCertificate;
        if (try r.readU8() != 0) return error.InvalidCertificate;
        const sig = try r.readArray(64);
        try r.expectEnd();

        if (subj.len > 64 or iss.len > 64) return error.InvalidCertificate;
        var cert = CompactCert{
            .serial = serial,
            .not_before = not_before,
            .not_after = not_after,
            .is_ca = is_ca,
            .public_key = pk,
            .signature = sig,
        };
        @memcpy(cert.subject_cn[0..subj.len], subj);
        cert.subject_len = subj.len;
        @memcpy(cert.issuer_cn[0..iss.len], iss);
        cert.issuer_len = iss.len;
        return .{ .cert = cert, .tbs_bytes = raw[tbs_start..tbs_end] };
    }
};

pub const CertificateMsg = struct {
    context: [32]u8 = @splat(0),
    context_len: usize = 0,
    cert_count: usize = 0,
    certs: [2][384]u8 = .{ @splat(0), @splat(0) },
    cert_lens: [2]usize = .{ 0, 0 },

    pub fn encode(self: *const CertificateMsg, out: []u8) WireError![]u8 {
        var w = BufWriter.init(out);
        try w.writeU8(@intFromEnum(HandshakeType.certificate));
        const body_mark = try w.reserveU24();
        try w.writeVec8(self.context[0..self.context_len]);
        const list_mark = try w.reserveU24();
        for (0..self.cert_count) |i| {
            try w.writeVec24(self.certs[i][0..self.cert_lens[i]]);
            try w.writeU16(0); // per-entry extensions (empty)
        }
        try w.patchU24(list_mark);
        try w.patchU24(body_mark);
        return w.writtenMut();
    }

    pub fn decode(msg: []const u8) WireError!CertificateMsg {
        var r = BufReader.init(msg);
        if (try HandshakeType.fromByte(try r.readU8()) != .certificate) return error.InvalidHandshakeType;
        const body_len = try r.readU24();
        if (body_len != r.remaining()) return error.DecodeError;

        var cm = CertificateMsg{};
        const ctx = try r.readVec8();
        if (ctx.len > cm.context.len) return error.IllegalParameter;
        @memcpy(cm.context[0..ctx.len], ctx);
        cm.context_len = ctx.len;

        const list = try r.readVec24();
        try r.expectEnd();
        var lr = BufReader.init(list);
        while (lr.remaining() > 0) {
            const cdata = try lr.readVec24();
            _ = try lr.readVec16(); // extensions
            if (cm.cert_count >= cm.certs.len or cdata.len > cm.certs[0].len) return error.InvalidCertificate;
            @memcpy(cm.certs[cm.cert_count][0..cdata.len], cdata);
            cm.cert_lens[cm.cert_count] = cdata.len;
            cm.cert_count += 1;
        }
        return cm;
    }
};

pub const CertificateRequest = struct {
    context: [32]u8 = @splat(0),
    context_len: usize = 0,

    pub fn encode(self: *const CertificateRequest, out: []u8) WireError![]u8 {
        var w = BufWriter.init(out);
        try w.writeU8(@intFromEnum(HandshakeType.certificate_request));
        const body_mark = try w.reserveU24();
        try w.writeVec8(self.context[0..self.context_len]);
        const ext_mark = try w.reserveU16();
        try w.writeU16(@intFromEnum(ExtensionType.signature_algorithms));
        try w.writeU16(4);
        try w.writeU16(2);
        try w.writeU16(@intFromEnum(SignatureScheme.ed25519));
        try w.patchU16(ext_mark);
        try w.patchU24(body_mark);
        return w.writtenMut();
    }

    pub fn decode(msg: []const u8) WireError!CertificateRequest {
        var r = BufReader.init(msg);
        if (try HandshakeType.fromByte(try r.readU8()) != .certificate_request) return error.InvalidHandshakeType;
        const body_len = try r.readU24();
        if (body_len != r.remaining()) return error.DecodeError;
        var cr = CertificateRequest{};
        const ctx = try r.readVec8();
        if (ctx.len > cr.context.len) return error.IllegalParameter;
        @memcpy(cr.context[0..ctx.len], ctx);
        cr.context_len = ctx.len;
        _ = try r.readVec16();
        try r.expectEnd();
        return cr;
    }
};

pub const CertificateVerify = struct {
    scheme: SignatureScheme,
    signature: [64]u8,

    pub fn encode(self: *const CertificateVerify, out: []u8) WireError![]u8 {
        var w = BufWriter.init(out);
        try w.writeU8(@intFromEnum(HandshakeType.certificate_verify));
        const body_mark = try w.reserveU24();
        try w.writeU16(@intFromEnum(self.scheme));
        try w.writeVec16(&self.signature);
        try w.patchU24(body_mark);
        return w.writtenMut();
    }

    pub fn decode(msg: []const u8) WireError!CertificateVerify {
        var r = BufReader.init(msg);
        if (try HandshakeType.fromByte(try r.readU8()) != .certificate_verify) return error.InvalidHandshakeType;
        const body_len = try r.readU24();
        if (body_len != r.remaining()) return error.DecodeError;
        const raw_scheme = try r.readU16();
        if (raw_scheme != @intFromEnum(SignatureScheme.ed25519)) return error.IllegalParameter;
        const sig = try r.readVec16();
        if (sig.len != 64) return error.DecodeError;
        try r.expectEnd();
        return .{ .scheme = .ed25519, .signature = sig[0..64].* };
    }
};

pub const Finished = struct {
    verify_data: [32]u8,

    pub fn encode(self: *const Finished, out: []u8) WireError![]u8 {
        var w = BufWriter.init(out);
        try w.writeU8(@intFromEnum(HandshakeType.finished));
        try w.writeU24(32);
        try w.writeBytes(&self.verify_data);
        return w.writtenMut();
    }

    pub fn decode(msg: []const u8) WireError!Finished {
        var r = BufReader.init(msg);
        if (try HandshakeType.fromByte(try r.readU8()) != .finished) return error.InvalidHandshakeType;
        const body_len = try r.readU24();
        if (body_len != 32 or r.remaining() != 32) return error.DecodeError;
        return .{ .verify_data = try r.readArray(32) };
    }
};

pub const NewSessionTicket = struct {
    ticket_lifetime: u32,
    ticket_age_add: u32,
    nonce: [16]u8 = @splat(0),
    nonce_len: usize = 0,
    ticket: [64]u8 = @splat(0),
    ticket_len: usize = 0,
    max_early_data_size: u32 = 0,

    pub fn encode(self: *const NewSessionTicket, out: []u8) WireError![]u8 {
        var w = BufWriter.init(out);
        try w.writeU8(@intFromEnum(HandshakeType.new_session_ticket));
        const body_mark = try w.reserveU24();
        try w.writeU32(self.ticket_lifetime);
        try w.writeU32(self.ticket_age_add);
        try w.writeVec8(self.nonce[0..self.nonce_len]);
        try w.writeVec16(self.ticket[0..self.ticket_len]);
        const ext_mark = try w.reserveU16();
        if (self.max_early_data_size > 0) {
            try w.writeU16(@intFromEnum(ExtensionType.early_data));
            try w.writeU16(4);
            try w.writeU32(self.max_early_data_size);
        }
        try w.patchU16(ext_mark);
        try w.patchU24(body_mark);
        return w.writtenMut();
    }

    pub fn decode(msg: []const u8) WireError!NewSessionTicket {
        var r = BufReader.init(msg);
        if (try HandshakeType.fromByte(try r.readU8()) != .new_session_ticket) return error.InvalidHandshakeType;
        const body_len = try r.readU24();
        if (body_len != r.remaining()) return error.DecodeError;

        var nst = NewSessionTicket{
            .ticket_lifetime = try r.readU32(),
            .ticket_age_add = try r.readU32(),
        };
        const n = try r.readVec8();
        if (n.len > nst.nonce.len) return error.IllegalParameter;
        @memcpy(nst.nonce[0..n.len], n);
        nst.nonce_len = n.len;

        const t = try r.readVec16();
        if (t.len > nst.ticket.len) return error.IllegalParameter;
        @memcpy(nst.ticket[0..t.len], t);
        nst.ticket_len = t.len;

        const ext_bytes = try r.readVec16();
        try r.expectEnd();
        var er = BufReader.init(ext_bytes);
        while (er.remaining() > 0) {
            const etype = try er.readU16();
            const edata = try er.readVec16();
            var sub = BufReader.init(edata);
            if (etype == @intFromEnum(ExtensionType.early_data) and edata.len == 4) {
                nst.max_early_data_size = try sub.readU32();
            }
        }
        return nst;
    }
};

pub const KeyUpdate = struct {
    request_update: KeyUpdateRequest,

    pub fn encode(self: KeyUpdate, out: []u8) WireError![]u8 {
        var w = BufWriter.init(out);
        try w.writeU8(@intFromEnum(HandshakeType.key_update));
        try w.writeU24(1);
        try w.writeU8(@intFromEnum(self.request_update));
        return w.writtenMut();
    }

    pub fn decode(msg: []const u8) WireError!KeyUpdate {
        var r = BufReader.init(msg);
        if (try HandshakeType.fromByte(try r.readU8()) != .key_update) return error.InvalidHandshakeType;
        const body_len = try r.readU24();
        if (body_len != 1 or r.remaining() != 1) return error.DecodeError;
        return .{ .request_update = try KeyUpdateRequest.fromByte(try r.readU8()) };
    }
};

pub const Alert = struct {
    level: AlertLevel,
    description: AlertDescription,

    pub fn encode(self: Alert) [2]u8 {
        return .{ @intFromEnum(self.level), @intFromEnum(self.description) };
    }

    pub fn decode(bytes: []const u8) WireError!Alert {
        if (bytes.len != 2) return error.DecodeError;
        const lvl: AlertLevel = switch (bytes[0]) {
            1 => .warning,
            2 => .fatal,
            else => return error.IllegalParameter,
        };
        const desc: AlertDescription = switch (bytes[1]) {
            0 => .close_notify,
            10 => .unexpected_message,
            20 => .bad_record_mac,
            22 => .record_overflow,
            40 => .handshake_failure,
            42 => .bad_certificate,
            45 => .certificate_expired,
            47 => .illegal_parameter,
            50 => .decode_error,
            51 => .decrypt_error,
            70 => .protocol_version,
            109 => .missing_extension,
            110 => .unsupported_extension,
            120 => .no_application_protocol,
            else => return error.IllegalParameter,
        };
        return .{ .level = lvl, .description = desc };
    }
};
