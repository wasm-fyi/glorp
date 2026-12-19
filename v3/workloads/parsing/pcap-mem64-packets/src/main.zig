const std = @import("std");
const dis = @import("dissector.zig");
const synth = @import("synth.zig");

var capture_buf: [256 * 1024]u8 align(16) = undefined;

export fn benchmark() u64 {
    dis.idx_reset();

    var sum = dis.DissectSummary{
        .packets_parsed = 0,
        .ipv4_count = 0,
        .ipv6_count = 0,
        .vlan_packets = 0,
        .tcp_count = 0,
        .udp_count = 0,
        .bad_ipv4_csums = 0,
        .total_payload_bytes = 0,
        .digest = 0,
    };

    var hasher = std.hash.XxHash64.init(0xCA9C_0064);
    var slot: u64 = 0;

    // Stream 4 PCAP + 4 PCAPNG windows simulating multi-GB memory64 offsets (> 4 GiB)
    var win: u64 = 0;
    while (win < 4) : (win += 1) {
        const base_pcap: u64 = 0x0000_0001_0000_0000 + win * 0x0000_0000_8000_0000;
        const pcap_len = synth.synthesizePcap(&capture_buf, 640);
        dis.parsePcapStream(capture_buf[0..pcap_len], base_pcap, &slot, &sum, &hasher);

        const base_ng: u64 = base_pcap + 0x0000_0000_4000_0000;
        const ng_len = synth.synthesizePcapng(&capture_buf, 640);
        dis.parsePcapngStream(capture_buf[0..ng_len], base_ng, &slot, &sum, &hasher);
    }

    if (sum.packets_parsed != 5120 or sum.bad_ipv4_csums != 0) {
        return 0xDEAD_5001;
    }
    if (sum.vlan_packets == 0 or sum.ipv4_count == 0 or sum.ipv6_count == 0 or sum.tcp_count == 0 or sum.udp_count == 0) {
        return 0xDEAD_5002;
    }
    // Verify 64-bit offsets stored in secondary memory ($pkt_index_mem)
    if (dis.idx_read_offset(0) < 0x0000_0001_0000_0000 or dis.idx_read_offset(5119) <= dis.idx_read_offset(0)) {
        return 0xDEAD_5003;
    }

    const mem2_digest = dis.idx_digest(sum.packets_parsed);
    const hdr_crc = std.hash.Crc32.hash(std.mem.asBytes(&sum.total_payload_bytes));
    hasher.update(std.mem.asBytes(&mem2_digest));
    hasher.update(std.mem.asBytes(&hdr_crc));
    hasher.update(std.mem.asBytes(&sum.packets_parsed));
    hasher.update(std.mem.asBytes(&sum.vlan_packets));
    return hasher.final();
}
