// Static linear-memory buffers for deterministic, zero-leak sFlow v5 collection.

export const DGRAM_CAP: usize = 16384;
export const DGRAM_PTR: usize = memory.data(16384);

// Normalized 32-byte flow key staging buffer (src_ip[16] + dst_ip[16] / ports+proto)
export const TUPLE_KEY_PTR: usize = memory.data(64);

// Count-Min Sketch: 4 rows x 512 u64 byte counters = 16384 bytes
export const CMS_ROWS: usize = 4;
export const CMS_COLS: usize = 512;
export const CMS_BYTES: usize = CMS_ROWS * CMS_COLS * 8;
export const CMS_PTR: usize = memory.data(16384);

// Heavy-hitter top-talker table: 64 entries x 32 bytes = 2048 bytes
// Entry layout (32 bytes):
//   [0..8)   u64 flow_sig
//   [8..16)  u64 est_bytes
//   [16..24) u64 est_packets
//   [24..28) u32 vlan_tag
//   [28..32) u32 proto_ports
export const TOPK_CAP: i32 = 64;
export const TOPK_PTR: usize = memory.data(64 * 32);

// Per-interface counter table: 32 interfaces x 64 bytes = 2048 bytes
export const IF_CAP: i32 = 32;
export const IF_STRIDE: usize = 64;
export const IF_TABLE_PTR: usize = memory.data(32 * 64);

export function arenaReset(): void {
  memory.fill(DGRAM_PTR, 0, DGRAM_CAP);
  memory.fill(TUPLE_KEY_PTR, 0, 64);
  memory.fill(CMS_PTR, 0, CMS_BYTES);
  memory.fill(TOPK_PTR, 0, <usize>TOPK_CAP * 32);
  memory.fill(IF_TABLE_PTR, 0, <usize>IF_CAP * IF_STRIDE);
}
