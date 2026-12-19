mod protocol;
mod record_batch;
mod varint;
mod workload;

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    workload::run_kafka_benchmark()
}
