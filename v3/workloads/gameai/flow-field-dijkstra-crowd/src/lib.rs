mod crowd;
mod field;

use crowd::{CrowdSim, NUM_UNITS};
use field::FlowField;
use xxhash_rust::xxh64::xxh64;

fn run_scenario(map_id: usize, goals_phase1: &[(usize, usize)], goals_phase2: &[(usize, usize)], seed: u64) -> u64 {
    let mut ff = FlowField::new();
    ff.build_terrain(map_id);
    ff.compute_dijkstra(goals_phase1);
    ff.build_flow_vectors(goals_phase1);

    let mut sim = CrowdSim::new();
    sim.spawn_squads(&ff, seed);

    for _tick in 0..90 {
        sim.step(&ff, goals_phase1, 0.08);
    }

    // Dynamic RTS rally-point reassignment mid-march
    ff.compute_dijkstra(goals_phase2);
    ff.build_flow_vectors(goals_phase2);
    sim.arrived.fill(0);

    for _tick in 0..90 {
        sim.step(&ff, goals_phase2, 0.08);
    }

    let mut summary = Vec::with_capacity(NUM_UNITS * 2 + 16);
    for i in 0..NUM_UNITS {
        summary.push((sim.px[i] * 100.0) as i32);
        summary.push((sim.py[i] * 100.0) as i32);
    }
    let arrived_cnt: i32 = sim.arrived.iter().map(|&a| a as i32).sum();
    summary.push(arrived_cnt);
    summary.push((ff.integration[32 * field::GRID_W + 32] & 0x7FFF_FFFF) as i32);

    let bytes = unsafe {
        core::slice::from_raw_parts(
            summary.as_ptr() as *const u8,
            summary.len() * core::mem::size_of::<i32>(),
        )
    };
    xxh64(bytes, seed)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let h0 = run_scenario(0, &[(55, 16), (55, 47)], &[(56, 32)], 0x464C_4F57_0001);
    let h1 = run_scenario(1, &[(54, 14), (54, 48)], &[(48, 30)], 0x464C_4F57_0002);
    let h2 = run_scenario(2, &[(32, 32)], &[(52, 52)], 0x464C_4F57_0003);
    h0 ^ h1.rotate_left(21) ^ h2.rotate_left(43)
}
