const std = @import("std");
const crypto = std.crypto;
const mem = std.mem;
const wire = @import("wire.zig");
const ks = @import("key_schedule.zig");
const rec = @import("record.zig");

const Sha256 = crypto.hash.sha2.Sha256;
const HmacSha256 = crypto.auth.hmac.sha2.HmacSha256;
const X25519 = crypto.dh.X25519;
const Ed25519 = crypto.sign.Ed25519;

pub const TlsError = wire.WireError || ks.KeyScheduleError || rec.RecordError || error{
    HandshakeFailed,
    BadCertificate,
    CertificateExpired,
    HostnameMismatch,
    SignatureVerificationFailed,
    KeyExchangeFailed,
    UnexpectedHandshakeMessage,
    InvalidCookie,
    UnknownPskIdentity,
    ProtocolViolation,
    Deadlock,
    NegativeTestFailed,
};

/// Deterministic SHA-256 counter DRBG for repeatable key/nonce/payload synthesis.
pub const DetDrbg = struct {
    state: [32]u8,
    counter: u64 = 0,

    pub fn init(seed: []const u8) DetDrbg {
        var h: [32]u8 = undefined;
        Sha256.hash(seed, &h, .{});
        return .{ .state = h, .counter = 0 };
    }

    pub fn fill(self: *DetDrbg, out: []u8) void {
        var offset: usize = 0;
        while (offset < out.len) {
            var h = Sha256.init(.{});
            h.update(&self.state);
            var ctr_buf: [8]u8 = undefined;
            mem.writeInt(u64, &ctr_buf, self.counter, .big);
            h.update(&ctr_buf);
            var block: [32]u8 = undefined;
            h.final(&block);
            self.counter += 1;

            const n = @min(32, out.len - offset);
            @memcpy(out[offset..][0..n], block[0..n]);
            offset += n;
        }
    }

    pub fn nextBytes(self: *DetDrbg, comptime N: usize) [N]u8 {
        var out: [N]u8 = undefined;
        self.fill(&out);
        return out;
    }

    pub fn nextU32(self: *DetDrbg) u32 {
        const b = self.nextBytes(4);
        return mem.readInt(u32, &b, .big);
    }
};

pub const EndpointCredentials = struct {
    key_pair: Ed25519.KeyPair,
    leaf_der: [384]u8 = @splat(0),
    leaf_len: usize = 0,
    ca_der: [384]u8 = @splat(0),
    ca_len: usize = 0,
};

pub const TrustStore = struct {
    ca_key_pair: Ed25519.KeyPair,
    ca_cert: wire.CompactCert,
    ca_der: [384]u8 = @splat(0),
    ca_len: usize = 0,
    current_time: u64 = 1_750_000_000,

    pub fn initDeterministic(drbg: *DetDrbg) TlsError!TrustStore {
        const seed = drbg.nextBytes(32);
        const kp = Ed25519.KeyPair.generateDeterministic(seed) catch return error.KeyExchangeFailed;
        var cert = wire.CompactCert{
            .serial = 0x0001_0000_0000_0001,
            .not_before = 1_700_000_000,
            .not_after = 1_900_000_000,
            .is_ca = true,
            .public_key = kp.public_key.toBytes(),
        };
        const cn = "Glorp Root CA Ed25519";
        @memcpy(cert.subject_cn[0..cn.len], cn);
        cert.subject_len = cn.len;
        @memcpy(cert.issuer_cn[0..cn.len], cn);
        cert.issuer_len = cn.len;

        var tbs_buf: [256]u8 = undefined;
        const tbs = try cert.encodeTbs(&tbs_buf);
        const sig = kp.sign(tbs, null) catch return error.KeyExchangeFailed;
        cert.signature = sig.toBytes();

        var store = TrustStore{
            .ca_key_pair = kp,
            .ca_cert = cert,
        };
        const der = try cert.encode(&store.ca_der);
        store.ca_len = der.len;
        return store;
    }

    pub fn issueLeaf(self: *const TrustStore, drbg: *DetDrbg, common_name: []const u8, serial: u64) TlsError!EndpointCredentials {
        const seed = drbg.nextBytes(32);
        const kp = Ed25519.KeyPair.generateDeterministic(seed) catch return error.KeyExchangeFailed;
        var cert = wire.CompactCert{
            .serial = serial,
            .not_before = 1_710_000_000,
            .not_after = 1_850_000_000,
            .is_ca = false,
            .public_key = kp.public_key.toBytes(),
        };
        if (common_name.len > cert.subject_cn.len) return error.BadCertificate;
        @memcpy(cert.subject_cn[0..common_name.len], common_name);
        cert.subject_len = common_name.len;
        @memcpy(cert.issuer_cn[0..self.ca_cert.subject_len], self.ca_cert.subjectSlice());
        cert.issuer_len = self.ca_cert.subject_len;

        var tbs_buf: [256]u8 = undefined;
        const tbs = try cert.encodeTbs(&tbs_buf);
        const sig = self.ca_key_pair.sign(tbs, null) catch return error.KeyExchangeFailed;
        cert.signature = sig.toBytes();

        var creds = EndpointCredentials{
            .key_pair = kp,
            .ca_der = self.ca_der,
            .ca_len = self.ca_len,
        };
        const leaf_der = try cert.encode(&creds.leaf_der);
        creds.leaf_len = leaf_der.len;
        return creds;
    }

    /// Verify leaf certificate chain (and optional expected hostname) against the trusted Root CA.
    pub fn verifyCertMessage(
        self: *const TrustStore,
        cm: *const wire.CertificateMsg,
        expected_cn: ?[]const u8,
    ) TlsError!Ed25519.PublicKey {
        if (cm.cert_count == 0) return error.BadCertificate;
        const leaf_dec = wire.CompactCert.decode(cm.certs[0][0..cm.cert_lens[0]]) catch return error.BadCertificate;
        const leaf = leaf_dec.cert;

        // Check validity period
        if (self.current_time < leaf.not_before or self.current_time > leaf.not_after) {
            return error.CertificateExpired;
        }
        if (leaf.is_ca) return error.BadCertificate;

        // Verify optional hostname match
        if (expected_cn) |cn| {
            if (!mem.eql(u8, leaf.subjectSlice(), cn)) return error.HostnameMismatch;
        }

        // Verify issuer matches our Root CA
        if (!mem.eql(u8, leaf.issuerSlice(), self.ca_cert.subjectSlice())) return error.BadCertificate;

        // Verify Root CA signature on leaf TBS bytes
        const sig = Ed25519.Signature.fromBytes(leaf.signature);
        sig.verify(leaf_dec.tbs_bytes, self.ca_key_pair.public_key) catch return error.SignatureVerificationFailed;

        // If an intermediate/root cert was attached in slot 1, verify its self-signature too
        if (cm.cert_count >= 2) {
            const ca_dec = wire.CompactCert.decode(cm.certs[1][0..cm.cert_lens[1]]) catch return error.BadCertificate;
            if (!mem.eql(u8, &ca_dec.cert.public_key, &self.ca_cert.public_key)) return error.BadCertificate;
            const ca_sig = Ed25519.Signature.fromBytes(ca_dec.cert.signature);
            ca_sig.verify(ca_dec.tbs_bytes, self.ca_key_pair.public_key) catch return error.SignatureVerificationFailed;
        }

        return Ed25519.PublicKey.fromBytes(leaf.public_key) catch return error.BadCertificate;
    }
};

