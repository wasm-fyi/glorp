const std = @import("std");
const crypto = std.crypto;
const mem = std.mem;
const wire = @import("wire.zig");

pub const Sha256 = crypto.hash.sha2.Sha256;
pub const HmacSha256 = crypto.auth.hmac.sha2.HmacSha256;
pub const HkdfSha256 = crypto.kdf.hkdf.HkdfSha256;
pub const X25519 = crypto.dh.X25519;

pub const HashLen = Sha256.digest_length; // 32
pub const Zeros32: [HashLen]u8 = @splat(0);

pub const KeyScheduleError = error{
    DecryptError,
    SelfCheckFailed,
    InvalidState,
};

/// Running SHA-256 transcript hash over TLS 1.3 handshake messages (RFC 8446 Section 4.4.1).
pub const Transcript = struct {
    hasher: Sha256,
    bytes_hashed: u64 = 0,
    messages_hashed: u32 = 0,

    pub fn init() Transcript {
        return .{ .hasher = Sha256.init(.{}) };
    }

    pub fn update(self: *Transcript, msg: []const u8) void {
        self.hasher.update(msg);
        self.bytes_hashed += msg.len;
        self.messages_hashed += 1;
    }

    /// Non-destructive snapshot of the current transcript hash.
    pub fn peekHash(self: *const Transcript) [HashLen]u8 {
        var copy = self.hasher;
        var out: [HashLen]u8 = undefined;
        copy.final(&out);
        return out;
    }

    /// Compute hash of current transcript plus an extra fragment without mutating state
    /// (used for RFC 8446 Section 4.2.11.2 partial ClientHello PSK binder computation).
    pub fn peekHashWith(self: *const Transcript, extra: []const u8) [HashLen]u8 {
        var copy = self.hasher;
        copy.update(extra);
        var out: [HashLen]u8 = undefined;
        copy.final(&out);
        return out;
    }

    /// RFC 8446 Section 4.4.1 HelloRetryRequest transcript compression:
    /// Replace ClientHello1 with synthetic Handshake message:
    ///   message_hash(254) || 0x00 0x00 0x20 || Hash(ClientHello1)
    pub fn replaceWithMessageHash(self: *Transcript) void {
        const ch1_hash = self.peekHash();
        self.hasher = Sha256.init(.{});
        var hdr = [4]u8{ @intFromEnum(wire.HandshakeType.message_hash), 0x00, 0x00, HashLen };
        self.hasher.update(&hdr);
        self.hasher.update(&ch1_hash);
        self.bytes_hashed = 4 + HashLen;
        self.messages_hashed = 1;
    }
};

/// RFC 8446 Section 7.1:
///   struct {
///       uint16 length = Length;
///       opaque label<7..255> = "tls13 " + Label;
///       opaque context<0..255> = Context;
///   } HkdfLabel;
///   HKDF-Expand-Label(Secret, Label, Context, Length) = HKDF-Expand(Secret, HkdfLabel, Length)
pub fn hkdfExpandLabel(
    secret: [HashLen]u8,
    label: []const u8,
    context: []const u8,
    out: []u8,
) void {
    const prefix = "tls13 ";
    const full_label_len = prefix.len + label.len;
    std.debug.assert(full_label_len <= 255);
    std.debug.assert(context.len <= 255);
    std.debug.assert(out.len <= 65535);

    var info_buf: [2 + 1 + 255 + 1 + 255]u8 = undefined;
    var pos: usize = 0;

    mem.writeInt(u16, info_buf[pos..][0..2], @intCast(out.len), .big);
    pos += 2;

    info_buf[pos] = @intCast(full_label_len);
    pos += 1;
    @memcpy(info_buf[pos..][0..prefix.len], prefix);
    pos += prefix.len;
    @memcpy(info_buf[pos..][0..label.len], label);
    pos += label.len;

    info_buf[pos] = @intCast(context.len);
    pos += 1;
    @memcpy(info_buf[pos..][0..context.len], context);
    pos += context.len;

    HkdfSha256.expand(out, info_buf[0..pos], secret);
}

