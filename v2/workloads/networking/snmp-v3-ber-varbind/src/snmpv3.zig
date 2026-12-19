const std = @import("std");
const ber = @import("ber.zig");
const mib = @import("mib_radix.zig");

pub const PDU_GET_REQUEST: u8 = 0xA0;
pub const PDU_GET_NEXT: u8 = 0xA1;
pub const PDU_RESPONSE: u8 = 0xA2;
pub const PDU_SET_REQUEST: u8 = 0xA3;
pub const PDU_GET_BULK: u8 = 0xA5;
pub const PDU_INFORM: u8 = 0xA6;
pub const PDU_TRAP_V2: u8 = 0xA7;

pub const VarBind = struct {
    oid: ber.Oid,
    value: ber.BerValue,
};

pub const UsmParams = struct {
    engine_id: []const u8,
    engine_boots: i64,
    engine_time: i64,
    user_name: []const u8,
    auth_params: []const u8,
    priv_params: []const u8,
    auth_params_offset: usize,
};

pub const SnmpV3Header = struct {
    msg_id: i64,
    msg_max_size: i64,
    msg_flags: u8,
    security_model: i64,
};

pub const ScopedPdu = struct {
    context_engine_id: []const u8,
    context_name: []const u8,
    pdu_tag: u8,
    request_id: i64,
    error_or_nonrep: i64,
    index_or_maxrep: i64,
    varbinds: [64]VarBind = undefined,
    varbind_count: usize = 0,
};

pub const ProcessResult = struct {
    auth_ok: bool,
    pdu_tag: u8,
    resolved_count: usize,
    response_len: usize,
    digest: u64,
};

/// RFC 7860 / RFC 3414 localized key derivation using SHA-256 over expanded password (64KB for fast deterministic Wasm)
pub fn deriveLocalizedKey(password: []const u8, engine_id: []const u8) [32]u8 {
    var hasher = std.crypto.hash.sha2.Sha256.init(.{});
    var block: [64]u8 = undefined;
    var p_idx: usize = 0;
    // 1024 blocks = 64 KiB expansion
    for (0..1024) |_| {
        for (&block) |*b| {
            b.* = password[p_idx];
            p_idx += 1;
            if (p_idx == password.len) p_idx = 0;
        }
        hasher.update(&block);
    }
    var ku: [32]u8 = undefined;
    hasher.final(&ku);

    var loc = std.crypto.hash.sha2.Sha256.init(.{});
    loc.update(&ku);
    loc.update(engine_id);
    loc.update(&ku);
    var kul: [32]u8 = undefined;
    loc.final(&kul);
    return kul;
}

pub fn computeAuthTag12(key: *const [32]u8, packet: []const u8, auth_offset: usize, auth_len: usize, scratch: []u8) [12]u8 {
    @memcpy(scratch[0..packet.len], packet);
    if (auth_len > 0 and auth_offset + auth_len <= packet.len) {
        @memset(scratch[auth_offset .. auth_offset + auth_len], 0);
    }
    var mac: [32]u8 = undefined;
    std.crypto.auth.hmac.sha2.HmacSha256.create(&mac, scratch[0..packet.len], key);
    var out: [12]u8 = undefined;
    @memcpy(&out, mac[0..12]);
    return out;
}

fn findSliceOffset(haystack: []const u8, needle: []const u8) usize {
    if (needle.len == 0) return 0;
    const h_ptr = @intFromPtr(haystack.ptr);
    const n_ptr = @intFromPtr(needle.ptr);
    if (n_ptr >= h_ptr and n_ptr + needle.len <= h_ptr + haystack.len) {
        return n_ptr - h_ptr;
    }
    return 0;
}

