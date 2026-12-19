const std = @import("std");
const crypto = std.crypto;
const Blake2s256 = crypto.hash.blake2.Blake2s256;
const Blake2s128 = crypto.hash.blake2.Blake2s128;
const HmacBlake2s = crypto.auth.hmac.Hmac(Blake2s256);
const ChaChaPoly = crypto.aead.chacha_poly.ChaCha20Poly1305;
const XChaChaPoly = crypto.aead.chacha_poly.XChaCha20Poly1305;
const X25519 = crypto.dh.X25519;

const CONSTRUCTION = "Noise_IKpsk2_25519_ChaChaPoly_BLAKE2s";
const IDENTIFIER = "WireGuard v1 zx2c4 Jason@zx2c4.com";
const LABEL_MAC1 = "mac1----";
const LABEL_COOKIE = "cookie--";

pub const MSG_INITIATION: u8 = 1;
pub const MSG_RESPONSE: u8 = 2;
pub const MSG_COOKIE_REPLY: u8 = 3;
pub const MSG_TRANSPORT: u8 = 4;

pub const INITIATION_LEN: usize = 148;
pub const RESPONSE_LEN: usize = 92;
pub const COOKIE_REPLY_LEN: usize = 64;

pub const NoiseError = error{
    InvalidLength,
    InvalidMessageType,
    BadMac1,
    BadMac2,
    DecryptFailed,
    DhFailed,
};

fn hashConcat(dst: *[32]u8, a: []const u8, b: []const u8) void {
    var h = Blake2s256.init(.{});
    h.update(a);
    h.update(b);
    h.final(dst);
}

fn kdf1(ck: *[32]u8, input: []const u8) [32]u8 {
    var prk: [32]u8 = undefined;
    HmacBlake2s.create(&prk, input, ck);
    var out1: [32]u8 = undefined;
    var h = HmacBlake2s.init(&prk);
    h.update(&.{0x01});
    h.final(&out1);
    return out1;
}

fn kdf2(ck: *[32]u8, input: []const u8) struct { c: [32]u8, t: [32]u8 } {
    var prk: [32]u8 = undefined;
    HmacBlake2s.create(&prk, input, ck);
    var out1: [32]u8 = undefined;
    var h1 = HmacBlake2s.init(&prk);
    h1.update(&.{0x01});
    h1.final(&out1);

    var out2: [32]u8 = undefined;
    var h2 = HmacBlake2s.init(&prk);
    h2.update(&out1);
    h2.update(&.{0x02});
    h2.final(&out2);
    return .{ .c = out1, .t = out2 };
}

fn kdf3(ck: *[32]u8, input: []const u8) struct { c: [32]u8, t1: [32]u8, t2: [32]u8 } {
    var prk: [32]u8 = undefined;
    HmacBlake2s.create(&prk, input, ck);
    var out1: [32]u8 = undefined;
    var h1 = HmacBlake2s.init(&prk);
    h1.update(&.{0x01});
    h1.final(&out1);

    var out2: [32]u8 = undefined;
    var h2 = HmacBlake2s.init(&prk);
    h2.update(&out1);
    h2.update(&.{0x02});
    h2.final(&out2);

    var out3: [32]u8 = undefined;
    var h3 = HmacBlake2s.init(&prk);
    h3.update(&out2);
    h3.update(&.{0x03});
    h3.final(&out3);
    return .{ .c = out1, .t1 = out2, .t2 = out3 };
}

pub fn computeMacKey(label: []const u8, pubkey: *const [32]u8) [32]u8 {
    var key: [32]u8 = undefined;
    hashConcat(&key, label, pubkey);
    return key;
}

pub fn computeMac128(key: []const u8, msg_prefix: []const u8) [16]u8 {
    var tag: [16]u8 = undefined;
    Blake2s128.hash(msg_prefix, &tag, .{ .key = key });
    return tag;
}

pub fn simdEq16(a: *const [16]u8, b: *const [16]u8) bool {
    const va: @Vector(16, u8) = @bitCast(a.*);
    const vb: @Vector(16, u8) = @bitCast(b.*);
    return @reduce(.And, va == vb);
}

fn makeWgNonce(counter: u64) [12]u8 {
    var nonce: [12]u8 = @splat(0);
    std.mem.writeInt(u64, nonce[4..12], counter, .little);
    return nonce;
}

pub const HandshakeState = struct {
    ck: [32]u8,
    h: [32]u8,
    ephem_priv: [32]u8,
    ephem_pub: [32]u8,
};

