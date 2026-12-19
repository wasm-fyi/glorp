const coer = @import("coer.zig");

pub const ThreeDLocation = struct {
    latitude: i32,  // 1/10 microdegree (-900000000..900000001)
    longitude: i32, // 1/10 microdegree (-1799999999..1800000001)
    elevation: u16, // 0..65535
};

pub const BasicSafetyMessage = struct {
    msg_cnt: u8,
    temp_id: [4]u8,
    sec_mark: u16,
    lat: i32,
    lon: i32,
    elev: u16,
    speed: u16,
    heading: u16,
    angle: i8,
    accel_lon: i16,
    accel_lat: i16,
    yaw_rate: i16,
    brakes: u16,
    width: u16,
    length: u16,
    path_history: ?[]const u8,
    event_flags: ?u16,

    pub fn encode(self: *const BasicSafetyMessage, w: *coer.CoerWriter) coer.CoerError!void {
        try w.writeSequencePreamble(false, &.{ self.path_history != null, self.event_flags != null });
        try w.writeByte(self.msg_cnt);
        try w.writeBytes(&self.temp_id);
        try w.writeU16(self.sec_mark);
        try w.writeI32(self.lat);
        try w.writeI32(self.lon);
        try w.writeU16(self.elev);
        try w.writeU16(self.speed);
        try w.writeU16(self.heading);
        try w.writeByte(@bitCast(self.angle));
        try w.writeU16(@bitCast(self.accel_lon));
        try w.writeU16(@bitCast(self.accel_lat));
        try w.writeU16(@bitCast(self.yaw_rate));
        try w.writeU16(self.brakes);
        try w.writeU16(self.width);
        try w.writeU16(self.length);
        if (self.path_history) |ph| {
            try w.writeOctetString(ph);
        }
        if (self.event_flags) |ef| {
            try w.writeU16(ef);
        }
    }

    pub fn decode(r: *coer.CoerReader) coer.CoerError!BasicSafetyMessage {
        var opt_mask: [2]bool = undefined;
        _ = try r.readSequencePreamble(&opt_mask);
        const msg_cnt = try r.readByte();
        var temp_id: [4]u8 = undefined;
        try r.readBytes(&temp_id);
        const sec_mark = try r.readU16();
        const lat = try r.readI32();
        const lon = try r.readI32();
        const elev = try r.readU16();
        const speed = try r.readU16();
        const heading = try r.readU16();
        const angle: i8 = @bitCast(try r.readByte());
        const accel_lon: i16 = @bitCast(try r.readU16());
        const accel_lat: i16 = @bitCast(try r.readU16());
        const yaw_rate: i16 = @bitCast(try r.readU16());
        const brakes = try r.readU16();
        const width = try r.readU16();
        const length = try r.readU16();
        const path_history: ?[]const u8 = if (opt_mask[0]) try r.readOctetString() else null;
        const event_flags: ?u16 = if (opt_mask[1]) try r.readU16() else null;
        return .{
            .msg_cnt = msg_cnt,
            .temp_id = temp_id,
            .sec_mark = sec_mark,
            .lat = lat,
            .lon = lon,
            .elev = elev,
            .speed = speed,
            .heading = heading,
            .angle = angle,
            .accel_lon = accel_lon,
            .accel_lat = accel_lat,
            .yaw_rate = yaw_rate,
            .brakes = brakes,
            .width = width,
            .length = length,
            .path_history = path_history,
            .event_flags = event_flags,
        };
    }
};

pub const SignerId = union(enum) {
    digest: [8]u8,
    cert_chain: []const []const u8,
};

pub const HeaderInfo = struct {
    psid: u64,
    generation_time: ?u64,
    expiry_time: ?u64,
    generation_location: ?ThreeDLocation,
};