/// RFC 8446 Section 7.1:
///   Derive-Secret(Secret, Label, Messages) =
///       HKDF-Expand-Label(Secret, Label, Transcript-Hash(Messages), Hash.length)
pub fn deriveSecret(secret: [HashLen]u8, label: []const u8, transcript_hash: [HashLen]u8) [HashLen]u8 {
    var out: [HashLen]u8 = undefined;
    hkdfExpandLabel(secret, label, &transcript_hash, &out);
    return out;
}

pub fn emptyHash() [HashLen]u8 {
    var h: [HashLen]u8 = undefined;
    Sha256.hash("", &h, .{});
    return h;
}

pub const TrafficKeyMaterial = struct {
    key: [32]u8 = @splat(0),
    key_len: usize = 16,
    iv: [12]u8 = @splat(0),
};

/// RFC 8446 Section 7.3 Traffic Key Calculation.
pub fn deriveTrafficKeys(secret: [HashLen]u8, cipher: wire.CipherSuite) TrafficKeyMaterial {
    var km = TrafficKeyMaterial{
        .key_len = cipher.keyLength(),
    };
    hkdfExpandLabel(secret, "key", "", km.key[0..km.key_len]);
    hkdfExpandLabel(secret, "iv", "", &km.iv);
    return km;
}

/// RFC 8446 Section 4.4.4 Finished Key & Verify Data.
pub fn deriveFinishedKey(base_secret: [HashLen]u8) [HashLen]u8 {
    var fk: [HashLen]u8 = undefined;
    hkdfExpandLabel(base_secret, "finished", "", &fk);
    return fk;
}

pub fn computeFinishedVerifyData(base_secret: [HashLen]u8, transcript_hash: [HashLen]u8) [HashLen]u8 {
    const fk = deriveFinishedKey(base_secret);
    var mac: [HashLen]u8 = undefined;
    HmacSha256.create(&mac, &transcript_hash, &fk);
    return mac;
}

pub fn verifyFinished(base_secret: [HashLen]u8, transcript_hash: [HashLen]u8, received: [HashLen]u8) KeyScheduleError!void {
    const expected = computeFinishedVerifyData(base_secret, transcript_hash);
    if (!crypto.timing_safe.eql([HashLen]u8, expected, received)) {
        return error.DecryptError;
    }
}

/// RFC 8446 Section 7.2 Updating Traffic Secrets ("traffic upd").
pub fn nextTrafficSecret(current: [HashLen]u8) [HashLen]u8 {
    var next: [HashLen]u8 = undefined;
    hkdfExpandLabel(current, "traffic upd", "", &next);
    return next;
}

pub const EpochKind = enum(u8) {
    early = 0,
    handshake = 1,
    application = 2,
    key_update = 3,
    resumption = 4,
};

pub const EpochEntry = struct {
    epoch: u32 = 0,
    kind: EpochKind = .early,
    client_secret: [HashLen]u8 = @splat(0),
    server_secret: [HashLen]u8 = @splat(0),
};

