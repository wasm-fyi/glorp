const std = @import("std");
const crypto = std.crypto;
const mem = std.mem;
const wire = @import("wire.zig");
const key_schedule = @import("key_schedule.zig");

const Aes128Gcm = crypto.aead.aes_gcm.Aes128Gcm;
const Aes256Gcm = crypto.aead.aes_gcm.Aes256Gcm;
const ChaCha20Poly1305 = crypto.aead.chacha_poly.ChaCha20Poly1305;

pub const MAX_PLAINTEXT_LEN: usize = 16384;
pub const MAX_RECORD_EXPANSION: usize = 256; // RFC 8446 Section 5.2 allows up to 255 + 1 content type + 16 tag
pub const MAX_CIPHERTEXT_LEN: usize = MAX_PLAINTEXT_LEN + MAX_RECORD_EXPANSION;

pub const RecordError = error{
    BufferTooSmall,
    RecordOverflow,
    BadRecordMac,
    SequenceOverflow,
    UnexpectedMessage,
    InvalidContentType,
    InvalidProtocolVersion,
    NotEncrypted,
};

/// RFC 8446 Section 5.3 Per-Record Nonce:
///   The 64-bit record sequence number is encoded in network byte order and
///   padded to the left with zeros to iv_length (12), then XORed with static IV.
pub fn computePerRecordNonce(iv: [12]u8, seq_num: u64) [12]u8 {
    var nonce = iv;
    var seq_bytes: [8]u8 = undefined;
    mem.writeInt(u64, &seq_bytes, seq_num, .big);
    for (0..8) |i| {
        nonce[4 + i] ^= seq_bytes[i];
    }
    return nonce;
}

pub const OpenedRecord = struct {
    content_type: wire.ContentType,
    plaintext: []const u8,
    padding_len: usize,
};

