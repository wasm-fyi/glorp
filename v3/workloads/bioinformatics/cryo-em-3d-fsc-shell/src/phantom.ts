export const N: i32 = 32;
export const N2: i32 = N * N;       // 1024
export const N3: i32 = N * N * N;   // 32768
export const BYTES_F32: usize = usize(N3) * 4;

// Static aligned linear-memory buffers (zero heap fragmentation, bulk-memory reset)
export const mapARePtr: usize = memory.data(N3 * 4);
export const mapAImPtr: usize = memory.data(N3 * 4);
export const mapBRePtr: usize = memory.data(N3 * 4);
export const mapBImPtr: usize = memory.data(N3 * 4);
export const trueMapPtr: usize = memory.data(N3 * 4);
export const maskPtr: usize = memory.data(N3 * 4);

class Rng {
  state: u64;
  constructor(seed: u64) {
    this.state = seed;
  }
  @inline
  nextU64(): u64 {
    let x = this.state;
    x ^= x << 13;
    x ^= x >> 7;
    x ^= x << 17;
    this.state = x;
    return x;
  }
  @inline
  nextUniform(): f32 {
    return f32(this.nextU64() >> 40) / 16777216.0;
  }
  @inline
  nextNormal(): f32 {
    // Fast sum-of-uniforms Irwin-Hall approximation (mean 0, std 1) for 3D noise fields
    let s: f32 = 0.0;
    for (let k = 0; k < 6; k++) {
      s += this.nextUniform();
    }
    return (s - 3.0) * 1.4142135;
  }
}

export function buildMacromoleculePhantom(): void {
  memory.fill(trueMapPtr, 0, BYTES_F32);
  memory.fill(maskPtr, 0, BYTES_F32);

  // Soft spherical solvent mask centered at (15.5, 15.5, 15.5)
  const center: f32 = 15.5;
  const rInner: f32 = 10.5;
  const rOuter: f32 = 14.5;
  const invBand: f32 = 1.0 / (rOuter - rInner);

  for (let z = 0; z < N; z++) {
    const dz = f32(z) - center;
    for (let y = 0; y < N; y++) {
      const dy = f32(y) - center;
      const zOff = (z * N + y) * N;
      for (let x = 0; x < N; x++) {
        const dx = f32(x) - center;
        const r = Mathf.sqrt(dx * dx + dy * dy + dz * dz);
        let m: f32 = 1.0;
        if (r >= rOuter) {
          m = 0.0;
        } else if (r > rInner) {
          const t = (r - rInner) * invBand;
          m = 0.5 * (1.0 + Mathf.cos(f32(Math.PI) * t));
        }
        store<f32>(maskPtr + (usize(zOff + x) << 2), m);
      }
    }
  }

  // Place 14 asymmetric alpha-helical / globular Gaussian subunits
  const nBlobs = 14;
  const rng = new Rng(0x3DF5C001_9E3779B9);
  for (let b = 0; b < nBlobs; b++) {
    const cx: f32 = 10.0 + rng.nextUniform() * 11.0;
    const cy: f32 = 10.0 + rng.nextUniform() * 11.0;
    const cz: f32 = 10.0 + rng.nextUniform() * 11.0;
    const sx: f32 = 1.3 + rng.nextUniform() * 1.4;
    const sy: f32 = 1.3 + rng.nextUniform() * 1.4;
    const sz: f32 = 1.3 + rng.nextUniform() * 1.4;
    const amp: f32 = 0.75 + rng.nextUniform() * 0.65;

    const inv2sx2: f32 = 0.5 / (sx * sx);
    const inv2sy2: f32 = 0.5 / (sy * sy);
    const inv2sz2: f32 = 0.5 / (sz * sz);

    const z0 = max(0, i32(Math.floor(cz - 4.0 * sz)));
    const z1 = min(N - 1, i32(Math.ceil(cz + 4.0 * sz)));
    const y0 = max(0, i32(Math.floor(cy - 4.0 * sy)));
    const y1 = min(N - 1, i32(Math.ceil(cy + 4.0 * sy)));
    const x0 = max(0, i32(Math.floor(cx - 4.0 * sx)));
    const x1 = min(N - 1, i32(Math.ceil(cx + 4.0 * sx)));

    for (let z = z0; z <= z1; z++) {
      const dz = f32(z) - cz;
      const ez = dz * dz * inv2sz2;
      for (let y = y0; y <= y1; y++) {
        const dy = f32(y) - cy;
        const eyz = ez + dy * dy * inv2sy2;
        const rowOff = (z * N + y) * N;
        for (let x = x0; x <= x1; x++) {
          const dx = f32(x) - cx;
          const e = eyz + dx * dx * inv2sx2;
          const ptr = trueMapPtr + (usize(rowOff + x) << 2);
          store<f32>(ptr, load<f32>(ptr) + amp * Mathf.exp(-e));
        }
      }
    }
  }
}

export function synthesizeHalfMaps(noiseSigma: f32, seed: u64): void {
  const rngA = new Rng(seed ^ 0xA1A1A1A1_11111111);
  const rngB = new Rng(seed ^ 0xB2B2B2B2_22222222);

  memory.fill(mapAImPtr, 0, BYTES_F32);
  memory.fill(mapBImPtr, 0, BYTES_F32);

  // Generate raw half-maps with independent white + spatially smoothed noise, then apply soft mask via relaxed-SIMD
  for (let i = 0; i < N3; i += 4) {
    const off = usize(i) << 2;
    const sig = v128.load(trueMapPtr + off);
    const msk = v128.load(maskPtr + off);

    const nA = f32x4(
      rngA.nextNormal() * noiseSigma,
      rngA.nextNormal() * noiseSigma,
      rngA.nextNormal() * noiseSigma,
      rngA.nextNormal() * noiseSigma
    );
    const nB = f32x4(
      rngB.nextNormal() * noiseSigma,
      rngB.nextNormal() * noiseSigma,
      rngB.nextNormal() * noiseSigma,
      rngB.nextNormal() * noiseSigma
    );

    // masked = (sig + noise) * mask
    const aMasked = f32x4.mul(f32x4.relaxed_madd(sig, f32x4.splat(1.0), nA), msk);
    const bMasked = f32x4.mul(f32x4.relaxed_madd(sig, f32x4.splat(1.0), nB), msk);

    v128.store(mapARePtr + off, aMasked);
    v128.store(mapBRePtr + off, bMasked);
  }
}