pub fn processPacket(
    packet: []const u8,
    tree: *mib.MibRadixTree,
    auth_key: *const [32]u8,
    scratch: []u8,
    out_buf: []u8,
) !ProcessResult {
    var top = ber.Cursor.init(packet);
    var msg = try top.readSequence();

    const version = try msg.readInt();
    if (version != 3) return ber.BerError.UnexpectedTag;

    var hdr_cur = try msg.readSequence();
    const hdr = SnmpV3Header{
        .msg_id = try hdr_cur.readInt(),
        .msg_max_size = try hdr_cur.readInt(),
        .msg_flags = blk: {
            const f = try hdr_cur.readOctetString();
            if (f.len == 0) return ber.BerError.UnexpectedEof;
            break :blk f[0];
        },
        .security_model = try hdr_cur.readInt(),
    };
    if (hdr.security_model != 3) return ber.BerError.UnexpectedTag;

    const usm_octets = try msg.readOctetString();
    var usm_top = ber.Cursor.init(usm_octets);
    var usm_seq = try usm_top.readSequence();
    const engine_id = try usm_seq.readOctetString();
    const engine_boots = try usm_seq.readInt();
    const engine_time = try usm_seq.readInt();
    const user_name = try usm_seq.readOctetString();
    const auth_params = try usm_seq.readOctetString();
    const priv_params = try usm_seq.readOctetString();

    const usm = UsmParams{
        .engine_id = engine_id,
        .engine_boots = engine_boots,
        .engine_time = engine_time,
        .user_name = user_name,
        .auth_params = auth_params,
        .priv_params = priv_params,
        .auth_params_offset = findSliceOffset(packet, auth_params),
    };

    var auth_ok = true;
    if ((hdr.msg_flags & 0x01) != 0) {
        if (usm.auth_params.len != 12) {
            auth_ok = false;
        } else {
            const expected_tag = computeAuthTag12(auth_key, packet, usm.auth_params_offset, 12, scratch);
            var a_arr: [16]u8 = @splat(0);
            var b_arr: [16]u8 = @splat(0);
            @memcpy(a_arr[0..12], &expected_tag);
            @memcpy(b_arr[0..12], usm.auth_params[0..12]);
            const a_vec: @Vector(16, u8) = @bitCast(a_arr);
            const b_vec: @Vector(16, u8) = @bitCast(b_arr);
            const eq_mask = a_vec == b_vec;
            auth_ok = @reduce(.And, eq_mask);
        }
    }

    var scoped_seq = try msg.readSequence();
    var scoped = ScopedPdu{
        .context_engine_id = try scoped_seq.readOctetString(),
        .context_name = try scoped_seq.readOctetString(),
        .pdu_tag = 0,
        .request_id = 0,
        .error_or_nonrep = 0,
        .index_or_maxrep = 0,
    };

    const pdu_tlv = try scoped_seq.readTlv();
    scoped.pdu_tag = pdu_tlv.tag.raw;
    var pdu_cur = ber.Cursor.init(pdu_tlv.value);
    scoped.request_id = try pdu_cur.readInt();
    scoped.error_or_nonrep = try pdu_cur.readInt();
    scoped.index_or_maxrep = try pdu_cur.readInt();

    var vbl_cur = try pdu_cur.readSequence();
    while (vbl_cur.remaining() > 0) {
        var vb_cur = try vbl_cur.readSequence();
        const oid = try vb_cur.readOid();
        const val_tlv = try vb_cur.readTlv();
        const val = try ber.decodeValue(val_tlv);
        if (scoped.varbind_count < scoped.varbinds.len) {
            scoped.varbinds[scoped.varbind_count] = .{ .oid = oid, .value = val };
            scoped.varbind_count += 1;
        }
    }

    var resp_vbs: [64]VarBind = undefined;
    var resp_count: usize = 0;
    var err_status: i64 = 0;
    var err_index: i64 = 0;

    if (auth_ok) {
        switch (scoped.pdu_tag) {
            PDU_GET_REQUEST => {
                for (0..scoped.varbind_count) |i| {
                    const req = scoped.varbinds[i];
                    if (tree.get(req.oid.slice())) |entry| {
                        resp_vbs[resp_count] = .{ .oid = entry.oid, .value = entry.value };
                    } else {
                        resp_vbs[resp_count] = .{ .oid = req.oid, .value = .no_such_instance };
                    }
                    resp_count += 1;
                }
            },
            PDU_GET_NEXT => {
                for (0..scoped.varbind_count) |i| {
                    const req = scoped.varbinds[i];
                    if (tree.getNext(req.oid.slice())) |entry| {
                        resp_vbs[resp_count] = .{ .oid = entry.oid, .value = entry.value };
                    } else {
                        resp_vbs[resp_count] = .{ .oid = req.oid, .value = .end_of_mib_view };
                    }
                    resp_count += 1;
                }
            },
            PDU_GET_BULK => {
                const n_rep: usize = @intCast(@max(@as(i64, 0), @min(scoped.error_or_nonrep, @as(i64, @intCast(scoped.varbind_count)))));
                const max_rep: usize = @intCast(@max(@as(i64, 0), @min(scoped.index_or_maxrep, 16)));
                for (0..n_rep) |i| {
                    if (resp_count >= resp_vbs.len) break;
                    const req = scoped.varbinds[i];
                    if (tree.getNext(req.oid.slice())) |entry| {
                        resp_vbs[resp_count] = .{ .oid = entry.oid, .value = entry.value };
                    } else {
                        resp_vbs[resp_count] = .{ .oid = req.oid, .value = .end_of_mib_view };
                    }
                    resp_count += 1;
                }
                for (n_rep..scoped.varbind_count) |i| {
                    var cur_oid = scoped.varbinds[i].oid;
                    for (0..max_rep) |_| {
                        if (resp_count >= resp_vbs.len) break;
                        if (tree.getNext(cur_oid.slice())) |entry| {
                            resp_vbs[resp_count] = .{ .oid = entry.oid, .value = entry.value };
                            cur_oid = entry.oid;
                            resp_count += 1;
                        } else {
                            resp_vbs[resp_count] = .{ .oid = cur_oid, .value = .end_of_mib_view };
                            resp_count += 1;
                            break;
                        }
                    }
                }
            },
            PDU_SET_REQUEST => {
                for (0..scoped.varbind_count) |i| {
                    const req = scoped.varbinds[i];
                    if (tree.get(req.oid.slice())) |existing| {
                        if (!existing.access_rw) {
                            err_status = 17; // notWritable
                            err_index = @intCast(i + 1);
                        } else {
                            tree.insert(req.oid.slice(), req.value, true);
                        }
                    }
                    resp_vbs[resp_count] = req;
                    resp_count += 1;
                }
            },
            PDU_TRAP_V2, PDU_INFORM => {
                for (0..scoped.varbind_count) |i| {
                    resp_vbs[resp_count] = scoped.varbinds[i];
                    resp_count += 1;
                }
            },
            else => {
                err_status = 5; // genErr
            },
        }
    } else {
        err_status = 16; // authorizationError
    }

    const resp_slice = try encodeResponse(
        &hdr,
        &usm,
        scoped.context_engine_id,
        scoped.context_name,
        scoped.request_id,
        err_status,
        err_index,
        resp_vbs[0..resp_count],
        auth_key,
        scratch,
        out_buf,
    );

    var h: u64 = 14695981039346656037;
    h = (h ^ @as(u64, @intFromBool(auth_ok))) *% 1099511628211;
    h = (h ^ @as(u64, scoped.pdu_tag)) *% 1099511628211;
    h = (h ^ @as(u64, @bitCast(scoped.request_id))) *% 1099511628211;
    h = (h ^ @as(u64, resp_count)) *% 1099511628211;
    for (resp_vbs[0..resp_count]) |vb| {
        h = (h ^ vb.oid.hash()) *% 1099511628211;
        h = (h ^ vb.value.digest()) *% 1099511628211;
    }
    // Fold response wire bytes using 16-byte SIMD chunks
    var v_acc: @Vector(4, u32) = .{ 0x811c9dc5, 0x9e3779b9, 0x85ebca6b, 0xc2b2ae35 };
    var idx: usize = 0;
    while (idx + 16 <= resp_slice.len) : (idx += 16) {
        const w: @Vector(4, u32) = @bitCast(resp_slice[idx..][0..16].*);
        v_acc = (v_acc ^ w) *% @as(@Vector(4, u32), @splat(0x01000193));
    }
    h ^= (@as(u64, v_acc[0]) << 32) | @as(u64, v_acc[1]);
    h ^= (@as(u64, v_acc[2]) << 32) | @as(u64, v_acc[3]);
    while (idx < resp_slice.len) : (idx += 1) {
        h = (h ^ resp_slice[idx]) *% 1099511628211;
    }

    return ProcessResult{
        .auth_ok = auth_ok,
        .pdu_tag = scoped.pdu_tag,
        .resolved_count = resp_count,
        .response_len = resp_slice.len,
        .digest = h,
    };
}