/// RFC 8446 Section 4.4.3 CertificateVerify signed content:
///   64 * 0x20 || context_string || 0x00 || Transcript-Hash
pub fn buildCertificateVerifyContent(is_server: bool, transcript_hash: [32]u8) [130]u8 {
    var buf: [130]u8 = undefined;
    @memset(buf[0..64], 0x20);
    const ctx = if (is_server)
        "TLS 1.3, server CertificateVerify"
    else
        "TLS 1.3, client CertificateVerify";
    @memcpy(buf[64..97], ctx);
    buf[97] = 0x00;
    @memcpy(buf[98..130], &transcript_hash);
    return buf;
}

pub const ResumptionTicket = struct {
    valid: bool = false,
    cipher_suite: wire.CipherSuite = .tls_aes_128_gcm_sha256,
    ticket: [64]u8 = @splat(0),
    ticket_len: usize = 0,
    nonce: [16]u8 = @splat(0),
    nonce_len: usize = 0,
    age_add: u32 = 0,
    lifetime: u32 = 0,
    psk: [32]u8 = @splat(0),
};

pub const SessionConfig = struct {
    cipher_suite: wire.CipherSuite = .tls_aes_128_gcm_sha256,
    sni: []const u8 = "api.glorp.wasm.fyi",
    alpn: []const u8 = "h2",
    require_client_auth: bool = false,
    force_hrr: bool = false,
    use_resumption_ticket: ?*const ResumptionTicket = null,
    max_fragment_size: usize = 512,
    record_padding: usize = 16,
    key_updates: u32 = 1,
};

pub const ClientState = enum {
    start,
    wait_sh,
    wait_ee,
    wait_cert_cr,
    wait_cert,
    wait_cv,
    wait_finished,
    connected,
    closed,
};

pub const ServerState = enum {
    start,
    wait_ch2,
    wait_client_cert,
    wait_client_cv,
    wait_finished,
    connected,
    closed,
};

