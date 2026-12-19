const ber = @import("ber.zig");
const snmp = @import("snmpv3.zig");

pub const PacketSlot = struct {
    offset: usize,
    len: usize,
};

pub fn buildCorpus(
    blob: []u8,
    slots: []PacketSlot,
    auth_key: *const [32]u8,
    scratch: []u8,
) !usize {
    const engine_id = "\x80\x00\x1f\x88\x80\xde\xad\xbe\xef";
    const user = "netops-sha256";
    var cursor: usize = 0;
    var count: usize = 0;

    // 1. GetRequest batch (10 packets)
    for (0..10) |i| {
        const idx_u32: u32 = @intCast((i % 16) + 1);
        const vbs = [_]snmp.VarBind{
            .{ .oid = ber.Oid.fromSlice(&.{ 1, 3, 6, 1, 2, 1, 1, 3, 0 }), .value = .null_val },
            .{ .oid = ber.Oid.fromSlice(&.{ 1, 3, 6, 1, 2, 1, 2, 2, 1, 2, idx_u32 }), .value = .null_val },
            .{ .oid = ber.Oid.fromSlice(&.{ 1, 3, 6, 1, 2, 1, 2, 2, 1, 10, idx_u32 }), .value = .null_val },
            .{ .oid = ber.Oid.fromSlice(&.{ 1, 3, 6, 1, 2, 1, 6, 19, 0 }), .value = .null_val },
        };
        const pkt = try snmp.encodeSnmpV3Message(
            @intCast(1000 + i),
            0x05,
            engine_id,
            14,
            @intCast(43210 + i),
            user,
            engine_id,
            "default",
            snmp.PDU_GET_REQUEST,
            @intCast(5000 + i),
            0,
            0,
            &vbs,
            auth_key,
            scratch,
            blob[cursor..],
        );
        slots[count] = .{ .offset = cursor, .len = pkt.len };
        cursor += pkt.len;
        count += 1;
    }

    // 2. GetNextRequest walking IF-MIB & IP-MIB (16 packets)
    for (0..16) |i| {
        const idx_u32: u32 = @intCast(i + 1);
        const vbs = [_]snmp.VarBind{
            .{ .oid = ber.Oid.fromSlice(&.{ 1, 3, 6, 1, 2, 1, 2, 2, 1, 1, idx_u32 }), .value = .null_val },
            .{ .oid = ber.Oid.fromSlice(&.{ 1, 3, 6, 1, 2, 1, 2, 2, 1, 8, idx_u32 }), .value = .null_val },
            .{ .oid = ber.Oid.fromSlice(&.{ 1, 3, 6, 1, 2, 1, 4, 1, 0 }), .value = .null_val },
        };
        const pkt = try snmp.encodeSnmpV3Message(
            @intCast(2000 + i),
            0x05,
            engine_id,
            14,
            @intCast(43300 + i),
            user,
            engine_id,
            "default",
            snmp.PDU_GET_NEXT,
            @intCast(6000 + i),
            0,
            0,
            &vbs,
            auth_key,
            scratch,
            blob[cursor..],
        );
        slots[count] = .{ .offset = cursor, .len = pkt.len };
        cursor += pkt.len;
        count += 1;
    }

    // 3. GetBulkRequest (non-repeaters=2, max-repetitions=10) (8 packets)
    for (0..8) |i| {
        const col1: u32 = @intCast(1 + (i % 4));
        const col2: u32 = @intCast(10 + (i % 2) * 6);
        const vbs = [_]snmp.VarBind{
            .{ .oid = ber.Oid.fromSlice(&.{ 1, 3, 6, 1, 2, 1, 1, 1 }), .value = .null_val },
            .{ .oid = ber.Oid.fromSlice(&.{ 1, 3, 6, 1, 2, 1, 1, 5 }), .value = .null_val },
            .{ .oid = ber.Oid.fromSlice(&.{ 1, 3, 6, 1, 2, 1, 2, 2, 1, col1 }), .value = .null_val },
            .{ .oid = ber.Oid.fromSlice(&.{ 1, 3, 6, 1, 2, 1, 2, 2, 1, col2 }), .value = .null_val },
        };
        const pkt = try snmp.encodeSnmpV3Message(
            @intCast(3000 + i),
            0x05,
            engine_id,
            14,
            @intCast(43400 + i),
            user,
            engine_id,
            "vrf-prod",
            snmp.PDU_GET_BULK,
            @intCast(7000 + i),
            2,
            10,
            &vbs,
            auth_key,
            scratch,
            blob[cursor..],
        );
        slots[count] = .{ .offset = cursor, .len = pkt.len };
        cursor += pkt.len;
        count += 1;
    }

    // 4. SetRequest + SNMPv2-Trap packets (6 packets)
    for (0..3) |i| {
        const idx_u32: u32 = @intCast(i + 1);
        const set_vbs = [_]snmp.VarBind{
            .{ .oid = ber.Oid.fromSlice(&.{ 1, 3, 6, 1, 2, 1, 2, 2, 1, 7, idx_u32 }), .value = .{ .integer = 2 } },
            .{ .oid = ber.Oid.fromSlice(&.{ 1, 3, 6, 1, 2, 1, 1, 6, 0 }), .value = .{ .octet_string = "Rack B4 / SJC-02" } },
        };
        const pkt = try snmp.encodeSnmpV3Message(
            @intCast(4000 + i),
            0x05,
            engine_id,
            14,
            @intCast(43500 + i),
            user,
            engine_id,
            "default",
            snmp.PDU_SET_REQUEST,
            @intCast(8000 + i),
            0,
            0,
            &set_vbs,
            auth_key,
            scratch,
            blob[cursor..],
        );
        slots[count] = .{ .offset = cursor, .len = pkt.len };
        cursor += pkt.len;
        count += 1;

        const trap_vbs = [_]snmp.VarBind{
            .{ .oid = ber.Oid.fromSlice(&.{ 1, 3, 6, 1, 2, 1, 1, 3, 0 }), .value = .{ .timeticks = @intCast(84920200 + i * 100) } },
            .{ .oid = ber.Oid.fromSlice(&.{ 1, 3, 6, 1, 6, 3, 1, 1, 4, 1, 0 }), .value = .{ .oid = ber.Oid.fromSlice(&.{ 1, 3, 6, 1, 6, 3, 1, 1, 5, 3 }) } },
            .{ .oid = ber.Oid.fromSlice(&.{ 1, 3, 6, 1, 2, 1, 2, 2, 1, 1, idx_u32 }), .value = .{ .integer = @intCast(idx_u32) } },
            .{ .oid = ber.Oid.fromSlice(&.{ 1, 3, 6, 1, 2, 1, 2, 2, 1, 7, idx_u32 }), .value = .{ .integer = 2 } },
        };
        const tpkt = try snmp.encodeSnmpV3Message(
            @intCast(5000 + i),
            0x01,
            engine_id,
            14,
            @intCast(43600 + i),
            user,
            engine_id,
            "default",
            snmp.PDU_TRAP_V2,
            @intCast(9000 + i),
            0,
            0,
            &trap_vbs,
            auth_key,
            scratch,
            blob[cursor..],
        );
        slots[count] = .{ .offset = cursor, .len = tpkt.len };
        cursor += tpkt.len;
        count += 1;
    }

    // 5. Tampered auth packet (2 packets) to verify USM HMAC rejection
    const bad_vbs = [_]snmp.VarBind{
        .{ .oid = ber.Oid.fromSlice(&.{ 1, 3, 6, 1, 2, 1, 1, 1, 0 }), .value = .null_val },
    };
    const bpkt = try snmp.encodeSnmpV3Message(
        9999,
        0x05,
        engine_id,
        14,
        43999,
        user,
        engine_id,
        "default",
        snmp.PDU_GET_REQUEST,
        9999,
        0,
        0,
        &bad_vbs,
        auth_key,
        scratch,
        blob[cursor..],
    );
    bpkt[bpkt.len - 1] ^= 0xFF;
    slots[count] = .{ .offset = cursor, .len = bpkt.len };
    count += 1;

    return count;
}
