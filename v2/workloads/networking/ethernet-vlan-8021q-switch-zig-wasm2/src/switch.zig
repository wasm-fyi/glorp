const frame = @import("frame.zig");
const cam = @import("cam.zig");

pub const NUM_PORTS: usize = 16;

pub const PortMode = enum(u8) {
    access = 0,
    trunk = 1,
    qinq_provider = 2,
};

pub const PortConfig = struct {
    mode: PortMode = .access,
    native_vid: u12 = 1,
    provider_svid: u12 = 0,
    vlan_bitmap: [64]u64 = @splat(0), // 4096 VLAN membership bits
    rx_frames: u64 = 0,
    tx_frames: u64 = 0,
    dropped_vlan: u64 = 0,
    dropped_fcs: u64 = 0,

    pub fn allowVlan(self: *PortConfig, vid: u12) void {
        const w: usize = @as(usize, vid) >> 6;
        const b: u6 = @truncate(vid & 63);
        self.vlan_bitmap[w] |= (@as(u64, 1) << b);
    }

    pub fn isVlanAllowed(self: *const PortConfig, vid: u12) bool {
        const w: usize = @as(usize, vid) >> 6;
        const b: u6 = @truncate(vid & 63);
        return (self.vlan_bitmap[w] & (@as(u64, 1) << b)) != 0;
    }
};

pub const ForwardDecision = struct {
    accepted: bool,
    egress_mask: u16,
    flooded: bool,
    learn_outcome: cam.LearnOutcome,
    s_vid: u12,
    c_vid: u12,
    ethertype: u16,
    payload_len: usize,
};

