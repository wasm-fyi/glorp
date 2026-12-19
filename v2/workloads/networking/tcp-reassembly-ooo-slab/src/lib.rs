mod corpus;
mod reassembler;
mod seq;
mod slab;

use corpus::generate_flow;
use reassembler::TcpReassembler;
use xxhash_rust::xxh3::xxh3_64;

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut hash: u64 = 14695981039346656037;

    let flow_specs: [(u64, u32, usize); 8] = [
        (0x1001, 0xFFFF_F200, 24_576), // Tests ISN wraparound across 2^32
        (0x2002, 0x0010_0000, 32_768),
        (0x3003, 0x7FFF_EE00, 28_672), // Tests signed-32 boundary wrap
        (0x4004, 0x4242_0000, 20_480),
        (0x5005, 0xABCD_1234, 36_864),
        (0x6006, 0xFFFF_FF80, 16_384),
        (0x7007, 0x1234_5678, 26_624),
        (0x8008, 0x8000_0100, 30_720),
    ];

    for &(seed, isn, len) in &flow_specs {
        let flow = generate_flow(seed, isn, len);
        let mut reasm = TcpReassembler::new(flow.isn, flow.ground_truth.len());

        for (step, seg) in flow.wire_segments.iter().enumerate() {
            reasm.ingest(seg);
            if step % 7 == 0 {
                for blk in &reasm.sack_history {
                    hash = (hash ^ blk.left as u64) * 1099511628211;
                    hash = (hash ^ blk.right as u64) * 1099511628211;
                }
            }
        }

        let expected_crc = crc32fast::hash(&flow.ground_truth);
        let actual_crc = crc32fast::hash(&reasm.delivered);
        let expected_xxh = xxh3_64(&flow.ground_truth);
        let actual_xxh = xxh3_64(&reasm.delivered);

        if expected_crc != actual_crc || expected_xxh != actual_xxh || !reasm.fin_delivered {
            return 0xDEAD_0000 | (seed & 0xFFFF);
        }
        if reasm.active_slabs() != 0 {
            return 0xDEAD_BEEF;
        }

        hash = (hash ^ actual_xxh) * 1099511628211;
        hash = (hash ^ actual_crc as u64) * 1099511628211;
        hash = (hash ^ reasm.coalesces) * 1099511628211;
        hash = (hash ^ reasm.duplicates_trimmed) * 1099511628211;
        hash = (hash ^ reasm.copy_bytes()) * 1099511628211;
    }

    hash
}