fn initChainingHash(responder_static_pub: *const [32]u8) struct { ck: [32]u8, h: [32]u8 } {
    var ck: [32]u8 = undefined;
    Blake2s256.hash(CONSTRUCTION, &ck, .{});
    var h: [32]u8 = undefined;
    hashConcat(&h, &ck, IDENTIFIER);
    hashConcat(&h, &h, responder_static_pub);
    return .{ .ck = ck, .h = h };
}

pub fn createInitiation(
    sender_index: u32,
    initiator_static_priv: *const [32]u8,
    initiator_static_pub: *const [32]u8,
    responder_static_pub: *const [32]u8,
    ephem_priv: *const [32]u8,
    tai64n: *const [12]u8,
    cookie: ?*const [16]u8,
    out: *[INITIATION_LEN]u8,
) !HandshakeState {
    const init = initChainingHash(responder_static_pub);
    var ck = init.ck;
    var h = init.h;

    const ephem_pub = X25519.recoverPublicKey(ephem_priv.*);

    out[0] = MSG_INITIATION;
    out[1] = 0;
    out[2] = 0;
    out[3] = 0;
    std.mem.writeInt(u32, out[4..8], sender_index, .little);
    @memcpy(out[8..40], &ephem_pub);

    hashConcat(&h, &h, &ephem_pub);
    ck = kdf1(&ck, &ephem_pub);

    const dh_es = X25519.scalarmult(ephem_priv.*, responder_static_pub.*) catch return NoiseError.DhFailed;
    const k1 = kdf2(&ck, &dh_es);
    ck = k1.c;

    const zero_nonce: [12]u8 = @splat(0);
    var enc_static: [32]u8 = undefined;
    var static_tag: [16]u8 = undefined;
    ChaChaPoly.encrypt(&enc_static, &static_tag, initiator_static_pub, &h, zero_nonce, k1.t);
    @memcpy(out[40..72], &enc_static);
    @memcpy(out[72..88], &static_tag);
    hashConcat(&h, &h, out[40..88]);

    const dh_ss = X25519.scalarmult(initiator_static_priv.*, responder_static_pub.*) catch return NoiseError.DhFailed;
    const k2 = kdf2(&ck, &dh_ss);
    ck = k2.c;

    var enc_ts: [12]u8 = undefined;
    var ts_tag: [16]u8 = undefined;
    ChaChaPoly.encrypt(&enc_ts, &ts_tag, tai64n, &h, zero_nonce, k2.t);
    @memcpy(out[88..100], &enc_ts);
    @memcpy(out[100..116], &ts_tag);
    hashConcat(&h, &h, out[88..116]);

    const mac1_key = computeMacKey(LABEL_MAC1, responder_static_pub);
    const mac1 = computeMac128(&mac1_key, out[0..116]);
    @memcpy(out[116..132], &mac1);

    if (cookie) |c| {
        const mac2 = computeMac128(c, out[0..132]);
        @memcpy(out[132..148], &mac2);
    } else {
        @memset(out[132..148], 0);
    }

    return HandshakeState{
        .ck = ck,
        .h = h,
        .ephem_priv = ephem_priv.*,
        .ephem_pub = ephem_pub,
    };
}

pub const DecodedInitiation = struct {
    sender_index: u32,
    initiator_static_pub: [32]u8,
    tai64n: [12]u8,
    mac1: [16]u8,
    state: HandshakeState,
};

