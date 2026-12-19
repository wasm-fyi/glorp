mod cluster;
mod config;
mod node;
mod rpc;
mod state_machine;
mod storage_ffi;

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    cluster::run_raft_joint_consensus_benchmark()
}
