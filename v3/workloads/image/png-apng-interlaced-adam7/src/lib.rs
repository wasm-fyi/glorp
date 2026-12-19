mod adam7;
mod apng_synth;
mod compositor;
mod png_chunks;
mod slab_ffi;
mod unfilter;

use crate::apng_synth::build_test_apng;
use crate::compositor::decode_and_composite_apng;
use crate::slab_ffi::slab_reset;
use xxhash_rust::xxh3::xxh3_64;

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    unsafe {
        slab_reset();
    }

    let synth = build_test_apng();
    let decoded = match decode_and_composite_apng(&synth.bytes) {
        Ok(d) => d,
        Err(_) => return 0xDEAD_0001_0000_0001,
    };

    if decoded.frames.len() != synth.expected_frames.len() {
        return 0xDEAD_0002_0000_0000 | (decoded.frames.len() as u64);
    }

    let mut summary = Vec::with_capacity(64);
    summary.extend_from_slice(&(decoded.width as u32).to_le_bytes());
    summary.extend_from_slice(&(decoded.height as u32).to_le_bytes());
    summary.extend_from_slice(&(decoded.num_frames as u32).to_le_bytes());
    summary.extend_from_slice(&(decoded.total_adam7_passes as u32).to_le_bytes());
    summary.extend_from_slice(&decoded.slab_digest.to_le_bytes());
    summary.extend_from_slice(&xxh3_64(&synth.bytes).to_le_bytes());

    for (idx, (got, exp)) in decoded
        .frames
        .iter()
        .zip(synth.expected_frames.iter())
        .enumerate()
    {
        if got != exp {
            return 0xDEAD_0003_0000_0000 | (idx as u64);
        }
        summary.extend_from_slice(&xxh3_64(got).to_le_bytes());
    }

    xxh3_64(&summary)
}
