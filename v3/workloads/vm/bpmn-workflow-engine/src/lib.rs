mod workflow;

use workflow::{build_order_fulfillment_bpmn, execute_instance};
use xxhash_rust::xxh64::xxh64;

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let model = build_order_fulfillment_bpmn();
    let mut acc = 0x4250_4d4e_5f56_4d33u64;

    let cases: &[(u64, i32)] = &[
        (0x1000_0001, 0),    // Normal path, 1 OR branch
        (0x1000_0002, 42),   // BoundaryError (42) caught by try_table + 2 OR branches
        (0x1000_0003, 107),  // Escalation (107) caught by try_table + 2 OR branches
        (0x2000_0004, 0),    // Express shipping XOR branch
        (0x3000_0007, 19),   // BoundaryError (19) + fraud check + express
        (0x4000_0008, 0),
    ];

    for (idx, &(payload, err)) in cases.iter().enumerate() {
        let (completed, snap) = execute_instance(&model, payload, err);
        if completed != 1 {
            return 0xdead_0001;
        }
        let bytes = snap.to_le_bytes();
        acc = acc.wrapping_mul(1099511628211) ^ xxh64(&bytes, idx as u64);
    }

    acc ^ (model.graph.node_count() as u64) ^ ((model.graph.edge_count() as u64) << 8)
}