pub fn processInitiation(
    msg: *const [INITIATION_LEN]u8,
    responder_static_priv: *const [32]u8,
    responder_static_pub: *const [32]u8,
) !DecodedInitiation {
    if (msg[0] != MSG_INITIATION) return NoiseError.InvalidMessageType;

    const mac1_key = computeMacKey(LABEL_MAC1, responder_static_pub);
    const expected_mac1 = computeMac128(&mac1_key, msg[0..116]);
    if (!simdEq16(&expected_mac1, msg[116..132])) return NoiseError.BadMac1;

    const init = initChainingHash(responder_static_pub);
    var ck = init.ck;
    var h = init.h;

    const sender_index = std.mem.readInt(u32, msg[4..8], .little);
    var remote_ephem: [32]u8 = undefined;
    @memcpy(&remote_ephem, msg[8..40]);
    hashConcat(&h, &h, &remote_ephem);
    ck = kdf1(&ck, &remote_ephem);

    const dh_es = X25519.scalarmult(responder_static_priv.*, remote_ephem) catch return NoiseError.DhFailed;
    const k1 = kdf2(&ck, &dh_es);
    ck = k1.c;

    const zero_nonce: [12]u8 = @splat(0);
    var init_static: [32]u8 = undefined;
    ChaChaPoly.decrypt(&init_static, msg[40..72], msg[72..88].*, &h, zero_nonce, k1.t) catch return NoiseError.DecryptFailed;
    hashConcat(&h, &h, msg[40..88]);

    const dh_ss = X25519.scalarmult(responder_static_priv.*, init_static) catch return NoiseError.DhFailed;
    const k2 = kdf2(&ck, &dh_ss);
    ck = k2.c;

    var tai64n: [12]u8 = undefined;
    ChaChaPoly.decrypt(&tai64n, msg[88..100], msg[100..116].*, &h, zero_nonce, k2.t) catch return NoiseError.DecryptFailed;
    hashConcat(&h, &h, msg[88..116]);

    return DecodedInitiation{
        .sender_index = sender_index,
        .initiator_static_pub = init_static,
        .tai64n = tai64n,
        .mac1 = msg[116..132].*,
        .state = .{
            .ck = ck,
            .h = h,
            .ephem_priv = @splat(0),
            .ephem_pub = remote_ephem,
        },
    };
}

pub const TransportKeys = struct {
    send_key: [32]u8,
    recv_key: [32]u8,
};

pub fn createResponse(
    sender_index: u32,
    receiver_index: u32,
    resp_ephem_priv: *const [32]u8,
    init_state: *const HandshakeState,
    initiator_static_pub: *const [32]u8,
    psk: *const [32]u8,
    out: *[RESPONSE_LEN]u8,
) !TransportKeys {
    const resp_ephem_pub = X25519.recoverPublicKey(resp_ephem_priv.*);
    var ck = init_state.ck;
    var h = init_state.h;

    out[0] = MSG_RESPONSE;
    out[1] = 0;
    out[2] = 0;
    out[3] = 0;
    std.mem.writeInt(u32, out[4..8], sender_index, .little);
    std.mem.writeInt(u32, out[8..12], receiver_index, .little);
    @memcpy(out[12..44], &resp_ephem_pub);

    hashConcat(&h, &h, &resp_ephem_pub);
    ck = kdf1(&ck, &resp_ephem_pub);

    const dh_ee = X25519.scalarmult(resp_ephem_priv.*, init_state.ephem_pub) catch return NoiseError.DhFailed;
    ck = kdf1(&ck, &dh_ee);

    const dh_se = X25519.scalarmult(resp_ephem_priv.*, initiator_static_pub.*) catch return NoiseError.DhFailed;
    ck = kdf1(&ck, &dh_se);

    const k3 = kdf3(&ck, psk);
    ck = k3.c;
    hashConcat(&h, &h, &k3.t1);

    const zero_nonce: [12]u8 = @splat(0);
    var empty_ct: [0]u8 = .{};
    var tag: [16]u8 = undefined;
    ChaChaPoly.encrypt(&empty_ct, &tag, &.{}, &h, zero_nonce, k3.t2);
    @memcpy(out[44..60], &tag);

    const mac1_key = computeMacKey(LABEL_MAC1, initiator_static_pub);
    const mac1 = computeMac128(&mac1_key, out[0..60]);
    @memcpy(out[60..76], &mac1);
    @memset(out[76..92], 0);

    const keys = kdf2(&ck, &.{});
    return TransportKeys{
        .recv_key = keys.c,
        .send_key = keys.t,
    };
}

