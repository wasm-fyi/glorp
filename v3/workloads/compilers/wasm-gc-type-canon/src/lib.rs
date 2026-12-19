mod canon;
mod emit_modules;

use canon::CanonRegistry;
use emit_modules::build_test_modules;
use xxhash_rust::xxh64::xxh64;

#[link(wasm_import_module = "gc_canon")]
extern "C" {
    fn verify_canon_dag(nodes_ptr: u32, n_nodes: u32, queries_ptr: u32, n_queries: u32) -> u64;
}

#[no_mangle]
pub extern "C" fn benchmark() -> u32 {
    let mods = build_test_modules();
    let mut reg = CanonRegistry::new();
    let mut mod_maps = Vec::with_capacity(mods.len());

    for m in &mods {
        mod_maps.push(reg.ingest_module(m));
    }
    reg.build_euler_tour();

    // Check cross-module canonicalization invariant:
    // Module A[0..3] must equal Module B[1..4], and Module C(even)[0..1] == Module A[0..1]!
    let iso_ok = mod_maps[0][0] == mod_maps[1][1]
        && mod_maps[0][1] == mod_maps[1][2]
        && mod_maps[0][2] == mod_maps[1][3]
        && mod_maps[0][3] == mod_maps[1][4]
        && mod_maps[2][0] == mod_maps[0][0]
        && mod_maps[3][0] != mod_maps[0][0];

    if !iso_ok || reg.sub_checks_fail != 0 {
        let mut code = 0xBAD00000u32;
        if mod_maps[0][0] != mod_maps[1][1] { code |= 1 << 0; }
        if mod_maps[0][1] != mod_maps[1][2] { code |= 1 << 1; }
        if mod_maps[0][2] != mod_maps[1][3] { code |= 1 << 2; }
        if mod_maps[0][3] != mod_maps[1][4] { code |= 1 << 3; }
        if mod_maps[2][0] != mod_maps[0][0] { code |= 1 << 4; }
        if mod_maps[3][0] == mod_maps[0][0] { code |= 1 << 5; }
        if reg.sub_checks_fail != 0 { code |= 1 << 6; }
        return code;
    }

    // Pack canonical DAG nodes & subtype queries for WasmGC runtime verification
    let mut nodes_buf: Vec<i32> = Vec::with_capacity(reg.types.len() * 5);
    for t in &reg.types {
        nodes_buf.push(t.hash as i32);
        nodes_buf.push(t.tin);
        nodes_buf.push(t.tout);
        nodes_buf.push(if t.is_final { 1 } else { 0 });
        nodes_buf.push(t.super_id.map(|s| s as i32).unwrap_or(-1));
    }

    let n = reg.types.len() as u32;
    let mut queries_buf: Vec<i32> = Vec::new();
    let mut rust_mask: u64 = 0;
    let mut q_idx = 0u32;
    for sub in 0..n {
        for sup in 0..n {
            if reg.is_sub_o1(sub, sup) || ((sub ^ sup) & 3 == 0) {
                queries_buf.push(sub as i32);
                queries_buf.push(sup as i32);
                if reg.is_sub_o1(sub, sup) {
                    rust_mask ^= 1u64 << (q_idx & 63);
                }
                q_idx += 1;
            }
        }
    }

    let gc_digest = unsafe {
        verify_canon_dag(
            nodes_buf.as_ptr() as u32,
            n,
            queries_buf.as_ptr() as u32,
            q_idx,
        )
    };

    let stats = [
        reg.total_raw_types,
        reg.deduplicated_types,
        reg.types.len() as u32,
        reg.sub_checks_ok,
        q_idx,
    ];
    let mut raw = [0u8; 20];
    for (i, v) in stats.iter().enumerate() {
        raw[i * 4..(i + 1) * 4].copy_from_slice(&v.to_le_bytes());
    }
    let h = xxh64(&raw, gc_digest ^ rust_mask);
    (h ^ (h >> 32)) as u32
}
