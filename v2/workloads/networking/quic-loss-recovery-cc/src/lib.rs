mod ack_frame;
mod congestion;
mod packet_space;
mod recovery;
mod rtt;
mod simulator;

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    simulator::run_quic_benchmark()
}
