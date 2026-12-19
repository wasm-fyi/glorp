const std = @import("std");
const Md5 = std.crypto.hash.Md5;

extern "env" fn radius_guard_validate_frame(ptr: u64, buf_len: i32) i32;

const CODE_ACCESS_REQUEST: u8 = 1;
const CODE_ACCESS_ACCEPT: u8 = 2;

const ATTR_USER_NAME: u8 = 1;
const ATTR_USER_PASSWORD: u8 = 2;
const ATTR_NAS_IP_ADDRESS: u8 = 4;
const ATTR_NAS_PORT: u8 = 5;
const ATTR_SERVICE_TYPE: u8 = 6;
const ATTR_FRAMED_PROTOCOL: u8 = 7;
const ATTR_FRAMED_IP_ADDRESS: u8 = 8;
const ATTR_REPLY_MESSAGE: u8 = 18;
const ATTR_VENDOR_SPECIFIC: u8 = 26;
const ATTR_SESSION_TIMEOUT: u8 = 27;
const ATTR_CALLED_STATION_ID: u8 = 30;
const ATTR_CALLING_STATION_ID: u8 = 31;

const VENDOR_CISCO: u32 = 9;
const VENDOR_MICROSOFT: u32 = 311;
const VENDOR_JUNIPER: u32 = 2636;

fn fnvMix(h: u64, v: u64) u64 {
    return (h ^ v) *% 1099511628211;
}

fn fnvBytes(h0: u64, data: []const u8) u64 {
    var h = h0;
    for (data) |b| h = (h ^ b) *% 1099511628211;
    return h;
}

const PacketBuilder = struct {
    buf: []u8,
    pos: usize,

    fn init(buf: []u8, code: u8, id: u8, auth: [16]u8) PacketBuilder {
        buf[0] = code;
        buf[1] = id;
        buf[2] = 0;
        buf[3] = 20;
        @memcpy(buf[4..20], &auth);
        return .{ .buf = buf, .pos = 20 };
    }

    fn putAttr(self: *PacketBuilder, ty: u8, val: []const u8) bool {
        if (val.len > 253 or self.pos + 2 + val.len > self.buf.len) return false;
        self.buf[self.pos] = ty;
        self.buf[self.pos + 1] = @intCast(2 + val.len);
        @memcpy(self.buf[self.pos + 2 .. self.pos + 2 + val.len], val);
        self.pos += 2 + val.len;
        return true;
    }

    fn putU32Attr(self: *PacketBuilder, ty: u8, v: u32) bool {
        var b: [4]u8 = undefined;
        std.mem.writeInt(u32, &b, v, .big);
        return self.putAttr(ty, &b);
    }

    fn putVsa(self: *PacketBuilder, vendor_id: u32, sub_ty: u8, sub_val: []const u8) bool {
        if (sub_val.len > 247) return false;
        var tmp: [253]u8 = undefined;
        std.mem.writeInt(u32, tmp[0..4], vendor_id, .big);
        tmp[4] = sub_ty;
        tmp[5] = @intCast(2 + sub_val.len);
        @memcpy(tmp[6 .. 6 + sub_val.len], sub_val);
        return self.putAttr(ATTR_VENDOR_SPECIFIC, tmp[0 .. 6 + sub_val.len]);
    }

    fn finish(self: *PacketBuilder) []u8 {
        std.mem.writeInt(u16, self.buf[2..4], @intCast(self.pos), .big);
        return self.buf[0..self.pos];
    }
};