/// Single-direction AEAD record protection state (RFC 8446 Section 5.2 / 5.3).
pub const CipherState = struct {
    active: bool = false,
    cipher: wire.CipherSuite = .tls_aes_128_gcm_sha256,
    secret: [32]u8 = @splat(0),
    key: [32]u8 = @splat(0),
    iv: [12]u8 = @splat(0),
    seq_num: u64 = 0,
    epoch: u32 = 0,
    records_processed: u64 = 0,
    bytes_processed: u64 = 0,

    pub fn installTrafficSecret(self: *CipherState, cipher: wire.CipherSuite, secret: [32]u8, epoch: u32) void {
        const km = key_schedule.deriveTrafficKeys(secret, cipher);
        self.active = true;
        self.cipher = cipher;
        self.secret = secret;
        self.key = km.key;
        self.iv = km.iv;
        self.seq_num = 0;
        self.epoch = epoch;
    }

    pub fn rotateSecret(self: *CipherState, new_secret: [32]u8) void {
        self.installTrafficSecret(self.cipher, new_secret, self.epoch + 1);
    }

    /// Seal a plaintext record (with inner ContentType + optional zero padding) into a complete
    /// 5-byte header + TLSCiphertext record in `out_buf`.
    pub fn seal(
        self: *CipherState,
        inner_type: wire.ContentType,
        plaintext: []const u8,
        pad_len: usize,
        out_buf: []u8,
    ) RecordError![]const u8 {
        if (!self.active) return error.NotEncrypted;
        if (self.seq_num == std.math.maxInt(u64)) return error.SequenceOverflow;
        const inner_len = plaintext.len + 1 + pad_len;
        if (inner_len > MAX_PLAINTEXT_LEN + 256) return error.RecordOverflow;
        const tag_len = self.cipher.tagLength();
        const encrypted_len = inner_len + tag_len;
        const total_len = wire.RecordHeader.size + encrypted_len;
        if (out_buf.len < total_len) return error.BufferTooSmall;

        // 1. Construct 5-byte TLSCiphertext header (also used as AAD).
        const hdr = wire.RecordHeader{
            .content_type = .application_data,
            .legacy_version = wire.ProtocolVersion.tls12,
            .length = @intCast(encrypted_len),
        };
        var aad: [5]u8 = undefined;
        hdr.encode(&aad);
        @memcpy(out_buf[0..5], &aad);

        // 2. Construct TLSInnerPlaintext in-place in ciphertext region (all Zig AEADs support
        //    non-overlapping buffers, so use a stack inner buffer for clean separation).
        var inner_buf: [4096 + 256]u8 = undefined;
        if (inner_len > inner_buf.len) return error.RecordOverflow;
        @memcpy(inner_buf[0..plaintext.len], plaintext);
        inner_buf[plaintext.len] = @intFromEnum(inner_type);
        if (pad_len > 0) {
            @memset(inner_buf[plaintext.len + 1 .. inner_len], 0);
        }

        const nonce = computePerRecordNonce(self.iv, self.seq_num);
        const ct_slice = out_buf[5 .. 5 + inner_len];
        const tag_ptr: *[16]u8 = out_buf[5 + inner_len .. 5 + encrypted_len][0..16];

        switch (self.cipher) {
            .tls_aes_128_gcm_sha256 => {
                Aes128Gcm.encrypt(ct_slice, tag_ptr, inner_buf[0..inner_len], &aad, nonce, self.key[0..16].*);
            },
            .tls_aes_256_gcm_sha256 => {
                Aes256Gcm.encrypt(ct_slice, tag_ptr, inner_buf[0..inner_len], &aad, nonce, self.key);
            },
            .tls_chacha20_poly1305_sha256 => {
                ChaCha20Poly1305.encrypt(ct_slice, tag_ptr, inner_buf[0..inner_len], &aad, nonce, self.key);
            },
        }

        self.seq_num += 1;
        self.records_processed += 1;
        self.bytes_processed += plaintext.len;
        return out_buf[0..total_len];
    }

    /// Open and authenticate an encrypted TLSCiphertext record into `plain_out`.
    pub fn open(
        self: *CipherState,
        hdr: wire.RecordHeader,
        encrypted_payload: []const u8,
        plain_out: []u8,
    ) RecordError!OpenedRecord {
        if (!self.active) return error.NotEncrypted;
        if (self.seq_num == std.math.maxInt(u64)) return error.SequenceOverflow;
        if (hdr.content_type != .application_data) return error.UnexpectedMessage;
        if (hdr.legacy_version != wire.ProtocolVersion.tls12) return error.InvalidProtocolVersion;
        const tag_len = self.cipher.tagLength();
        if (encrypted_payload.len < tag_len + 1) return error.BadRecordMac;

        const inner_len = encrypted_payload.len - tag_len;
        if (plain_out.len < inner_len) return error.BufferTooSmall;

        var aad: [5]u8 = undefined;
        hdr.encode(&aad);
        const nonce = computePerRecordNonce(self.iv, self.seq_num);
        const ct = encrypted_payload[0..inner_len];
        const tag: [16]u8 = encrypted_payload[inner_len..][0..16].*;
        const dst = plain_out[0..inner_len];

        switch (self.cipher) {
            .tls_aes_128_gcm_sha256 => {
                Aes128Gcm.decrypt(dst, ct, tag, &aad, nonce, self.key[0..16].*) catch return error.BadRecordMac;
            },
            .tls_aes_256_gcm_sha256 => {
                Aes256Gcm.decrypt(dst, ct, tag, &aad, nonce, self.key) catch return error.BadRecordMac;
            },
            .tls_chacha20_poly1305_sha256 => {
                ChaCha20Poly1305.decrypt(dst, ct, tag, &aad, nonce, self.key) catch return error.BadRecordMac;
            },
        }

        // Strip trailing zero padding to find inner ContentType (RFC 8446 Section 5.4).
        var idx: usize = inner_len;
        while (idx > 0 and dst[idx - 1] == 0) {
            idx -= 1;
        }
        if (idx == 0) return error.UnexpectedMessage;
        const inner_ct = wire.ContentType.fromByte(dst[idx - 1]) catch return error.InvalidContentType;
        const content_len = idx - 1;
        const pad_len = inner_len - idx;

        self.seq_num += 1;
        self.records_processed += 1;
        self.bytes_processed += content_len;

        return .{
            .content_type = inner_ct,
            .plaintext = dst[0..content_len],
            .padding_len = pad_len,
        };
    }
};