pub const Ieee1609SignedData = struct {
    protocol_version: u8,
    hash_alg_id: u8,
    header_info: HeaderInfo,
    tbs_payload: []const u8,
    signer: SignerId,
    sig_r: [32]u8,
    sig_s: [32]u8,

    pub fn encode(self: *const Ieee1609SignedData, w: *coer.CoerWriter) coer.CoerError!void {
        // Outer Ieee1609Dot2Data
        try w.writeByte(self.protocol_version);
        // CHOICE: signedData [1]
        try w.writeTag(.context, 1);
        // SignedData SEQUENCE
        try w.writeByte(self.hash_alg_id);

        // ToBeSignedData SEQUENCE
        try w.writeSequencePreamble(false, &.{ true, false });
        // payload (unsecuredData [0])
        try w.writeTag(.context, 0);
        try w.writeOctetString(self.tbs_payload);

        // HeaderInfo SEQUENCE
        const hi = &self.header_info;
        try w.writeSequencePreamble(false, &.{
            hi.generation_time != null,
            hi.expiry_time != null,
            hi.generation_location != null,
        });
        try w.writeUnconstrainedUint(hi.psid);
        if (hi.generation_time) |gt| try w.writeU64(gt);
        if (hi.expiry_time) |et| try w.writeU64(et);
        if (hi.generation_location) |loc| {
            try w.writeI32(loc.latitude);
            try w.writeI32(loc.longitude);
            try w.writeU16(loc.elevation);
        }

        // SignerIdentifier CHOICE
        switch (self.signer) {
            .digest => |d| {
                try w.writeTag(.context, 0);
                try w.writeBytes(&d);
            },
            .cert_chain => |certs| {
                try w.writeTag(.context, 1);
                try w.writeSequenceOfCount(certs.len);
                for (certs) |c| {
                    try w.writeOctetString(c);
                }
            },
        }

        // Signature CHOICE (ecdsaNistP256Signature [0])
        try w.writeTag(.context, 0);
        // rSig compressed-y-0 [2] + sSig 32 bytes
        try w.writeTag(.context, 2);
        try w.writeBytes(&self.sig_r);
        try w.writeBytes(&self.sig_s);
    }

    pub fn decode(r: *coer.CoerReader, cert_scratch: [][]const u8) coer.CoerError!Ieee1609SignedData {
        const proto_ver = try r.readByte();
        const outer_tag = try r.readTag();
        if (outer_tag.class != .context or outer_tag.number != 1) return error.InvalidTag;
        const hash_alg = try r.readByte();

        var tbs_opt: [2]bool = undefined;
        _ = try r.readSequencePreamble(&tbs_opt);
        const pay_tag = try r.readTag();
        if (pay_tag.class != .context or pay_tag.number != 0) return error.InvalidTag;
        const tbs_payload = try r.readOctetString();

        var hi_opt: [3]bool = undefined;
        _ = try r.readSequencePreamble(&hi_opt);
        const psid = try r.readUnconstrainedUint();
        const gen_time: ?u64 = if (hi_opt[0]) try r.readU64() else null;
        const exp_time: ?u64 = if (hi_opt[1]) try r.readU64() else null;
        const gen_loc: ?ThreeDLocation = if (hi_opt[2]) .{
            .latitude = try r.readI32(),
            .longitude = try r.readI32(),
            .elevation = try r.readU16(),
        } else null;

        const sig_id_tag = try r.readTag();
        const signer: SignerId = switch (sig_id_tag.number) {
            0 => blk: {
                var d: [8]u8 = undefined;
                try r.readBytes(&d);
                break :blk .{ .digest = d };
            },
            1 => blk: {
                const cnt: usize = @intCast(try r.readUnconstrainedUint());
                if (cnt > cert_scratch.len) return error.OutOfRange;
                for (0..cnt) |idx| {
                    cert_scratch[idx] = try r.readOctetString();
                }
                break :blk .{ .cert_chain = cert_scratch[0..cnt] };
            },
            else => return error.InvalidTag,
        };

        const sig_tag = try r.readTag();
        if (sig_tag.class != .context or sig_tag.number != 0) return error.InvalidTag;
        const r_tag = try r.readTag();
        if (r_tag.class != .context or r_tag.number != 2) return error.InvalidTag;
        var sig_r: [32]u8 = undefined;
        var sig_s: [32]u8 = undefined;
        try r.readBytes(&sig_r);
        try r.readBytes(&sig_s);

        return .{
            .protocol_version = proto_ver,
            .hash_alg_id = hash_alg,
            .header_info = .{
                .psid = psid,
                .generation_time = gen_time,
                .expiry_time = exp_time,
                .generation_location = gen_loc,
            },
            .tbs_payload = tbs_payload,
            .signer = signer,
            .sig_r = sig_r,
            .sig_s = sig_s,
        };
    }
};