/// RFC 2865 Section 5.2 User-Password obfuscation (both encrypt & decrypt)
fn encryptUserPassword(secret: []const u8, req_auth: *const [16]u8, plain: []const u8, out: []u8) usize {
    const padded_len = ((plain.len + 15) / 16) * 16;
    const len = if (padded_len == 0) 16 else padded_len;
    @memset(out[0..len], 0);
    @memcpy(out[0..plain.len], plain);

    var prev: [16]u8 = req_auth.*;
    var off: usize = 0;
    while (off < len) : (off += 16) {
        var h = Md5.init(.{});
        h.update(secret);
        h.update(&prev);
        var pad: [16]u8 = undefined;
        h.final(&pad);
        for (0..16) |k| {
            out[off + k] ^= pad[k];
        }
        @memcpy(&prev, out[off .. off + 16]);
    }
    return len;
}

fn decryptUserPassword(secret: []const u8, req_auth: *const [16]u8, cipher: []const u8, out: []u8) usize {
    var prev: [16]u8 = req_auth.*;
    var off: usize = 0;
    while (off + 16 <= cipher.len) : (off += 16) {
        var h = Md5.init(.{});
        h.update(secret);
        h.update(&prev);
        var pad: [16]u8 = undefined;
        h.final(&pad);
        for (0..16) |k| {
            out[off + k] = cipher[off + k] ^ pad[k];
        }
        @memcpy(&prev, cipher[off .. off + 16]);
    }
    var real_len = cipher.len;
    while (real_len > 0 and out[real_len - 1] == 0) : (real_len -= 1) {}
    return real_len;
}

fn computeResponseAuth(pkt: []const u8, req_auth: *const [16]u8, secret: []const u8, out_auth: *[16]u8) void {
    var h = Md5.init(.{});
    h.update(pkt[0..4]);
    h.update(req_auth);
    h.update(pkt[20..]);
    h.update(secret);
    h.final(out_auth);
}