pub const ClientEndpoint = struct {
    state: ClientState = .start,
    config: SessionConfig,
    trust: *const TrustStore,
    creds: *const EndpointCredentials,
    drbg: DetDrbg,

    transcript: ks.Transcript = ks.Transcript.init(),
    key_schedule: ks.KeySchedule = undefined,
    records: rec.RecordLayer = .{},

    eph_kp: X25519.KeyPair = undefined,
    negotiated_cipher: wire.CipherSuite = .tls_aes_128_gcm_sha256,
    negotiated_alpn: [32]u8 = @splat(0),
    negotiated_alpn_len: usize = 0,
    did_hrr: bool = false,
    used_psk: bool = false,

    peer_pubkey: ?Ed25519.PublicKey = null,
    cert_requested: bool = false,
    cert_req_ctx: [32]u8 = @splat(0),
    cert_req_ctx_len: usize = 0,

    received_ticket: ResumptionTicket = .{},
    app_rx_hash: Sha256 = Sha256.init(.{}),
    app_rx_bytes: u64 = 0,
    key_updates_done: u32 = 0,

    pub fn init(
        config: SessionConfig,
        trust: *const TrustStore,
        creds: *const EndpointCredentials,
        seed: []const u8,
    ) ClientEndpoint {
        var c = ClientEndpoint{
            .config = config,
            .trust = trust,
            .creds = creds,
            .drbg = DetDrbg.init(seed),
        };
        c.records.max_fragment_size = config.max_fragment_size;
        c.records.padding_len = config.record_padding;
        if (config.use_resumption_ticket) |t| {
            c.key_schedule = ks.KeySchedule.init(t.psk, true);
        } else {
            c.key_schedule = ks.KeySchedule.init(null, false);
        }
        return c;
    }

    pub fn startHandshake(self: *ClientEndpoint, tx: *rec.WirePipe) TlsError!void {
        if (self.state != .start) return error.ProtocolViolation;
        try self.sendClientHello(tx, null, self.config.force_hrr);
        self.state = .wait_sh;
    }

    fn sendClientHello(self: *ClientEndpoint, tx: *rec.WirePipe, cookie: ?[]const u8, send_wrong_group: bool) TlsError!void {
        var ch = wire.ClientHello{
            .random = self.drbg.nextBytes(32),
            .legacy_session_id = self.drbg.nextBytes(32),
            .legacy_session_id_len = 32,
            .cipher_suite_count = 1,
            .cipher_suites = .{
                self.config.cipher_suite,
                .tls_aes_128_gcm_sha256,
                .tls_aes_256_gcm_sha256,
                .tls_chacha20_poly1305_sha256,
            },
        };
        @memcpy(ch.sni[0..self.config.sni.len], self.config.sni);
        ch.sni_len = self.config.sni.len;
        @memcpy(ch.alpn[0..self.config.alpn.len], self.config.alpn);
        ch.alpn_len = self.config.alpn.len;

        if (cookie) |ck| {
            @memcpy(ch.cookie[0..ck.len], ck);
            ch.cookie_len = ck.len;
        }

        if (send_wrong_group) {
            // Deliberately offer a non-X25519 share (secp256r1) to trigger server HelloRetryRequest
            var fake_p256 = wire.KeyShareEntry{
                .group = @intFromEnum(wire.NamedGroup.secp256r1),
                .key_len = 65,
            };
            fake_p256.key_exchange[0] = 0x04;
            self.drbg.fill(fake_p256.key_exchange[1..65]);
            ch.key_shares[0] = fake_p256;
            ch.key_share_count = 1;
        } else {
            const eph_seed = self.drbg.nextBytes(32);
            self.eph_kp = X25519.KeyPair.generateDeterministic(eph_seed);
            var x_entry = wire.KeyShareEntry{
                .group = @intFromEnum(wire.NamedGroup.x25519),
                .key_len = 32,
            };
            @memcpy(x_entry.key_exchange[0..32], &self.eph_kp.public_key);
            ch.key_shares[0] = x_entry;
            ch.key_share_count = 1;
        }

        if (self.config.use_resumption_ticket) |t| {
            ch.psk_offer.present = true;
            @memcpy(ch.psk_offer.identity[0..t.ticket_len], t.ticket[0..t.ticket_len]);
            ch.psk_offer.identity_len = t.ticket_len;
            ch.psk_offer.obfuscated_ticket_age = t.age_add +% 250; // 250ms simulated ticket age
            ch.psk_offer.binder = @splat(0);
        }

        var ch_buf: [1024]u8 = undefined;
        const ch_bytes = try ch.encode(&ch_buf);

        // Compute & patch PSK binder over truncated ClientHello (RFC 8446 Section 4.2.11.2)
        if (ch.psk_offer.present) {
            const partial_hash = self.transcript.peekHashWith(ch_bytes[0..ch.binders_offset]);
            const binder = ks.computeFinishedVerifyData(self.key_schedule.binder_key, partial_hash);
            // Layout at binders_offset: [u16 binders_len][u8 32][32 bytes binder]
            @memcpy(ch_bytes[ch.binders_offset + 3 ..][0..32], &binder);
        }

        self.transcript.update(ch_bytes);
        if (ch.psk_offer.present and !send_wrong_group) {
            self.key_schedule.deriveEarlySecrets(self.transcript.peekHash());
        }
        try self.records.sendMessage(tx, .handshake, ch_bytes);
    }

    pub fn poll(self: *ClientEndpoint, rx: *rec.WirePipe, tx: *rec.WirePipe) TlsError!bool {
        var plain_buf: [4096 + 256]u8 = undefined;
        const maybe_rec = try self.records.recvRecord(rx, &plain_buf);
        if (maybe_rec == null) return false;
        const r = maybe_rec.?;

        switch (r.content_type) {
            .change_cipher_spec => return true,
            .alert => {
                const alert = try wire.Alert.decode(plain_buf[0..r.payload_len]);
                if (alert.description == .close_notify) {
                    self.state = .closed;
                    return true;
                }
                return error.HandshakeFailed;
            },
            .application_data => {
                if (self.state != .connected) return error.UnexpectedMessage;
                self.app_rx_hash.update(plain_buf[0..r.payload_len]);
                self.app_rx_bytes += r.payload_len;
                return true;
            },
            .handshake => {
                try self.records.queueHandshakeBytes(plain_buf[0..r.payload_len]);
                var msg_buf: [2048]u8 = undefined;
                while (try self.records.popHandshakeMessage(&msg_buf)) |mlen| {
                    try self.handleHandshakeMessage(msg_buf[0..mlen], tx);
                }
                return true;
            },
        }
    }

    fn handleHandshakeMessage(self: *ClientEndpoint, msg: []const u8, tx: *rec.WirePipe) TlsError!void {
        const hh = try wire.HandshakeHeader.decode(msg[0..4]);

        switch (self.state) {
            .wait_sh => {
                if (hh.msg_type != .server_hello) return error.UnexpectedHandshakeMessage;
                const sh = try wire.ServerHello.decode(msg);
                self.negotiated_cipher = sh.cipher_suite;

                if (sh.isHelloRetryRequest()) {
                    if (self.did_hrr) return error.ProtocolViolation;
                    self.did_hrr = true;
                    // RFC 8446 Section 4.4.1 transcript compression
                    self.transcript.replaceWithMessageHash();
                    self.transcript.update(msg);
                    const ck: ?[]const u8 = if (sh.cookie_len > 0) sh.cookie[0..sh.cookie_len] else null;
                    try self.sendClientHello(tx, ck, false);
                    return;
                }

                // Normal ServerHello
                if (sh.key_share.group != @intFromEnum(wire.NamedGroup.x25519) or sh.key_share.key_len != 32) {
                    return error.KeyExchangeFailed;
                }
                if (sh.selected_psk_identity != null) {
                    self.used_psk = true;
                } else if (self.config.use_resumption_ticket != null) {
                    // Server declined PSK; reset early secret with 0^32
                    self.key_schedule = ks.KeySchedule.init(null, false);
                    self.used_psk = false;
                }

                self.transcript.update(msg);
                const peer_x25519: [32]u8 = sh.key_share.key_exchange[0..32].*;
                const shared = X25519.scalarmult(self.eph_kp.secret_key, peer_x25519) catch return error.KeyExchangeFailed;
                try self.key_schedule.advanceToHandshake(shared, self.transcript.peekHash());

                // Install handshake traffic keys
                self.records.read_cipher.installTrafficSecret(self.negotiated_cipher, self.key_schedule.server_hs_traffic_secret, 1);
                self.records.write_cipher.installTrafficSecret(self.negotiated_cipher, self.key_schedule.client_hs_traffic_secret, 1);
                self.state = .wait_ee;
            },
            .wait_ee => {
                if (hh.msg_type != .encrypted_extensions) return error.UnexpectedHandshakeMessage;
                const ee = try wire.EncryptedExtensions.decode(msg);
                @memcpy(self.negotiated_alpn[0..ee.alpn_len], ee.alpn[0..ee.alpn_len]);
                self.negotiated_alpn_len = ee.alpn_len;
                self.transcript.update(msg);
                self.state = if (self.used_psk) .wait_finished else .wait_cert_cr;
            },
            .wait_cert_cr => {
                if (hh.msg_type == .certificate_request) {
                    const cr = try wire.CertificateRequest.decode(msg);
                    self.cert_requested = true;
                    @memcpy(self.cert_req_ctx[0..cr.context_len], cr.context[0..cr.context_len]);
                    self.cert_req_ctx_len = cr.context_len;
                    self.transcript.update(msg);
                    self.state = .wait_cert;
                } else if (hh.msg_type == .certificate) {
                    try self.processServerCert(msg);
                } else {
                    return error.UnexpectedHandshakeMessage;
                }
            },
            .wait_cert => {
                if (hh.msg_type != .certificate) return error.UnexpectedHandshakeMessage;
                try self.processServerCert(msg);
            },
            .wait_cv => {
                if (hh.msg_type != .certificate_verify) return error.UnexpectedHandshakeMessage;
                const cv = try wire.CertificateVerify.decode(msg);
                const signed_content = buildCertificateVerifyContent(true, self.transcript.peekHash());
                const sig = Ed25519.Signature.fromBytes(cv.signature);
                const pk = self.peer_pubkey orelse return error.BadCertificate;
                sig.verify(&signed_content, pk) catch return error.SignatureVerificationFailed;
                self.transcript.update(msg);
                self.state = .wait_finished;
            },
            .wait_finished => {
                if (hh.msg_type != .finished) return error.UnexpectedHandshakeMessage;
                const fin = try wire.Finished.decode(msg);
                const th = self.transcript.peekHash();
                try ks.verifyFinished(self.key_schedule.server_hs_traffic_secret, th, fin.verify_data);
                self.transcript.update(msg);

                // Derive Master & Application Traffic Secrets from CH..ServerFinished
                try self.key_schedule.advanceToMaster(self.transcript.peekHash());

                // Switch READ cipher immediately to server application traffic secret
                self.records.read_cipher.installTrafficSecret(self.negotiated_cipher, self.key_schedule.server_app_traffic_secret, 2);

                // Send optional Client Certificate + CertificateVerify (under client HS write cipher!)
                if (self.cert_requested) {
                    var cm = wire.CertificateMsg{
                        .context_len = self.cert_req_ctx_len,
                        .cert_count = 2,
                    };
                    @memcpy(cm.context[0..self.cert_req_ctx_len], self.cert_req_ctx[0..self.cert_req_ctx_len]);
                    @memcpy(cm.certs[0][0..self.creds.leaf_len], self.creds.leaf_der[0..self.creds.leaf_len]);
                    cm.cert_lens[0] = self.creds.leaf_len;
                    @memcpy(cm.certs[1][0..self.creds.ca_len], self.creds.ca_der[0..self.creds.ca_len]);
                    cm.cert_lens[1] = self.creds.ca_len;

                    var cbuf: [1024]u8 = undefined;
                    const cbytes = try cm.encode(&cbuf);
                    self.transcript.update(cbytes);
                    try self.records.sendMessage(tx, .handshake, cbytes);

                    const cv_content = buildCertificateVerifyContent(false, self.transcript.peekHash());
                    const sig = self.creds.key_pair.sign(&cv_content, null) catch return error.KeyExchangeFailed;
                    const cv = wire.CertificateVerify{
                        .scheme = .ed25519,
                        .signature = sig.toBytes(),
                    };
                    var cv_buf: [128]u8 = undefined;
                    const cv_bytes = try cv.encode(&cv_buf);
                    self.transcript.update(cv_bytes);
                    try self.records.sendMessage(tx, .handshake, cv_bytes);
                }

                // Send Client Finished
                const cfin = wire.Finished{
                    .verify_data = ks.computeFinishedVerifyData(self.key_schedule.client_hs_traffic_secret, self.transcript.peekHash()),
                };
                var fbuf: [64]u8 = undefined;
                const fbytes = try cfin.encode(&fbuf);
                self.transcript.update(fbytes);
                try self.records.sendMessage(tx, .handshake, fbytes);

                // Derive Resumption Master Secret & switch WRITE cipher to client application traffic secret
                try self.key_schedule.finishResumptionMaster(self.transcript.peekHash());
                self.records.write_cipher.installTrafficSecret(self.negotiated_cipher, self.key_schedule.client_app_traffic_secret, 2);
                self.state = .connected;
            },
            .connected => {
                switch (hh.msg_type) {
                    .new_session_ticket => {
                        const nst = try wire.NewSessionTicket.decode(msg);
                        self.received_ticket = .{
                            .valid = true,
                            .cipher_suite = self.negotiated_cipher,
                            .ticket = nst.ticket,
                            .ticket_len = nst.ticket_len,
                            .nonce = nst.nonce,
                            .nonce_len = nst.nonce_len,
                            .age_add = nst.ticket_age_add,
                            .lifetime = nst.ticket_lifetime,
                            .psk = self.key_schedule.deriveResumptionPsk(nst.nonce[0..nst.nonce_len]),
                        };
                    },
                    .key_update => {
                        const ku = try wire.KeyUpdate.decode(msg);
                        const next_s = self.key_schedule.rotateServerAppSecret();
                        self.records.read_cipher.rotateSecret(next_s);
                        self.key_updates_done += 1;
                        if (ku.request_update == .update_requested) {
                            try self.initiateKeyUpdate(tx, false);
                        }
                    },
                    else => return error.UnexpectedHandshakeMessage,
                }
            },
            else => return error.UnexpectedHandshakeMessage,
        }
    }

    fn processServerCert(self: *ClientEndpoint, msg: []const u8) TlsError!void {
        const cm = try wire.CertificateMsg.decode(msg);
        self.peer_pubkey = try self.trust.verifyCertMessage(&cm, self.config.sni);
        self.transcript.update(msg);
        self.state = .wait_cv;
    }

    pub fn sendAppData(self: *ClientEndpoint, tx: *rec.WirePipe, data: []const u8) TlsError!void {
        if (self.state != .connected) return error.ProtocolViolation;
        try self.records.sendMessage(tx, .application_data, data);
    }

    pub fn initiateKeyUpdate(self: *ClientEndpoint, tx: *rec.WirePipe, request_peer_update: bool) TlsError!void {
        if (self.state != .connected) return error.ProtocolViolation;
        var ku_buf: [16]u8 = undefined;
        const ku = wire.KeyUpdate{
            .request_update = if (request_peer_update) .update_requested else .update_not_requested,
        };
        const ku_bytes = try ku.encode(&ku_buf);
        try self.records.sendMessage(tx, .handshake, ku_bytes);
        const next_c = self.key_schedule.rotateClientAppSecret();
        self.records.write_cipher.rotateSecret(next_c);
        self.key_updates_done += 1;
    }

    pub fn sendCloseNotify(self: *ClientEndpoint, tx: *rec.WirePipe) TlsError!void {
        const alert = (wire.Alert{ .level = .warning, .description = .close_notify }).encode();
        try self.records.sendMessage(tx, .alert, &alert);
    }
};