/// RFC 8446 Section 7.1 Key Schedule state machine with an epoch secret ring buffer.
pub const KeySchedule = struct {
    pub const RING_CAP = 8;

    stage: enum { early, handshake, master, complete } = .early,
    has_psk: bool = false,

    early_secret: [HashLen]u8 = @splat(0),
    binder_key: [HashLen]u8 = @splat(0),
    client_early_traffic_secret: [HashLen]u8 = @splat(0),
    early_exporter_master_secret: [HashLen]u8 = @splat(0),

    handshake_secret: [HashLen]u8 = @splat(0),
    client_hs_traffic_secret: [HashLen]u8 = @splat(0),
    server_hs_traffic_secret: [HashLen]u8 = @splat(0),

    master_secret: [HashLen]u8 = @splat(0),
    client_app_traffic_secret: [HashLen]u8 = @splat(0),
    server_app_traffic_secret: [HashLen]u8 = @splat(0),
    exporter_master_secret: [HashLen]u8 = @splat(0),
    resumption_master_secret: [HashLen]u8 = @splat(0),

    /// Ring buffer recording every derived epoch pair for auditing & checksum folding.
    ring: [RING_CAP]EpochEntry = @splat(.{}),
    ring_head: usize = 0,
    ring_count: usize = 0,
    epoch_counter: u32 = 0,

    fn pushRing(self: *KeySchedule, kind: EpochKind, c_sec: [HashLen]u8, s_sec: [HashLen]u8) void {
        self.ring[self.ring_head] = .{
            .epoch = self.epoch_counter,
            .kind = kind,
            .client_secret = c_sec,
            .server_secret = s_sec,
        };
        self.ring_head = (self.ring_head + 1) % RING_CAP;
        if (self.ring_count < RING_CAP) self.ring_count += 1;
        self.epoch_counter += 1;
    }

    pub fn init(psk: ?[HashLen]u8, is_resumption_psk: bool) KeySchedule {
        var ks = KeySchedule{
            .has_psk = psk != null,
        };
        const ikm = psk orelse Zeros32;
        ks.early_secret = HkdfSha256.extract(&Zeros32, &ikm);

        const eh = emptyHash();
        const binder_label = if (is_resumption_psk) "res binder" else "ext binder";
        ks.binder_key = deriveSecret(ks.early_secret, binder_label, eh);
        ks.pushRing(.early, ks.early_secret, ks.binder_key);
        return ks;
    }

    /// Derive early traffic secrets (optional 0-RTT / early exporter) after ClientHello.
    pub fn deriveEarlySecrets(self: *KeySchedule, ch_hash: [HashLen]u8) void {
        self.client_early_traffic_secret = deriveSecret(self.early_secret, "c e traffic", ch_hash);
        self.early_exporter_master_secret = deriveSecret(self.early_secret, "e exp master", ch_hash);
    }

    /// Advance from Early Secret -> Handshake Secret using ECDHE shared secret & CH..SH transcript.
    pub fn advanceToHandshake(
        self: *KeySchedule,
        shared_secret: [HashLen]u8,
        ch_sh_transcript_hash: [HashLen]u8,
    ) KeyScheduleError!void {
        if (self.stage != .early) return error.InvalidState;
        const derived_early = deriveSecret(self.early_secret, "derived", emptyHash());
        self.handshake_secret = HkdfSha256.extract(&derived_early, &shared_secret);
        self.client_hs_traffic_secret = deriveSecret(self.handshake_secret, "c hs traffic", ch_sh_transcript_hash);
        self.server_hs_traffic_secret = deriveSecret(self.handshake_secret, "s hs traffic", ch_sh_transcript_hash);
        self.stage = .handshake;
        self.pushRing(.handshake, self.client_hs_traffic_secret, self.server_hs_traffic_secret);
    }

    /// Advance from Handshake Secret -> Master Secret after Server Finished (CH..SF transcript).
    pub fn advanceToMaster(self: *KeySchedule, ch_sf_transcript_hash: [HashLen]u8) KeyScheduleError!void {
        if (self.stage != .handshake) return error.InvalidState;
        const derived_hs = deriveSecret(self.handshake_secret, "derived", emptyHash());
        self.master_secret = HkdfSha256.extract(&derived_hs, &Zeros32);
        self.client_app_traffic_secret = deriveSecret(self.master_secret, "c ap traffic", ch_sf_transcript_hash);
        self.server_app_traffic_secret = deriveSecret(self.master_secret, "s ap traffic", ch_sf_transcript_hash);
        self.exporter_master_secret = deriveSecret(self.master_secret, "exp master", ch_sf_transcript_hash);
        self.stage = .master;
        self.pushRing(.application, self.client_app_traffic_secret, self.server_app_traffic_secret);
    }

    /// Derive Resumption Master Secret after Client Finished (CH..CF transcript).
    pub fn finishResumptionMaster(self: *KeySchedule, ch_cf_transcript_hash: [HashLen]u8) KeyScheduleError!void {
        if (self.stage != .master) return error.InvalidState;
        self.resumption_master_secret = deriveSecret(self.master_secret, "res master", ch_cf_transcript_hash);
        self.stage = .complete;
        self.pushRing(.resumption, self.resumption_master_secret, self.exporter_master_secret);
    }

    /// RFC 8446 Section 4.6.1 Resumption PSK derivation from ticket_nonce.
    pub fn deriveResumptionPsk(self: *const KeySchedule, ticket_nonce: []const u8) [HashLen]u8 {
        var psk: [HashLen]u8 = undefined;
        hkdfExpandLabel(self.resumption_master_secret, "resumption", ticket_nonce, &psk);
        return psk;
    }

    /// Rotate client or server application traffic secret for KeyUpdate and log in ring buffer.
    pub fn rotateClientAppSecret(self: *KeySchedule) [HashLen]u8 {
        self.client_app_traffic_secret = nextTrafficSecret(self.client_app_traffic_secret);
        self.pushRing(.key_update, self.client_app_traffic_secret, self.server_app_traffic_secret);
        return self.client_app_traffic_secret;
    }

    pub fn rotateServerAppSecret(self: *KeySchedule) [HashLen]u8 {
        self.server_app_traffic_secret = nextTrafficSecret(self.server_app_traffic_secret);
        self.pushRing(.key_update, self.client_app_traffic_secret, self.server_app_traffic_secret);
        return self.server_app_traffic_secret;
    }

    /// RFC 8446 Section 7.5 TLS-Exporter:
    ///   TLS-Exporter(label, context_value, key_length) =
    ///     HKDF-Expand-Label(Derive-Secret(exporter_master_secret, label, ""),
    ///                       "exporter", Hash(context_value), key_length)
    pub fn exportKeyingMaterial(self: *const KeySchedule, label: []const u8, context: []const u8, out: []u8) void {
        const derived = deriveSecret(self.exporter_master_secret, label, emptyHash());
        var ctx_hash: [HashLen]u8 = undefined;
        Sha256.hash(context, &ctx_hash, .{});
        hkdfExpandLabel(derived, "exporter", &ctx_hash, out);
    }

    /// Compute a digest over the entire key-schedule ring history.
    pub fn ringDigest(self: *const KeySchedule) [HashLen]u8 {
        var h = Sha256.init(.{});
        var meta_buf: [8]u8 = undefined;
        mem.writeInt(u32, meta_buf[0..4], self.epoch_counter, .big);
        mem.writeInt(u32, meta_buf[4..8], @intCast(self.ring_count), .big);
        h.update(&meta_buf);
        for (self.ring[0..self.ring_count]) |entry| {
            var ebuf: [5]u8 = undefined;
            mem.writeInt(u32, ebuf[0..4], entry.epoch, .big);
            ebuf[4] = @intFromEnum(entry.kind);
            h.update(&ebuf);
            h.update(&entry.client_secret);
            h.update(&entry.server_secret);
        }
        var out: [HashLen]u8 = undefined;
        h.final(&out);
        return out;
    }
};