pub const L2Switch = struct {
    ports: [NUM_PORTS]PortConfig = @splat(.{}),
    cam_table: cam.MacCamTable = .{},
    tick: u32 = 0,
    floods: u64 = 0,
    unicast_hits: u64 = 0,

    pub fn reset(self: *L2Switch) void {
        self.ports = @splat(.{});
        self.cam_table.reset();
        self.tick = 0;
        self.floods = 0;
        self.unicast_hits = 0;
    }

    pub fn configureAccessPort(self: *L2Switch, port: usize, vid: u12) void {
        self.ports[port] = .{
            .mode = .access,
            .native_vid = vid,
        };
        self.ports[port].allowVlan(vid);
    }

    pub fn configureTrunkPort(self: *L2Switch, port: usize, native_vid: u12, vids: []const u12) void {
        self.ports[port] = .{
            .mode = .trunk,
            .native_vid = native_vid,
        };
        self.ports[port].allowVlan(native_vid);
        for (vids) |v| {
            self.ports[port].allowVlan(v);
        }
    }

    pub fn configureQinqPort(self: *L2Switch, port: usize, svid: u12, cvids: []const u12) void {
        self.ports[port] = .{
            .mode = .qinq_provider,
            .native_vid = 0,
            .provider_svid = svid,
        };
        for (cvids) |v| {
            self.ports[port].allowVlan(v);
        }
    }

    pub fn processIngress(self: *L2Switch, ingress_port: u8, wire: []const u8, verify_fcs: bool) ForwardDecision {
        self.tick += 1;
        const p_idx: usize = @intCast(ingress_port);
        const port_cfg = &self.ports[p_idx];
        port_cfg.rx_frames += 1;

        const parsed = frame.parseFrame(wire, verify_fcs) catch |err| {
            if (err == frame.ParseError.BadFcs) {
                port_cfg.dropped_fcs += 1;
            } else {
                port_cfg.dropped_vlan += 1;
            }
            return .{
                .accepted = false,
                .egress_mask = 0,
                .flooded = false,
                .learn_outcome = .refreshed,
                .s_vid = 0,
                .c_vid = 0,
                .ethertype = 0,
                .payload_len = 0,
            };
        };

        var s_vid: u12 = 0;
        var c_vid: u12 = 0;

        switch (port_cfg.mode) {
            .access => {
                // Reject tagged frames with non-zero VID on strict access port
                if (parsed.has_stag or (parsed.has_ctag and parsed.ctag.vid != 0)) {
                    port_cfg.dropped_vlan += 1;
                    return .{
                        .accepted = false,
                        .egress_mask = 0,
                        .flooded = false,
                        .learn_outcome = .refreshed,
                        .s_vid = 0,
                        .c_vid = 0,
                        .ethertype = parsed.ethertype,
                        .payload_len = parsed.payload_len,
                    };
                }
                c_vid = port_cfg.native_vid;
            },
            .trunk => {
                if (parsed.has_stag) {
                    s_vid = parsed.stag.vid;
                }
                c_vid = if (parsed.has_ctag and parsed.ctag.vid != 0) parsed.ctag.vid else port_cfg.native_vid;
                if (!port_cfg.isVlanAllowed(c_vid)) {
                    port_cfg.dropped_vlan += 1;
                    return .{
                        .accepted = false,
                        .egress_mask = 0,
                        .flooded = false,
                        .learn_outcome = .refreshed,
                        .s_vid = s_vid,
                        .c_vid = c_vid,
                        .ethertype = parsed.ethertype,
                        .payload_len = parsed.payload_len,
                    };
                }
            },
            .qinq_provider => {
                if (parsed.has_stag) {
                    if (parsed.stag.vid != port_cfg.provider_svid) {
                        port_cfg.dropped_vlan += 1;
                        return .{
                            .accepted = false,
                            .egress_mask = 0,
                            .flooded = false,
                            .learn_outcome = .refreshed,
                            .s_vid = parsed.stag.vid,
                            .c_vid = 0,
                            .ethertype = parsed.ethertype,
                            .payload_len = parsed.payload_len,
                        };
                    }
                    s_vid = parsed.stag.vid;
                } else {
                    s_vid = port_cfg.provider_svid;
                }
                c_vid = if (parsed.has_ctag and parsed.ctag.vid != 0) parsed.ctag.vid else 1;
                if (!port_cfg.isVlanAllowed(c_vid)) {
                    port_cfg.dropped_vlan += 1;
                    return .{
                        .accepted = false,
                        .egress_mask = 0,
                        .flooded = false,
                        .learn_outcome = .refreshed,
                        .s_vid = s_vid,
                        .c_vid = c_vid,
                        .ethertype = parsed.ethertype,
                        .payload_len = parsed.payload_len,
                    };
                }
            },
        }

        const src_key = cam.CamKey{
            .s_vid = s_vid,
            .c_vid = c_vid,
            .mac = parsed.src_mac,
        };
        const learn_res = self.cam_table.learn(src_key, ingress_port, self.tick, false);

        var egress_mask: u16 = 0;
        var flooded = false;

        if (parsed.dst_kind == .unicast) {
            const dst_key = cam.CamKey{
                .s_vid = s_vid,
                .c_vid = c_vid,
                .mac = parsed.dst_mac,
            };
            if (self.cam_table.lookup(dst_key)) |out_port| {
                if (out_port != ingress_port) {
                    const out_cfg = &self.ports[@intCast(out_port)];
                    if (out_cfg.isVlanAllowed(c_vid) and
                        (s_vid == 0 or out_cfg.mode != .qinq_provider or out_cfg.provider_svid == s_vid))
                    {
                        egress_mask = @as(u16, 1) << @as(u4, @truncate(out_port));
                        out_cfg.tx_frames += 1;
                        self.unicast_hits += 1;
                    }
                }
                return .{
                    .accepted = true,
                    .egress_mask = egress_mask,
                    .flooded = false,
                    .learn_outcome = learn_res,
                    .s_vid = s_vid,
                    .c_vid = c_vid,
                    .ethertype = parsed.ethertype,
                    .payload_len = parsed.payload_len,
                };
            }
        }

        // Unknown unicast, multicast, or broadcast: flood within VLAN domain
        flooded = true;
        self.floods += 1;
        for (0..NUM_PORTS) |p| {
            if (p == p_idx) continue;
            const out_cfg = &self.ports[p];
            if (!out_cfg.isVlanAllowed(c_vid)) continue;
            if (s_vid != 0 and out_cfg.mode == .qinq_provider and out_cfg.provider_svid != s_vid) continue;
            if (s_vid != 0 and out_cfg.mode == .access) continue;
            egress_mask |= @as(u16, 1) << @as(u4, @truncate(p));
            out_cfg.tx_frames += 1;
        }

        return .{
            .accepted = true,
            .egress_mask = egress_mask,
            .flooded = flooded,
            .learn_outcome = learn_res,
            .s_vid = s_vid,
            .c_vid = c_vid,
            .ethertype = parsed.ethertype,
            .payload_len = parsed.payload_len,
        };
    }
};
