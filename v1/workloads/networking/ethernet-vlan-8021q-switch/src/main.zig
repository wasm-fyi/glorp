const frame = @import("frame.zig");
const cam = @import("cam.zig");
const sw = @import("switch.zig");

fn fnv1a64Mix(h: u64, v: u64) u64 {
    return (h ^ v) *% 0x100000001b3;
}

fn makeMac(tenant: u8, host: u16) [6]u8 {
    return .{
        0x02,
        tenant,
        @truncate((host >> 8) & 0xff),
        @truncate(host & 0xff),
        @truncate((host *% 37 + tenant) & 0xff),
        @truncate((host *% 13 + 7) & 0xff),
    };
}

var g_switch: sw.L2Switch = .{};
var g_wire: [256]u8 = @splat(0);
var g_payload: [64]u8 = @splat(0);

export fn benchmark() u64 {
    g_switch.reset();

    const trunk_vids = [_]u12{ 10, 20, 30, 100, 200, 300, 400 };
    const qinq_cvids = [_]u12{ 100, 200, 300, 400 };

    // Configure 16 ports: access (0..7), trunk (8..11), QinQ provider (12..15)
    g_switch.configureAccessPort(0, 10);
    g_switch.configureAccessPort(1, 10);
    g_switch.configureAccessPort(2, 20);
    g_switch.configureAccessPort(3, 20);
    g_switch.configureAccessPort(4, 30);
    g_switch.configureAccessPort(5, 30);
    g_switch.configureAccessPort(6, 100);
    g_switch.configureAccessPort(7, 200);
    for (8..12) |p| {
        g_switch.configureTrunkPort(p, 10, &trunk_vids);
    }
    g_switch.configureQinqPort(12, 500, &qinq_cvids);
    g_switch.configureQinqPort(13, 500, &qinq_cvids);
    g_switch.configureQinqPort(14, 600, &qinq_cvids);
    g_switch.configureQinqPort(15, 600, &qinq_cvids);

    // Install 2 static gateway MACs
    _ = g_switch.cam_table.learn(.{ .s_vid = 0, .c_vid = 10, .mac = makeMac(0xaa, 1) }, 8, 0, true);
    _ = g_switch.cam_table.learn(.{ .s_vid = 500, .c_vid = 100, .mac = makeMac(0xbb, 1) }, 12, 0, true);

    var checksum: u64 = 0xcbf29ce484222325;
    const bcast_mac = [6]u8{ 0xff, 0xff, 0xff, 0xff, 0xff, 0xff };
    const mcast_mac = [6]u8{ 0x01, 0x00, 0x5e, 0x00, 0x00, 0x12 };

    // Simulate 2800 frames across access, 802.1Q trunk, and 802.1ad QinQ ports
    for (0..2800) |step| {
        for (0..48) |i| {
            g_payload[i] = @truncate((step *% 31 +% i *% 17 +% 3) & 0xff);
        }

        const mode_sel = step % 5;
        var ingress_port: u8 = 0;
        var stag: ?frame.VlanTag = null;
        var ctag: ?frame.VlanTag = null;
        var dst: [6]u8 = undefined;
        var src: [6]u8 = undefined;
        var etype: u16 = frame.ETHERTYPE_IPV4;

        if (mode_sel == 0) {
            // Access port untagged frame + occasional port move for host_id < 64
            const vid_idx = step % 3;
            const host_id: u16 = @truncate((step *% 7) % 180);
            ingress_port = @truncate(vid_idx * 2 + (if ((step / 700) % 2 == 1 and host_id < 64) @as(usize, 1) else @as(usize, 0)));
            src = makeMac(0x10, host_id);
            dst = if ((step & 15) == 0) bcast_mac else makeMac(0x10, @truncate((host_id +% 1) % 180));
            etype = if ((step & 15) == 0) frame.ETHERTYPE_ARP else frame.ETHERTYPE_IPV4;
        } else if (mode_sel == 1 or mode_sel == 2) {
            // 802.1Q trunk port
            ingress_port = @truncate(8 + (step % 4));
            const vid = trunk_vids[(step / 3) % trunk_vids.len];
            ctag = .{ .tpid = frame.TPID_8021Q, .pcp = @truncate(step & 7), .dei = (step & 8) != 0, .vid = vid };
            const host_id: u16 = @truncate(step % 640);
            src = makeMac(0x20, host_id);
            dst = if ((step & 31) == 3) mcast_mac else makeMac(0x20, @truncate((host_id +% 11) % 640));
            etype = if ((step & 1) == 0) frame.ETHERTYPE_IPV6 else frame.ETHERTYPE_IPV4;
        } else {
            // 802.1ad QinQ double-tagged service provider frame
            const tenant: usize = (step & 1);
            ingress_port = @truncate(12 + tenant * 2 + ((step >> 2) & 1));
            const svid: u12 = if (tenant == 0) 500 else 600;
            const cvid = qinq_cvids[(step >> 1) % qinq_cvids.len];
            stag = .{ .tpid = frame.TPID_8021AD, .pcp = 5, .dei = false, .vid = svid };
            ctag = .{ .tpid = frame.TPID_8021Q, .pcp = 3, .dei = false, .vid = cvid };
            const host_id: u16 = @truncate(step % 500);
            src = makeMac(@truncate(0x30 + tenant), host_id);
            dst = makeMac(@truncate(0x30 + tenant), @truncate((host_id +% 5) % 500));
            etype = frame.ETHERTYPE_IPV4;
        }

        const wire_len = frame.buildFrame(&g_wire, dst, src, stag, ctag, etype, g_payload[0..48], true);

        // Inject periodic bad-FCS or disallowed-VLAN adversarial frames
        if (step % 97 == 0) {
            g_wire[wire_len - 1] ^= 0x55;
        } else if (step % 131 == 0 and mode_sel == 1) {
            // Disallowed VLAN 999 on trunk port
            g_wire[14] = 0x03;
            g_wire[15] = 0xe7;
            // Recompute FCS for valid CRC but disallowed VLAN
            const fcs = @import("std").hash.Crc32.hash(g_wire[0 .. wire_len - 4]);
            g_wire[wire_len - 4] = @truncate(fcs & 0xff);
            g_wire[wire_len - 3] = @truncate((fcs >> 8) & 0xff);
            g_wire[wire_len - 2] = @truncate((fcs >> 16) & 0xff);
            g_wire[wire_len - 1] = @truncate((fcs >> 24) & 0xff);
        }

        const dec = g_switch.processIngress(ingress_port, g_wire[0..wire_len], true);
        checksum = fnv1a64Mix(checksum, @intFromBool(dec.accepted));
        checksum = fnv1a64Mix(checksum, dec.egress_mask);
        checksum = fnv1a64Mix(checksum, @intFromEnum(dec.learn_outcome));
        checksum = fnv1a64Mix(checksum, (@as(u64, dec.s_vid) << 16) | dec.c_vid);

        if (step > 0 and step % 400 == 0) {
            const swept = g_switch.cam_table.ageOut(g_switch.tick, 600);
            checksum = fnv1a64Mix(checksum, swept);
        }
    }

    checksum = fnv1a64Mix(checksum, g_switch.cam_table.active_count);
    checksum = fnv1a64Mix(checksum, g_switch.cam_table.port_moves);
    checksum = fnv1a64Mix(checksum, g_switch.cam_table.evictions);
    checksum = fnv1a64Mix(checksum, g_switch.cam_table.aged_out);
    checksum = fnv1a64Mix(checksum, g_switch.unicast_hits);
    checksum = fnv1a64Mix(checksum, g_switch.floods);
    for (g_switch.ports) |p| {
        checksum = fnv1a64Mix(checksum, p.rx_frames ^ (p.tx_frames << 1) ^ p.dropped_fcs ^ p.dropped_vlan);
    }
    return checksum;
}