/// RFC 5869 (HKDF-SHA256 Test Case 1), RFC 7748 (X25519 Test Vector 1),
/// and RFC 8446 Section 7.1 Early-Secret / Empty-Hash self-check.
pub fn selfCheckVectors() KeyScheduleError![HashLen]u8 {
    // 1. RFC 5869 Test Case 1 (HKDF-SHA256)
    const ikm: [22]u8 = @splat(0x0b);
    const salt = [_]u8{ 0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0a, 0x0b, 0x0c };
    const info = [_]u8{ 0xf0, 0xf1, 0xf2, 0xf3, 0xf4, 0xf5, 0xf6, 0xf7, 0xf8, 0xf9 };
    const expected_prk = [32]u8{
        0x07, 0x77, 0x09, 0x36, 0x2c, 0x2e, 0x32, 0xdf,
        0x0d, 0xdc, 0x3f, 0x0d, 0xc4, 0x7b, 0xba, 0x63,
        0x90, 0xb6, 0xc7, 0x3b, 0xb5, 0x0f, 0x9c, 0x31,
        0x22, 0xec, 0x84, 0x4a, 0xd7, 0xc2, 0xb3, 0xe5,
    };
    const prk = HkdfSha256.extract(&salt, &ikm);
    if (!mem.eql(u8, &prk, &expected_prk)) return error.SelfCheckFailed;

    const expected_okm = [42]u8{
        0x3c, 0xb2, 0x5f, 0x25, 0xfa, 0xac, 0xd5, 0x7a, 0x90, 0x43, 0x4f, 0x64, 0xd0, 0x36,
        0x2f, 0x2a, 0x2d, 0x2d, 0x0a, 0x90, 0xcf, 0x1a, 0x5a, 0x4c, 0x5d, 0xb0, 0x2d, 0x56,
        0xec, 0xc4, 0xc5, 0xbf, 0x34, 0x00, 0x72, 0x08, 0xd5, 0xb8, 0x87, 0x18, 0x58, 0x65,
    };
    var okm: [42]u8 = undefined;
    HkdfSha256.expand(&okm, &info, prk);
    if (!mem.eql(u8, &okm, &expected_okm)) return error.SelfCheckFailed;

    // 2. RFC 7748 Section 6.1 X25519 Test Vector 1
    const alice_sk = [32]u8{
        0xa5, 0x46, 0xe3, 0x6b, 0xf0, 0x52, 0x7c, 0x9d,
        0x3b, 0x16, 0x15, 0x4b, 0x82, 0x46, 0x5e, 0xdd,
        0x62, 0x14, 0x4c, 0x0a, 0xc1, 0xfc, 0x5a, 0x18,
        0x50, 0x6a, 0x22, 0x44, 0xba, 0x44, 0x9a, 0xc4,
    };
    const bob_pk = [32]u8{
        0xe6, 0xdb, 0x68, 0x67, 0x58, 0x30, 0x30, 0xdb,
        0x35, 0x94, 0xc1, 0xa4, 0x24, 0xb1, 0x5f, 0x7c,
        0x72, 0x66, 0x24, 0xec, 0x26, 0xb3, 0x35, 0x3b,
        0x10, 0xa9, 0x03, 0xa6, 0xd0, 0xab, 0x1c, 0x4c,
    };
    const expected_shared = [32]u8{
        0xc3, 0xda, 0x55, 0x37, 0x9d, 0xe9, 0xc6, 0x90,
        0x8e, 0x94, 0xea, 0x4d, 0xf2, 0x8d, 0x08, 0x4f,
        0x32, 0xec, 0xcf, 0x03, 0x49, 0x1c, 0x71, 0xf7,
        0x54, 0xb4, 0x07, 0x55, 0x77, 0xa2, 0x85, 0x52,
    };
    const shared = X25519.scalarmult(alice_sk, bob_pk) catch return error.SelfCheckFailed;
    if (!mem.eql(u8, &shared, &expected_shared)) return error.SelfCheckFailed;

    // 3. RFC 8446 / RFC 8448 Empty SHA-256 & Early Secret (PSK = 0^32)
    const expected_empty_sha256 = [32]u8{
        0xe3, 0xb0, 0xc4, 0x42, 0x98, 0xfc, 0x1c, 0x14,
        0x9a, 0xfb, 0xf4, 0xc8, 0x99, 0x6f, 0xb9, 0x24,
        0x27, 0xae, 0x41, 0xe4, 0x64, 0x9b, 0x93, 0x4c,
        0xa4, 0x95, 0x99, 0x1b, 0x78, 0x52, 0xb8, 0x55,
    };
    const eh = emptyHash();
    if (!mem.eql(u8, &eh, &expected_empty_sha256)) return error.SelfCheckFailed;

    const expected_early_secret = [32]u8{
        0x33, 0xad, 0x0a, 0x1c, 0x60, 0x7e, 0xc0, 0x3b,
        0x09, 0xe6, 0xcd, 0x98, 0x93, 0x68, 0x0c, 0xe2,
        0x10, 0xad, 0xf3, 0x00, 0xaa, 0x1f, 0x26, 0x60,
        0xe1, 0xb2, 0x2e, 0x10, 0xf1, 0x70, 0xf9, 0x2a,
    };
    const ks = KeySchedule.init(null, false);
    if (!mem.eql(u8, &ks.early_secret, &expected_early_secret)) return error.SelfCheckFailed;

    // Fold verified outputs into a digest
    var h = Sha256.init(.{});
    h.update(&okm);
    h.update(&shared);
    h.update(&ks.early_secret);
    h.update(&ks.binder_key);
    var out: [HashLen]u8 = undefined;
    h.final(&out);
    return out;
}
