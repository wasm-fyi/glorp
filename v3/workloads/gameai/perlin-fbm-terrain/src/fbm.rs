use crate::perlin::Perlin3D;

#[link(wasm_import_module = "env")]
extern "C" {
    fn terrain_fbm_combine4(
        oct_ptr: *const [f32; 4],
        amp_ptr: *const f32,
        num_oct: u32,
        out_ptr: *mut [f32; 4],
    );
    pub fn terrain_classify_biome(elev: f32, moist: f32, slope: f32) -> i32;
}

pub struct FbmParams {
    pub octaves: usize,
    pub base_freq: f32,
    pub lacunarity: f32,
    pub gain: f32,
}

/// Evaluates 4 adjacent horizontal points using multi-octave fBm via the Wasm 3.0 tail-call combiner.
pub fn fbm_2d_slice4(
    noise: &Perlin3D,
    x0: f32,
    dx: f32,
    y: f32,
    z_slice: f32,
    params: &FbmParams,
) -> [f32; 4] {
    let oct_count = params.octaves.min(8);
    let mut oct_samples = [[0.0f32; 4]; 8];
    let mut amps = [0.0f32; 8];

    let mut freq = params.base_freq;
    let mut amp = 1.0f32;
    let mut amp_sum = 0.0f32;

    for o in 0..oct_count {
        oct_samples[o] = noise.noise3_4x(
            x0 * freq,
            dx * freq,
            y * freq,
            z_slice + (o as f32) * 17.31,
        );
        amps[o] = amp;
        amp_sum += amp;
        freq *= params.lacunarity;
        amp *= params.gain;
    }

    let mut combined = [0.0f32; 4];
    unsafe {
        terrain_fbm_combine4(
            oct_samples.as_ptr(),
            amps.as_ptr(),
            oct_count as u32,
            &mut combined as *mut [f32; 4],
        );
    }

    let inv = 1.0 / amp_sum.max(1e-6);
    [
        combined[0] * inv,
        combined[1] * inv,
        combined[2] * inv,
        combined[3] * inv,
    ]
}

/// Ridged multifractal 4-wide evaluation for mountain ridges and river valleys.
pub fn ridged_2d_slice4(
    noise: &Perlin3D,
    x0: f32,
    dx: f32,
    y: f32,
    z_slice: f32,
    params: &FbmParams,
) -> [f32; 4] {
    let oct_count = params.octaves.min(8);
    let mut oct_samples = [[0.0f32; 4]; 8];
    let mut amps = [0.0f32; 8];

    let mut freq = params.base_freq;
    let mut amp = 1.0f32;
    let mut amp_sum = 0.0f32;

    for o in 0..oct_count {
        let raw = noise.noise3_4x(
            x0 * freq,
            dx * freq,
            y * freq,
            z_slice + (o as f32) * 9.73,
        );
        for lane in 0..4 {
            let r = 1.0 - raw[lane].abs();
            oct_samples[o][lane] = r * r;
        }
        amps[o] = amp;
        amp_sum += amp;
        freq *= params.lacunarity;
        amp *= params.gain;
    }

    let mut combined = [0.0f32; 4];
    unsafe {
        terrain_fbm_combine4(
            oct_samples.as_ptr(),
            amps.as_ptr(),
            oct_count as u32,
            &mut combined as *mut [f32; 4],
        );
    }

    let inv = 1.0 / amp_sum.max(1e-6);
    [
        combined[0] * inv,
        combined[1] * inv,
        combined[2] * inv,
        combined[3] * inv,
    ]
}

/// 3D volumetric cave density (cheese + spaghetti tunnel intersection).
pub fn cave_density_4x(
    noise_a: &Perlin3D,
    noise_b: &Perlin3D,
    x0: f32,
    dx: f32,
    y: f32,
    z: f32,
) -> [f32; 4] {
    let n1 = noise_a.noise3_4x(x0 * 0.085, dx * 0.085, y * 0.085, z * 0.11);
    let n2 = noise_b.noise3_4x(x0 * 0.16, dx * 0.16, y * 0.16, z * 0.19);
    let mut out = [0.0f32; 4];
    for lane in 0..4 {
        // Spaghetti tunnel factor: near 0 in both noise fields carves a tunnel
        let tunnel = n1[lane] * n1[lane] + n2[lane] * n2[lane];
        out[lane] = tunnel;
    }
    out
}