/// In-memory FIFO byte pipe simulating a TCP stream between Client and Server.
pub const WirePipe = struct {
    buf: []u8,
    head: usize = 0,
    tail: usize = 0,
    len: usize = 0,
    total_written: u64 = 0,

    pub fn init(backing: []u8) WirePipe {
        return .{ .buf = backing };
    }

    pub fn available(self: *const WirePipe) usize {
        return self.len;
    }

    pub fn writeAll(self: *WirePipe, data: []const u8) RecordError!void {
        if (self.len + data.len > self.buf.len) return error.BufferTooSmall;
        const cap = self.buf.len;
        const first = @min(data.len, cap - self.tail);
        @memcpy(self.buf[self.tail..][0..first], data[0..first]);
        if (first < data.len) {
            const rem = data.len - first;
            @memcpy(self.buf[0..rem], data[first..]);
        }
        self.tail = (self.tail + data.len) % cap;
        self.len += data.len;
        self.total_written += data.len;
    }

    pub fn peekSlice(self: *const WirePipe, out: []u8) bool {
        if (self.len < out.len) return false;
        const cap = self.buf.len;
        const first = @min(out.len, cap - self.head);
        @memcpy(out[0..first], self.buf[self.head..][0..first]);
        if (first < out.len) {
            const rem = out.len - first;
            @memcpy(out[first..], self.buf[0..rem]);
        }
        return true;
    }

    pub fn readExact(self: *WirePipe, out: []u8) bool {
        if (!self.peekSlice(out)) return false;
        self.head = (self.head + out.len) % self.buf.len;
        self.len -= out.len;
        return true;
    }

    /// Flip a bit in a queued byte (for negative AEAD tamper testing).
    pub fn flipBitAt(self: *WirePipe, offset_from_head: usize, bit_mask: u8) bool {
        if (offset_from_head >= self.len) return false;
        const pos = (self.head + offset_from_head) % self.buf.len;
        self.buf[pos] ^= bit_mask;
        return true;
    }
};