pub fn encodeSnmpV3Message(
    msg_id: i64,
    msg_flags: u8,
    engine_id: []const u8,
    engine_boots: i64,
    engine_time: i64,
    user_name: []const u8,
    context_engine_id: []const u8,
    context_name: []const u8,
    pdu_tag: u8,
    request_id: i64,
    err_or_nonrep: i64,
    idx_or_maxrep: i64,
    varbinds: []const VarBind,
    auth_key: *const [32]u8,
    scratch: []u8,
    out_buf: []u8,
) ![]u8 {
    var hdr_buf: [64]u8 = undefined;
    var hw = ber.Writer.init(&hdr_buf);
    try hw.writeSignedInt(ber.TAG_INTEGER, msg_id);
    try hw.writeSignedInt(ber.TAG_INTEGER, 65507);
    try hw.writeTlv(ber.TAG_OCTET_STRING, &.{msg_flags});
    try hw.writeSignedInt(ber.TAG_INTEGER, 3);

    var usm_inner: [256]u8 = undefined;
    var uw = ber.Writer.init(&usm_inner);
    try uw.writeTlv(ber.TAG_OCTET_STRING, engine_id);
    try uw.writeSignedInt(ber.TAG_INTEGER, engine_boots);
    try uw.writeSignedInt(ber.TAG_INTEGER, engine_time);
    try uw.writeTlv(ber.TAG_OCTET_STRING, user_name);
    const auth_placeholder: [12]u8 = @splat(0);
    const auth_rel_in_usm_inner = uw.pos + 2;
    if ((msg_flags & 0x01) != 0) {
        try uw.writeTlv(ber.TAG_OCTET_STRING, &auth_placeholder);
    } else {
        try uw.writeTlv(ber.TAG_OCTET_STRING, &.{});
    }
    try uw.writeTlv(ber.TAG_OCTET_STRING, &.{});

    var usm_seq_buf: [300]u8 = undefined;
    var usw = ber.Writer.init(&usm_seq_buf);
    try usw.writeTlv(ber.TAG_SEQUENCE, uw.written());
    const auth_rel_in_usm_seq = 2 + (if (uw.pos >= 128) @as(usize, 2) else @as(usize, 0)) + auth_rel_in_usm_inner;

    var vbl_buf: [4096]u8 = undefined;
    var vblw = ber.Writer.init(&vbl_buf);
    var vb_buf: [256]u8 = undefined;
    for (varbinds) |vb| {
        var vbw = ber.Writer.init(&vb_buf);
        try vbw.writeOid(vb.oid.slice());
        try vbw.writeValue(vb.value);
        try vblw.writeTlv(ber.TAG_SEQUENCE, vbw.written());
    }

    var pdu_inner: [4300]u8 = undefined;
    var pw = ber.Writer.init(&pdu_inner);
    try pw.writeSignedInt(ber.TAG_INTEGER, request_id);
    try pw.writeSignedInt(ber.TAG_INTEGER, err_or_nonrep);
    try pw.writeSignedInt(ber.TAG_INTEGER, idx_or_maxrep);
    try pw.writeTlv(ber.TAG_SEQUENCE, vblw.written());

    var scoped_inner: [4600]u8 = undefined;
    var sw = ber.Writer.init(&scoped_inner);
    try sw.writeTlv(ber.TAG_OCTET_STRING, context_engine_id);
    try sw.writeTlv(ber.TAG_OCTET_STRING, context_name);
    try sw.writeTlv(pdu_tag, pw.written());

    var msg_inner: [5200]u8 = undefined;
    var mw = ber.Writer.init(&msg_inner);
    try mw.writeSignedInt(ber.TAG_INTEGER, 3);
    try mw.writeTlv(ber.TAG_SEQUENCE, hw.written());
    const usm_octets_offset_in_msg = mw.pos;
    try mw.writeTlv(ber.TAG_OCTET_STRING, usw.written());
    const usm_octets_hdr: usize = 2 + (if (usw.pos >= 128) @as(usize, 2) else @as(usize, 0));
    try mw.writeTlv(ber.TAG_SEQUENCE, sw.written());

    var top = ber.Writer.init(out_buf);
    try top.writeTlv(ber.TAG_SEQUENCE, mw.written());
    const top_hdr: usize = 2 + (if (mw.pos >= 128) (if (mw.pos > 255) @as(usize, 3) else @as(usize, 2)) else @as(usize, 0));

    const packet = top.written();
    if ((msg_flags & 0x01) != 0) {
        const auth_off = top_hdr + usm_octets_offset_in_msg + usm_octets_hdr + auth_rel_in_usm_seq;
        const tag12 = computeAuthTag12(auth_key, packet, auth_off, 12, scratch);
        @memcpy(packet[auth_off .. auth_off + 12], &tag12);
    }
    return packet;
}

fn encodeResponse(
    hdr: *const SnmpV3Header,
    usm: *const UsmParams,
    ctx_engine: []const u8,
    ctx_name: []const u8,
    req_id: i64,
    err_status: i64,
    err_index: i64,
    varbinds: []const VarBind,
    auth_key: *const [32]u8,
    scratch: []u8,
    out_buf: []u8,
) ![]u8 {
    return encodeSnmpV3Message(
        hdr.msg_id,
        hdr.msg_flags & 0x03,
        usm.engine_id,
        usm.engine_boots,
        usm.engine_time,
        usm.user_name,
        ctx_engine,
        ctx_name,
        PDU_RESPONSE,
        req_id,
        err_status,
        err_index,
        varbinds,
        auth_key,
        scratch,
        out_buf,
    );
}