pub const ServerEndpoint = struct {
    state: ServerState = .start,
    config: SessionConfig,
    trust: *const TrustStore,
    creds: *const EndpointCredentials,
    drbg: DetDrbg,
    cookie_key: [32]u8,

    transcript: ks.Transcript = ks.Transcript.init(),
    key_schedule: ks.KeySchedule = undefined,
    records: rec.RecordLayer = .{},

    negotiated_cipher: wire.CipherSuite = .tls_aes_128_gcm_sha256,
    expected_cookie: [32]u8 = @splat(0),
    used_psk: bool = false,
    peer_pubkey: ?Ed25519.PublicKey = null,
    cert_req_ctx: [16]u8 = @splat(0),

    issued_ticket: ResumptionTicket = .{},
    known_ticket: ?*const ResumptionTicket = null,

    app_rx_hash: Sha256 = Sha256.init(.{}),
    app_rx_bytes: u64 = 0,
    key_updates_done: u32 = 0,

    pub fn init(
        config: SessionConfig,
        trust: *const TrustStore,
        creds: *const EndpointCredentials,
        seed: []const u8,
    ) ServerEndpoint {
        var drbg = DetDrbg.init(seed);
        const ck = drbg.nextBytes(32);
        var s = ServerEndpoint{
            .config = config,
            .trust = trust,
            .creds = creds,
            .drbg = drbg,
            .cookie_key = ck,
            .known_ticket = config.use_resumption_ticket,
        };
        s.records.max_fragment_size = config.max_fragment_size;
        s.records.padding_len = config.record_padding;
        s.key_schedule = ks.KeySchedule.init(null, false);
        return s;
    }

    pub fn poll(self: *ServerEndpoint, rx: *rec.WirePipe, tx: *rec.WirePipe) TlsError!bool {
        var plain_buf: [4096 + 256]u8 = undefined;
        const maybe_rec = try self.records.recvRecord(rx, &plain_buf);
        if (maybe_rec == null) return false;
        const r = maybe_rec.?;

        switch (r.content_type) {
            .change_cipher_spec => return true,
            .alert => {
                const alert = try wire.Alert.decode(plain_buf[0..r.payload_len]);
                if (alert.description == .close_notify) {
                    self.state = .closed;
                    return true;
                }
                return error.HandshakeFailed;
            },
            .application_data => {
                if (self.state != .connected) return error.UnexpectedMessage;
                const payload = plain_buf[0..r.payload_len];
                self.app_rx_hash.update(payload);
                self.app_rx_bytes += payload.len;

                // Transform and echo back an authenticated server response record
                var resp: [2048]u8 = undefined;
                const rlen = @min(payload.len, resp.len);
                for (0..rlen) |i| {
                    resp[i] = payload[i] ^ @as(u8, @intCast((i * 13 + 7) & 0xff));
                }
                try self.records.sendMessage(tx, .application_data, resp[0..rlen]);
                return true;
            },
            .handshake => {
                try self.records.queueHandshakeBytes(plain_buf[0..r.payload_len]);
                var msg_buf: [2048]u8 = undefined;
                while (try self.records.popHandshakeMessage(&msg_buf)) |mlen| {
                    try self.handleHandshakeMessage(msg_buf[0..mlen], tx);
                }
                return true;
            },
        }
    }

    fn handleHandshakeMessage(self: *ServerEndpoint, msg: []const u8, tx: *rec.WirePipe) TlsError!void {
        const hh = try wire.HandshakeHeader.decode(msg[0..4]);

        switch (self.state) {
            .start, .wait_ch2 => {
                if (hh.msg_type != .client_hello) return error.UnexpectedHandshakeMessage;
                const ch = try wire.ClientHello.decode(msg);
                if (ch.cipher_suite_count == 0) return error.HandshakeFailed;
                self.negotiated_cipher = ch.cipher_suites[0];

                // Verify HRR cookie on second ClientHello
                if (self.state == .wait_ch2) {
                    if (ch.cookie_len != 32 or !crypto.timing_safe.eql([32]u8, ch.cookie[0..32].*, self.expected_cookie)) {
                        return error.InvalidCookie;
                    }
                }

                // Locate X25519 key share
                var client_x25519: ?[32]u8 = null;
                for (ch.key_shares[0..ch.key_share_count]) |*entry| {
                    if (entry.group == @intFromEnum(wire.NamedGroup.x25519) and entry.key_len == 32) {
                        client_x25519 = entry.key_exchange[0..32].*;
                        break;
                    }
                }

                // If client did not send X25519 share, emit HelloRetryRequest!
                if (client_x25519 == null) {
                    if (self.state == .wait_ch2) return error.KeyExchangeFailed;
                    self.transcript.update(msg);
                    const ch1_hash = self.transcript.peekHash();
                    HmacSha256.create(&self.expected_cookie, &ch1_hash, &self.cookie_key);

                    self.transcript.replaceWithMessageHash();

                    var hrr = wire.ServerHello{
                        .random = wire.HELLO_RETRY_REQUEST_RANDOM,
                        .legacy_session_id_echo = ch.legacy_session_id,
                        .legacy_session_id_len = ch.legacy_session_id_len,
                        .cipher_suite = self.negotiated_cipher,
                        .is_hrr = true,
                        .selected_group = @intFromEnum(wire.NamedGroup.x25519),
                        .cookie_len = 32,
                    };
                    @memcpy(hrr.cookie[0..32], &self.expected_cookie);

                    var hrr_buf: [256]u8 = undefined;
                    const hrr_bytes = try hrr.encode(&hrr_buf);
                    self.transcript.update(hrr_bytes);
                    try self.records.sendMessage(tx, .handshake, hrr_bytes);
                    self.state = .wait_ch2;
                    return;
                }

                // Optional PSK verification
                var selected_psk: ?u16 = null;
                if (ch.psk_offer.present and ch.psk_dhe_ke_supported) {
                    if (self.known_ticket) |kt| {
                        if (mem.eql(u8, ch.psk_offer.identitySlice(), kt.ticket[0..kt.ticket_len])) {
                            self.key_schedule = ks.KeySchedule.init(kt.psk, true);
                            const partial_hash = self.transcript.peekHashWith(msg[0..ch.binders_offset]);
                            try ks.verifyFinished(self.key_schedule.binder_key, partial_hash, ch.psk_offer.binder);
                            selected_psk = 0;
                            self.used_psk = true;
                        }
                    }
                }
                if (!self.used_psk) {
                    self.key_schedule = ks.KeySchedule.init(null, false);
                }

                self.transcript.update(msg);
                if (self.used_psk) {
                    self.key_schedule.deriveEarlySecrets(self.transcript.peekHash());
                }

                // Generate server ephemeral X25519 key pair & compute ECDHE shared secret
                const srv_eph = X25519.KeyPair.generateDeterministic(self.drbg.nextBytes(32));
                const shared = X25519.scalarmult(srv_eph.secret_key, client_x25519.?) catch return error.KeyExchangeFailed;

                // Emit ServerHello
                var sh = wire.ServerHello{
                    .random = self.drbg.nextBytes(32),
                    .legacy_session_id_echo = ch.legacy_session_id,
                    .legacy_session_id_len = ch.legacy_session_id_len,
                    .cipher_suite = self.negotiated_cipher,
                    .is_hrr = false,
                    .selected_psk_identity = selected_psk,
                };
                sh.key_share.group = @intFromEnum(wire.NamedGroup.x25519);
                sh.key_share.key_len = 32;
                @memcpy(sh.key_share.key_exchange[0..32], &srv_eph.public_key);

                var sh_buf: [256]u8 = undefined;
                const sh_bytes = try sh.encode(&sh_buf);
                self.transcript.update(sh_bytes);
                try self.records.sendMessage(tx, .handshake, sh_bytes);

                // Advance key schedule & install handshake traffic keys
                try self.key_schedule.advanceToHandshake(shared, self.transcript.peekHash());
                self.records.write_cipher.installTrafficSecret(self.negotiated_cipher, self.key_schedule.server_hs_traffic_secret, 1);
                self.records.read_cipher.installTrafficSecret(self.negotiated_cipher, self.key_schedule.client_hs_traffic_secret, 1);

                // Emit EncryptedExtensions (encrypted under server HS traffic key!)
                var ee = wire.EncryptedExtensions{
                    .sni_ack = ch.sni_len > 0,
                    .max_fragment_code = 1,
                };
                @memcpy(ee.alpn[0..ch.alpn_len], ch.alpn[0..ch.alpn_len]);
                ee.alpn_len = ch.alpn_len;
                var ee_buf: [128]u8 = undefined;
                const ee_bytes = try ee.encode(&ee_buf);
                self.transcript.update(ee_bytes);
                try self.records.sendMessage(tx, .handshake, ee_bytes);

                // For non-PSK handshakes: optional CertificateRequest, Certificate, CertificateVerify
                if (!self.used_psk) {
                    if (self.config.require_client_auth) {
                        self.cert_req_ctx = self.drbg.nextBytes(16);
                        var cr = wire.CertificateRequest{ .context_len = 16 };
                        @memcpy(cr.context[0..16], &self.cert_req_ctx);
                        var cr_buf: [128]u8 = undefined;
                        const cr_bytes = try cr.encode(&cr_buf);
                        self.transcript.update(cr_bytes);
                        try self.records.sendMessage(tx, .handshake, cr_bytes);
                    }

                    var cm = wire.CertificateMsg{ .cert_count = 2 };
                    @memcpy(cm.certs[0][0..self.creds.leaf_len], self.creds.leaf_der[0..self.creds.leaf_len]);
                    cm.cert_lens[0] = self.creds.leaf_len;
                    @memcpy(cm.certs[1][0..self.creds.ca_len], self.creds.ca_der[0..self.creds.ca_len]);
                    cm.cert_lens[1] = self.creds.ca_len;
                    var cbuf: [1024]u8 = undefined;
                    const cbytes = try cm.encode(&cbuf);
                    self.transcript.update(cbytes);
                    try self.records.sendMessage(tx, .handshake, cbytes);

                    const cv_content = buildCertificateVerifyContent(true, self.transcript.peekHash());
                    const sig = self.creds.key_pair.sign(&cv_content, null) catch return error.KeyExchangeFailed;
                    const cv = wire.CertificateVerify{ .scheme = .ed25519, .signature = sig.toBytes() };
                    var cv_buf: [128]u8 = undefined;
                    const cv_bytes = try cv.encode(&cv_buf);
                    self.transcript.update(cv_bytes);
                    try self.records.sendMessage(tx, .handshake, cv_bytes);
                }

                // Emit Server Finished
                const sfin = wire.Finished{
                    .verify_data = ks.computeFinishedVerifyData(self.key_schedule.server_hs_traffic_secret, self.transcript.peekHash()),
                };
                var sf_buf: [64]u8 = undefined;
                const sf_bytes = try sfin.encode(&sf_buf);
                self.transcript.update(sf_bytes);
                try self.records.sendMessage(tx, .handshake, sf_bytes);

                // Advance to Master Secret and switch WRITE cipher to server application traffic secret
                try self.key_schedule.advanceToMaster(self.transcript.peekHash());
                self.records.write_cipher.installTrafficSecret(self.negotiated_cipher, self.key_schedule.server_app_traffic_secret, 2);

                self.state = if (!self.used_psk and self.config.require_client_auth) .wait_client_cert else .wait_finished;
            },
            .wait_client_cert => {
                if (hh.msg_type != .certificate) return error.UnexpectedHandshakeMessage;
                const cm = try wire.CertificateMsg.decode(msg);
                if (cm.context_len != 16 or !mem.eql(u8, cm.context[0..16], &self.cert_req_ctx)) {
                    return error.BadCertificate;
                }
                self.peer_pubkey = try self.trust.verifyCertMessage(&cm, null);
                self.transcript.update(msg);
                self.state = .wait_client_cv;
            },
            .wait_client_cv => {
                if (hh.msg_type != .certificate_verify) return error.UnexpectedHandshakeMessage;
                const cv = try wire.CertificateVerify.decode(msg);
                const signed_content = buildCertificateVerifyContent(false, self.transcript.peekHash());
                const sig = Ed25519.Signature.fromBytes(cv.signature);
                const pk = self.peer_pubkey orelse return error.BadCertificate;
                sig.verify(&signed_content, pk) catch return error.SignatureVerificationFailed;
                self.transcript.update(msg);
                self.state = .wait_finished;
            },
            .wait_finished => {
                if (hh.msg_type != .finished) return error.UnexpectedHandshakeMessage;
                const cfin = try wire.Finished.decode(msg);
                try ks.verifyFinished(self.key_schedule.client_hs_traffic_secret, self.transcript.peekHash(), cfin.verify_data);
                self.transcript.update(msg);

                // Derive Resumption Master Secret & switch READ cipher to client application traffic secret
                try self.key_schedule.finishResumptionMaster(self.transcript.peekHash());
                self.records.read_cipher.installTrafficSecret(self.negotiated_cipher, self.key_schedule.client_app_traffic_secret, 2);
                self.state = .connected;

                // Issue a post-handshake NewSessionTicket (RFC 8446 Section 4.6.1)
                var nst = wire.NewSessionTicket{
                    .ticket_lifetime = 3600,
                    .ticket_age_add = self.drbg.nextU32(),
                    .nonce_len = 8,
                    .ticket_len = 48,
                    .max_early_data_size = 16384,
                };
                self.drbg.fill(nst.nonce[0..8]);
                self.drbg.fill(nst.ticket[0..48]);

                var nst_buf: [256]u8 = undefined;
                const nst_bytes = try nst.encode(&nst_buf);
                try self.records.sendMessage(tx, .handshake, nst_bytes);

                self.issued_ticket = .{
                    .valid = true,
                    .cipher_suite = self.negotiated_cipher,
                    .ticket = nst.ticket,
                    .ticket_len = nst.ticket_len,
                    .nonce = nst.nonce,
                    .nonce_len = nst.nonce_len,
                    .age_add = nst.ticket_age_add,
                    .lifetime = nst.ticket_lifetime,
                    .psk = self.key_schedule.deriveResumptionPsk(nst.nonce[0..nst.nonce_len]),
                };
            },
            .connected => {
                switch (hh.msg_type) {
                    .key_update => {
                        const ku = try wire.KeyUpdate.decode(msg);
                        const next_c = self.key_schedule.rotateClientAppSecret();
                        self.records.read_cipher.rotateSecret(next_c);
                        self.key_updates_done += 1;

                        if (ku.request_update == .update_requested) {
                            var ku_buf: [16]u8 = undefined;
                            const reply = wire.KeyUpdate{ .request_update = .update_not_requested };
                            const rbytes = try reply.encode(&ku_buf);
                            try self.records.sendMessage(tx, .handshake, rbytes);
                            const next_s = self.key_schedule.rotateServerAppSecret();
                            self.records.write_cipher.rotateSecret(next_s);
                            self.key_updates_done += 1;
                        }
                    },
                    else => return error.UnexpectedHandshakeMessage,
                }
            },
            else => return error.UnexpectedHandshakeMessage,
        }
    }

    pub fn sendCloseNotify(self: *ServerEndpoint, tx: *rec.WirePipe) TlsError!void {
        const alert = (wire.Alert{ .level = .warning, .description = .close_notify }).encode();
        try self.records.sendMessage(tx, .alert, &alert);
    }
};