/// Bidirectional TLS 1.3 record framing, fragmentation, encryption/decryption, and reassembly.
pub const RecordLayer = struct {
    read_cipher: CipherState = .{},
    write_cipher: CipherState = .{},
    max_fragment_size: usize = 1024,
    padding_len: usize = 0,

    // Reassembly buffer for handshake messages split across multiple TLS records
    hs_buf: [8192]u8 = undefined,
    hs_len: usize = 0,

    pub fn sendPlaintextRecord(
        pipe: *WirePipe,
        ct: wire.ContentType,
        legacy_ver: u16,
        payload: []const u8,
    ) RecordError!void {
        if (payload.len > MAX_PLAINTEXT_LEN) return error.RecordOverflow;
        var hdr_bytes: [5]u8 = undefined;
        (wire.RecordHeader{
            .content_type = ct,
            .legacy_version = legacy_ver,
            .length = @intCast(payload.len),
        }).encode(&hdr_bytes);
        try pipe.writeAll(&hdr_bytes);
        try pipe.writeAll(payload);
    }

    /// Fragment and send a message either as plaintext or encrypted AEAD records.
    pub fn sendMessage(
        self: *RecordLayer,
        pipe: *WirePipe,
        ct: wire.ContentType,
        payload: []const u8,
    ) RecordError!void {
        const frag_max = @min(self.max_fragment_size, 3072);
        var offset: usize = 0;
        var record_scratch: [4096 + 512]u8 = undefined;
        while (offset < payload.len or (payload.len == 0 and offset == 0)) {
            const chunk_len = @min(frag_max, payload.len - offset);
            const chunk = payload[offset .. offset + chunk_len];
            if (self.write_cipher.active) {
                const sealed = try self.write_cipher.seal(ct, chunk, self.padding_len, &record_scratch);
                try pipe.writeAll(sealed);
            } else {
                const legacy_ver = if (ct == .handshake and offset == 0 and chunk.len > 0 and chunk[0] == @intFromEnum(wire.HandshakeType.client_hello))
                    wire.ProtocolVersion.tls10
                else
                    wire.ProtocolVersion.tls12;
                try sendPlaintextRecord(pipe, ct, legacy_ver, chunk);
            }
            offset += chunk_len;
            if (payload.len == 0) break;
        }
    }

    pub const ReceivedRecord = struct {
        content_type: wire.ContentType,
        payload_len: usize,
        padding_len: usize,
    };

    /// Receive and decrypt (if read_cipher is active) the next single TLS record from `pipe`.
    pub fn recvRecord(
        self: *RecordLayer,
        pipe: *WirePipe,
        out_buf: []u8,
    ) RecordError!?ReceivedRecord {
        var hdr_bytes: [5]u8 = undefined;
        if (!pipe.peekSlice(&hdr_bytes)) return null;
        const hdr = wire.RecordHeader.decode(&hdr_bytes) catch return error.InvalidContentType;
        if (pipe.available() < 5 + hdr.length) return null;

        // Consume header
        _ = pipe.readExact(&hdr_bytes);
        var raw_payload: [4096 + 512]u8 = undefined;
        if (hdr.length > raw_payload.len) return error.RecordOverflow;
        _ = pipe.readExact(raw_payload[0..hdr.length]);

        // RFC 8446 Section 5 middlebox compatibility: silently skip ChangeCipherSpec records.
        if (hdr.content_type == .change_cipher_spec) {
            return .{ .content_type = .change_cipher_spec, .payload_len = 0, .padding_len = 0 };
        }

        if (self.read_cipher.active) {
            const opened = try self.read_cipher.open(hdr, raw_payload[0..hdr.length], out_buf);
            return .{
                .content_type = opened.content_type,
                .payload_len = opened.plaintext.len,
                .padding_len = opened.padding_len,
            };
        } else {
            if (out_buf.len < hdr.length) return error.BufferTooSmall;
            @memcpy(out_buf[0..hdr.length], raw_payload[0..hdr.length]);
            return .{
                .content_type = hdr.content_type,
                .payload_len = hdr.length,
                .padding_len = 0,
            };
        }
    }

    /// Append decrypted handshake fragment into the handshake reassembly queue.
    pub fn queueHandshakeBytes(self: *RecordLayer, data: []const u8) RecordError!void {
        if (self.hs_len + data.len > self.hs_buf.len) return error.BufferTooSmall;
        @memcpy(self.hs_buf[self.hs_len..][0..data.len], data);
        self.hs_len += data.len;
    }

    /// Pop one complete Handshake message (4-byte header + body) from the reassembly queue.
    pub fn popHandshakeMessage(self: *RecordLayer, out_buf: []u8) RecordError!?usize {
        if (self.hs_len < wire.HandshakeHeader.size) return null;
        const hh = wire.HandshakeHeader.decode(self.hs_buf[0..4]) catch return error.UnexpectedMessage;
        const msg_len = wire.HandshakeHeader.size + @as(usize, hh.length);
        if (self.hs_len < msg_len) return null;
        if (out_buf.len < msg_len) return error.BufferTooSmall;
        @memcpy(out_buf[0..msg_len], self.hs_buf[0..msg_len]);
        const rem = self.hs_len - msg_len;
        if (rem > 0) {
            mem.copyForwards(u8, self.hs_buf[0..rem], self.hs_buf[msg_len..self.hs_len]);
        }
        self.hs_len = rem;
        return msg_len;
    }
};