export fn benchmark() u64 {
    const secret = "radius-shared-secret-rfc2865";
    var acc: u64 = 14695981039346656037;

    var req_buf: [2048]u8 = undefined;
    var resp_buf: [2048]u8 = undefined;

    for (0..24) |round| {
        const rid: u8 = @intCast((round * 7 + 13) & 0xFF);
        var req_auth: [16]u8 = undefined;
        for (0..16) |k| {
            req_auth[k] = @intCast(((round * 31 + k * 17 + 5) ^ (k * 53)) & 0xFF);
        }

        // 1. Build Access-Request
        var pb = PacketBuilder.init(&req_buf, CODE_ACCESS_REQUEST, rid, req_auth);
        _ = pb.putAttr(ATTR_USER_NAME, "alice@corp.example.net");

        const plain_pw = "hunter2-long-password-token-32b!";
        var enc_pw: [48]u8 = undefined;
        const enc_len = encryptUserPassword(secret, &req_auth, plain_pw, &enc_pw);
        _ = pb.putAttr(ATTR_USER_PASSWORD, enc_pw[0..enc_len]);
        _ = pb.putU32Attr(ATTR_NAS_IP_ADDRESS, 0x0A010200 | @as(u32, @intCast(round)));
        _ = pb.putU32Attr(ATTR_NAS_PORT, 1000 + @as(u32, @intCast(round)));
        _ = pb.putU32Attr(ATTR_SERVICE_TYPE, 2); // Framed
        _ = pb.putAttr(ATTR_CALLED_STATION_ID, "00-11-22-33-44-55:corp-wifi");
        _ = pb.putAttr(ATTR_CALLING_STATION_ID, "AA-BB-CC-DD-EE-FF");
        _ = pb.putVsa(VENDOR_CISCO, 1, "shell:priv-lvl=15");
        _ = pb.putVsa(VENDOR_JUNIPER, 10, "routing-instance=prod-vrf");

        const req_pkt = pb.finish();
        const req_avps = radius_guard_validate_frame(@intFromPtr(req_pkt.ptr), @intCast(req_pkt.len));
        if (req_avps <= 0) return 0xDEAD0001;
        acc = fnvMix(acc, @intCast(req_avps));

        // 2. Decode Access-Request & decrypt User-Password
        var pos: usize = 20;
        var decoded_ok = false;
        while (pos + 2 <= req_pkt.len) {
            const atype = req_pkt[pos];
            const alen = req_pkt[pos + 1];
            const aval = req_pkt[pos + 2 .. pos + alen];
            if (atype == ATTR_USER_PASSWORD) {
                var dec_pw: [48]u8 = undefined;
                const dlen = decryptUserPassword(secret, &req_auth, aval, &dec_pw);
                if (!std.mem.eql(u8, dec_pw[0..dlen], plain_pw)) return 0xDEAD0002;
                decoded_ok = true;
            }
            acc = fnvMix(acc, (@as(u64, atype) << 8) | alen);
            acc = fnvBytes(acc, aval);
            pos += alen;
        }
        if (!decoded_ok) return 0xDEAD0003;

        // 3. Build Access-Accept with Response Authenticator & VSAs
        var rpb = PacketBuilder.init(&resp_buf, CODE_ACCESS_ACCEPT, rid, req_auth);
        _ = rpb.putU32Attr(ATTR_SERVICE_TYPE, 2);
        _ = rpb.putU32Attr(ATTR_FRAMED_PROTOCOL, 1);
        _ = rpb.putU32Attr(ATTR_FRAMED_IP_ADDRESS, 0xC0A86400 | @as(u32, @intCast(round + 10)));
        _ = rpb.putU32Attr(ATTR_SESSION_TIMEOUT, 3600 + @as(u32, @intCast(round * 60)));
        _ = rpb.putAttr(ATTR_REPLY_MESSAGE, "Welcome to Glorp RADIUS Gateway");
        _ = rpb.putVsa(VENDOR_MICROSOFT, 26, "MS-MPPE-Recv-Key-Material-32bytes");
        _ = rpb.putVsa(VENDOR_CISCO, 252, "avpair=ip:addr-pool=vpn-pool");

        const resp_pkt = rpb.finish();
        var resp_auth: [16]u8 = undefined;
        computeResponseAuth(resp_pkt, &req_auth, secret, &resp_auth);
        @memcpy(resp_pkt[4..20], &resp_auth);

        const resp_avps = radius_guard_validate_frame(@intFromPtr(resp_pkt.ptr), @intCast(resp_pkt.len));
        if (resp_avps <= 0) return 0xDEAD0004;

        var verify_auth: [16]u8 = undefined;
        computeResponseAuth(resp_pkt, &req_auth, secret, &verify_auth);
        if (!std.mem.eql(u8, resp_pkt[4..20], &verify_auth)) return 0xDEAD0005;

        acc = fnvMix(acc, @intCast(resp_avps));
        acc = fnvBytes(acc, resp_pkt);
    }

    // 4. Negative exception tests (corrupt AVP length=1, corrupt VSA sub-length)
    var bad_pkt: [64]u8 = undefined;
    @memcpy(bad_pkt[0..28], req_buf[0..28]);
    std.mem.writeInt(u16, bad_pkt[2..4], 28, .big);
    bad_pkt[20] = 1;
    bad_pkt[21] = 1; // invalid AVP length < 2
    const err1 = radius_guard_validate_frame(@intFromPtr(&bad_pkt), 28);
    if (err1 >= 0) return 0xDEAD0006;
    acc = fnvMix(acc, @as(u32, @bitCast(err1)));

    bad_pkt[20] = ATTR_VENDOR_SPECIFIC;
    bad_pkt[21] = 10;
    std.mem.writeInt(u32, bad_pkt[22..26], VENDOR_CISCO, .big);
    bad_pkt[26] = 1;
    bad_pkt[27] = 99; // VSA sub-length overrun
    std.mem.writeInt(u16, bad_pkt[2..4], 30, .big);
    const err2 = radius_guard_validate_frame(@intFromPtr(&bad_pkt), 30);
    if (err2 >= 0) return 0xDEAD0007;
    acc = fnvMix(acc, @as(u32, @bitCast(err2)));

    return acc;
}