pub const SessionResult = struct {
    transcript_hash: [32]u8,
    exporter_secret: [32]u8,
    key_ring_digest: [32]u8,
    app_echo_digest: [32]u8,
    issued_ticket: ResumptionTicket,
    client_records_tx: u64,
    server_records_tx: u64,
    total_wire_bytes: u64,
    key_updates: u32,
};

fn pumpUntilIdle(
    client: *ClientEndpoint,
    server: *ServerEndpoint,
    c2s: *rec.WirePipe,
    s2c: *rec.WirePipe,
) TlsError!void {
    var guard: usize = 0;
    while (guard < 4096) : (guard += 1) {
        var progressed = false;
        if (try server.poll(c2s, s2c)) progressed = true;
        if (try client.poll(s2c, c2s)) progressed = true;
        if (!progressed) return;
    }
    return error.Deadlock;
}

/// Run a complete bidirectional TLS 1.3 session: handshake -> ticket -> app data -> KeyUpdate -> close_notify.
pub fn runFullSession(
    alloc: std.mem.Allocator,
    config: SessionConfig,
    trust: *const TrustStore,
    server_creds: *const EndpointCredentials,
    client_creds: *const EndpointCredentials,
    session_seed: []const u8,
    app_messages: []const []const u8,
) TlsError!SessionResult {
    const c2s_buf = alloc.alloc(u8, 32768) catch return error.BufferTooSmall;
    defer alloc.free(c2s_buf);
    const s2c_buf = alloc.alloc(u8, 32768) catch return error.BufferTooSmall;
    defer alloc.free(s2c_buf);

    var c2s = rec.WirePipe.init(c2s_buf);
    var s2c = rec.WirePipe.init(s2c_buf);

    var c_seed: [64]u8 = undefined;
    var s_seed: [64]u8 = undefined;
    @memcpy(c_seed[0..@min(session_seed.len, 56)], session_seed[0..@min(session_seed.len, 56)]);
    @memcpy(s_seed[0..@min(session_seed.len, 56)], session_seed[0..@min(session_seed.len, 56)]);
    const sl = @min(session_seed.len, 56);
    @memcpy(c_seed[sl..][0..8], ":client!");
    @memcpy(s_seed[sl..][0..8], ":server!");

    var client = ClientEndpoint.init(config, trust, client_creds, c_seed[0 .. sl + 8]);
    var server = ServerEndpoint.init(config, trust, server_creds, s_seed[0 .. sl + 8]);

    // 1. Complete TLS 1.3 handshake + NewSessionTicket delivery
    try client.startHandshake(&c2s);
    try pumpUntilIdle(&client, &server, &c2s, &s2c);

    if (client.state != .connected or server.state != .connected) return error.HandshakeFailed;

    // Verify both sides derived identical transcript hashes, exporter secrets, and resumption PSKs!
    const c_th = client.transcript.peekHash();
    const s_th = server.transcript.peekHash();
    if (!mem.eql(u8, &c_th, &s_th)) return error.HandshakeFailed;

    var c_exp: [32]u8 = undefined;
    var s_exp: [32]u8 = undefined;
    client.key_schedule.exportKeyingMaterial("EXPORTER-glorp-channel-binding", config.sni, &c_exp);
    server.key_schedule.exportKeyingMaterial("EXPORTER-glorp-channel-binding", config.sni, &s_exp);
    if (!mem.eql(u8, &c_exp, &s_exp)) return error.HandshakeFailed;

    if (!client.received_ticket.valid or !mem.eql(u8, &client.received_ticket.psk, &server.issued_ticket.psk)) {
        return error.HandshakeFailed;
    }

    // 2. Exchange application data with periodic bidirectional KeyUpdate rotations
    const mid = app_messages.len / 2;
    for (app_messages, 0..) |payload, idx| {
        try client.sendAppData(&c2s, payload);
        try pumpUntilIdle(&client, &server, &c2s, &s2c);

        if (idx == mid and config.key_updates > 0) {
            var ku_i: u32 = 0;
            while (ku_i < config.key_updates) : (ku_i += 1) {
                try client.initiateKeyUpdate(&c2s, true);
                try pumpUntilIdle(&client, &server, &c2s, &s2c);
            }
        }
    }

    // 3. Clean TLS 1.3 close_notify shutdown in both directions
    try client.sendCloseNotify(&c2s);
    try server.sendCloseNotify(&s2c);
    try pumpUntilIdle(&client, &server, &c2s, &s2c);
    if (client.state != .closed or server.state != .closed) return error.HandshakeFailed;

    var echo_digest: [32]u8 = undefined;
    client.app_rx_hash.final(&echo_digest);

    return .{
        .transcript_hash = c_th,
        .exporter_secret = c_exp,
        .key_ring_digest = client.key_schedule.ringDigest(),
        .app_echo_digest = echo_digest,
        .issued_ticket = client.received_ticket,
        .client_records_tx = client.records.write_cipher.records_processed,
        .server_records_tx = server.records.write_cipher.records_processed,
        .total_wire_bytes = c2s.total_written + s2c.total_written,
        .key_updates = client.key_updates_done,
    };
}

