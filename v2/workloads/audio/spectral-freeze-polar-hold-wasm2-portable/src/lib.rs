mod freeze;

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let st = freeze::run_spectral_freeze();

    // Invariants: frozen timbral snapshot must sustain steady energy without decay/blowup
    if !st.frozen_rms.is_finite()
        || st.frozen_rms < 0.05
        || st.rms_drift_ratio < 0.65
        || st.rms_drift_ratio > 1.45
        || !st.spectral_centroid_hz.is_finite()
        || st.spectral_centroid_hz < 150.0
    {
        return 0;
    }

    let mut h = st.checksum;
    h = (h ^ ((st.frozen_rms * 10000.0) as i64 as u64)).wrapping_mul(1099511628211);
    h = (h ^ ((st.rms_drift_ratio * 10000.0) as i64 as u64)).wrapping_mul(1099511628211);
    h = (h ^ ((st.spectral_centroid_hz * 100.0) as i64 as u64)).wrapping_mul(1099511628211);
    h
}