pub fn processResponse(
    msg: *const [RESPONSE_LEN]u8,
    init_state: *const HandshakeState,
    initiator_static_priv: *const [32]u8,
    initiator_static_pub: *const [32]u8,
    psk: *const [32]u8,
) !TransportKeys {
    if (msg[0] != MSG_RESPONSE) return NoiseError.InvalidMessageType;
    const mac1_key = computeMacKey(LABEL_MAC1, initiator_static_pub);
    const expected_mac1 = computeMac128(&mac1_key, msg[0..60]);
    if (!simdEq16(&expected_mac1, msg[60..76])) return NoiseError.BadMac1;

    var ck = init_state.ck;
    var h = init_state.h;
    const resp_ephem_pub = msg[12..44].*;
    hashConcat(&h, &h, &resp_ephem_pub);
    ck = kdf1(&ck, &resp_ephem_pub);

    const dh_ee = X25519.scalarmult(init_state.ephem_priv, resp_ephem_pub) catch return NoiseError.DhFailed;
    ck = kdf1(&ck, &dh_ee);

    const dh_se = X25519.scalarmult(initiator_static_priv.*, resp_ephem_pub) catch return NoiseError.DhFailed;
    ck = kdf1(&ck, &dh_se);

    const k3 = kdf3(&ck, psk);
    ck = k3.c;
    hashConcat(&h, &h, &k3.t1);

    const zero_nonce: [12]u8 = @splat(0);
    var empty_pt: [0]u8 = .{};
    ChaChaPoly.decrypt(&empty_pt, &.{}, msg[44..60].*, &h, zero_nonce, k3.t2) catch return NoiseError.DecryptFailed;

    const keys = kdf2(&ck, &.{});
    return TransportKeys{
        .send_key = keys.c,
        .recv_key = keys.t,
    };
}

pub fn createCookieReply(
    receiver_index: u32,
    nonce24: *const [24]u8,
    cookie16: *const [16]u8,
    mac1_ad: *const [16]u8,
    peer_static_pub: *const [32]u8,
    out: *[COOKIE_REPLY_LEN]u8,
) void {
    out[0] = MSG_COOKIE_REPLY;
    out[1] = 0;
    out[2] = 0;
    out[3] = 0;
    std.mem.writeInt(u32, out[4..8], receiver_index, .little);
    @memcpy(out[8..32], nonce24);
    const cookie_key = computeMacKey(LABEL_COOKIE, peer_static_pub);
    var ct: [16]u8 = undefined;
    var tag: [16]u8 = undefined;
    XChaChaPoly.encrypt(&ct, &tag, cookie16, mac1_ad, nonce24.*, cookie_key);
    @memcpy(out[32..48], &ct);
    @memcpy(out[48..64], &tag);
}

pub fn decryptCookieReply(
    msg: *const [COOKIE_REPLY_LEN]u8,
    mac1_ad: *const [16]u8,
    own_static_pub: *const [32]u8,
    out_cookie: *[16]u8,
) !u32 {
    if (msg[0] != MSG_COOKIE_REPLY) return NoiseError.InvalidMessageType;
    const recv_idx = std.mem.readInt(u32, msg[4..8], .little);
    const cookie_key = computeMacKey(LABEL_COOKIE, own_static_pub);
    XChaChaPoly.decrypt(out_cookie, msg[32..48], msg[48..64].*, mac1_ad, msg[8..32].*, cookie_key) catch return NoiseError.DecryptFailed;
    return recv_idx;
}

pub fn sealTransportPacket(
    receiver_index: u32,
    counter: u64,
    plaintext: []const u8,
    send_key: *const [32]u8,
    out: []u8,
) usize {
    out[0] = MSG_TRANSPORT;
    out[1] = 0;
    out[2] = 0;
    out[3] = 0;
    std.mem.writeInt(u32, out[4..8], receiver_index, .little);
    std.mem.writeInt(u64, out[8..16], counter, .little);
    const nonce = makeWgNonce(counter);
    const ct_slice = out[16 .. 16 + plaintext.len];
    var tag: [16]u8 = undefined;
    ChaChaPoly.encrypt(ct_slice, &tag, plaintext, &.{}, nonce, send_key.*);
    @memcpy(out[16 + plaintext.len .. 32 + plaintext.len], &tag);
    return 32 + plaintext.len;
}

pub fn openTransportPacket(
    pkt: []const u8,
    recv_key: *const [32]u8,
    out_plain: []u8,
) !struct { receiver_index: u32, counter: u64, plain_len: usize } {
    if (pkt.len < 32) return NoiseError.InvalidLength;
    if (pkt[0] != MSG_TRANSPORT) return NoiseError.InvalidMessageType;
    const receiver_index = std.mem.readInt(u32, pkt[4..8], .little);
    const counter = std.mem.readInt(u64, pkt[8..16], .little);
    const ct_len = pkt.len - 32;
    const nonce = makeWgNonce(counter);
    const tag = pkt[16 + ct_len .. 32 + ct_len][0..16].*;
    ChaChaPoly.decrypt(out_plain[0..ct_len], pkt[16 .. 16 + ct_len], tag, &.{}, nonce, recv_key.*) catch return NoiseError.DecryptFailed;
    return .{ .receiver_index = receiver_index, .counter = counter, .plain_len = ct_len };
}