/// Negative security test suite verifying tamper/forgery rejection across all layers.
pub fn runNegativeSecurityTests(
    trust: *const TrustStore,
    server_creds: *const EndpointCredentials,
) TlsError!u32 {
    var passed_mask: u32 = 0;

    // Test 1: AEAD ciphertext bit-flip MUST fail with error.BadRecordMac across all 3 cipher suites
    const suites = [_]wire.CipherSuite{
        .tls_aes_128_gcm_sha256,
        .tls_aes_256_gcm_sha256,
        .tls_chacha20_poly1305_sha256,
    };
    const test_secret: [32]u8 = .{
        0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x88,
        0x99, 0xaa, 0xbb, 0xcc, 0xdd, 0xee, 0xff, 0x10,
        0x21, 0x32, 0x43, 0x54, 0x65, 0x76, 0x87, 0x98,
        0xa9, 0xba, 0xcb, 0xdc, 0xed, 0xfe, 0x0f, 0x1e,
    };
    for (suites, 0..) |cs, idx| {
        var tx_st = rec.CipherState{};
        var rx_st = rec.CipherState{};
        tx_st.installTrafficSecret(cs, test_secret, 2);
        rx_st.installTrafficSecret(cs, test_secret, 2);

        var ct_buf: [512]u8 = undefined;
        const sealed = try tx_st.seal(.application_data, "RFC 8446 AEAD integrity check payload", 8, &ct_buf);
        // Flip one bit inside encrypted ciphertext
        ct_buf[12] ^= 0x04;
        const hdr = try wire.RecordHeader.decode(sealed[0..5]);
        var out_plain: [512]u8 = undefined;
        if (rx_st.open(hdr, sealed[5..], &out_plain)) |_| {
            return error.NegativeTestFailed;
        } else |err| {
            if (err != error.BadRecordMac) return error.NegativeTestFailed;
            passed_mask |= (@as(u32, 1) << @intCast(idx));
        }
    }

    // Test 2: Sequence-number desynchronization MUST fail with error.BadRecordMac
    {
        var tx_st = rec.CipherState{};
        var rx_st = rec.CipherState{};
        tx_st.installTrafficSecret(.tls_aes_128_gcm_sha256, test_secret, 2);
        rx_st.installTrafficSecret(.tls_aes_128_gcm_sha256, test_secret, 2);
        rx_st.seq_num = 1; // Out of sync!
        var ct_buf: [256]u8 = undefined;
        const sealed = try tx_st.seal(.application_data, "seq sync check", 0, &ct_buf);
        const hdr = try wire.RecordHeader.decode(sealed[0..5]);
        var out_plain: [256]u8 = undefined;
        if (rx_st.open(hdr, sealed[5..], &out_plain)) |_| {
            return error.NegativeTestFailed;
        } else |err| {
            if (err != error.BadRecordMac) return error.NegativeTestFailed;
            passed_mask |= (1 << 3);
        }
    }

    // Test 3: Forged Finished verify_data MUST fail with error.DecryptError
    {
        const fake_th: [32]u8 = @splat(0x5a);
        var valid_fin = ks.computeFinishedVerifyData(test_secret, fake_th);
        valid_fin[17] ^= 0x80;
        if (ks.verifyFinished(test_secret, fake_th, valid_fin)) |_| {
            return error.NegativeTestFailed;
        } else |err| {
            if (err != error.DecryptError) return error.NegativeTestFailed;
            passed_mask |= (1 << 4);
        }
    }

    // Test 4: Tampered Ed25519 CertificateVerify MUST fail signature verification
    {
        const th: [32]u8 = @splat(0xa3);
        const content = buildCertificateVerifyContent(true, th);
        const sig = server_creds.key_pair.sign(&content, null) catch return error.NegativeTestFailed;
        var bad_sig_bytes = sig.toBytes();
        bad_sig_bytes[31] ^= 0x01;
        const bad_sig = Ed25519.Signature.fromBytes(bad_sig_bytes);
        if (bad_sig.verify(&content, server_creds.key_pair.public_key)) |_| {
            return error.NegativeTestFailed;
        } else |_| {
            passed_mask |= (1 << 5);
        }
    }

    // Test 5: Hostname mismatch in server certificate MUST fail with error.HostnameMismatch
    {
        var cm = wire.CertificateMsg{ .cert_count = 1 };
        @memcpy(cm.certs[0][0..server_creds.leaf_len], server_creds.leaf_der[0..server_creds.leaf_len]);
        cm.cert_lens[0] = server_creds.leaf_len;
        if (trust.verifyCertMessage(&cm, "evil.attacker.invalid")) |_| {
            return error.NegativeTestFailed;
        } else |err| {
            if (err != error.HostnameMismatch) return error.NegativeTestFailed;
            passed_mask |= (1 << 6);
        }
    }

    if (passed_mask != 0x7f) return error.NegativeTestFailed;
    return passed_mask;
}
