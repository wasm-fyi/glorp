mod cuckoo_trie;
mod simd_ops;
mod workload;

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    workload::run_cuckoo_trie_workload()
}
