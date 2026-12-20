mod eskf;
mod sim;

use eskf::run_eskf_sequence;
use nalgebra::Vector3;
use sim::generate_drone_flight;
use xxhash_rust::xxh3::xxh3_64;

#[inline]
fn clamp_sat_i32(x: f64, scale: f64) -> i32 {
    (x * scale).round() as i32
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let dt = 0.005; // 200 Hz IMU
    let mag_world = Vector3::new(0.42, 0.08, -0.90).normalize();
    let samples = generate_drone_flight(500, dt, mag_world);

    let (eskf, nis_sum) = run_eskf_sequence(&samples, dt, mag_world);

    let trace_p: f64 = (0..15).map(|i| eskf.cov[(i, i)]).sum();
    let q_coeffs = eskf.q.quaternion().coords;

    let quantized: [i32; 16] = [
        clamp_sat_i32(eskf.p.x, 10000.0),
        clamp_sat_i32(eskf.p.y, 10000.0),
        clamp_sat_i32(eskf.p.z, 10000.0),
        clamp_sat_i32(eskf.v.x, 10000.0),
        clamp_sat_i32(eskf.v.y, 10000.0),
        clamp_sat_i32(eskf.v.z, 10000.0),
        clamp_sat_i32(q_coeffs.x, 100000.0),
        clamp_sat_i32(q_coeffs.y, 100000.0),
        clamp_sat_i32(q_coeffs.z, 100000.0),
        clamp_sat_i32(q_coeffs.w, 100000.0),
        clamp_sat_i32(eskf.bg.x, 100000.0),
        clamp_sat_i32(eskf.bg.y, 100000.0),
        clamp_sat_i32(eskf.ba.x, 100000.0),
        clamp_sat_i32(eskf.ba.y, 100000.0),
        clamp_sat_i32(trace_p, 10000.0),
        clamp_sat_i32(nis_sum, 1000.0),
    ];

    let mut bytes = [0u8; 64];
    for (idx, val) in quantized.iter().enumerate() {
        bytes[idx * 4..idx * 4 + 4].copy_from_slice(&val.to_le_bytes());
    }
    xxh3_64(&bytes)
}
