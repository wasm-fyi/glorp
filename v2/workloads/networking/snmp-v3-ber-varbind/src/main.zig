const std = @import("std");
const ber = @import("ber.zig");
const mib = @import("mib_radix.zig");
const snmp = @import("snmpv3.zig");
const corpus = @import("corpus.zig");

var g_tree: mib.MibRadixTree = undefined;
var g_blob: [65536]u8 = undefined;
var g_scratch: [8192]u8 = undefined;
var g_out_buf: [8192]u8 = undefined;
var g_slots: [64]corpus.PacketSlot = undefined;

pub export fn benchmark() u64 {
    @memset(&g_scratch, 0);
    g_tree = mib.MibRadixTree.init();
    g_tree.populateDefaultMib();

    const engine_id = "\x80\x00\x1f\x88\x80\xde\xad\xbe\xef";
    const auth_key = snmp.deriveLocalizedKey("glorp-snmpv3-auth-secret-key!", engine_id);

    const pkt_count = corpus.buildCorpus(&g_blob, &g_slots, &auth_key, &g_scratch) catch return 0xBAD00001;

    var total_hash: u64 = 14695981039346656037;
    var ok_count: u64 = 0;
    var rejected_count: u64 = 0;

    // Run 6 deterministic processing passes over the packet corpus + full MIB walk
    for (0..6) |round| {
        if (round == 3) {
            // Reset MIB mid-way to verify set mutations don't drift
            g_tree = mib.MibRadixTree.init();
            g_tree.populateDefaultMib();
        }
        for (g_slots[0..pkt_count]) |slot| {
            const pkt = g_blob[slot.offset .. slot.offset + slot.len];
            const res = snmp.processPacket(pkt, &g_tree, &auth_key, &g_scratch, &g_out_buf) catch {
                total_hash = (total_hash ^ 0xDEAD) *% 1099511628211;
                continue;
            };
            if (res.auth_ok) ok_count += 1 else rejected_count += 1;
            total_hash = (total_hash ^ res.digest) *% 1099511628211;
            total_hash = (total_hash ^ @as(u64, res.resolved_count)) *% 1099511628211;
        }

        // Full lexicographic MIB walk from 1.3
        var cur = ber.Oid.fromSlice(&.{ 1, 3 });
        var walked: usize = 0;
        while (walked < 256) : (walked += 1) {
            if (g_tree.getNext(cur.slice())) |entry| {
                total_hash = (total_hash ^ entry.oid.hash()) *% 1099511628211;
                total_hash = (total_hash ^ entry.value.digest()) *% 1099511628211;
                cur = entry.oid;
            } else {
                break;
            }
        }
        total_hash = (total_hash ^ @as(u64, walked)) *% 1099511628211;
    }

    total_hash = (total_hash ^ (ok_count << 16) ^ rejected_count) *% 1099511628211;
    return total_hash;
}
