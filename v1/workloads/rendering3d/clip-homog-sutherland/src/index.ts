import {
  OUT_NDC_PTR,
  RING_A_PTR,
  STRIDE_BYTES,
  W_EPS,
  clipTriangleHomogeneous,
  setVertex,
} from "./clip";

@inline
function fnv1a64u32(h: u64, v: u32): u64 {
  for (let s: u32 = 0; s < 32; s += 8) {
    h ^= <u64>((v >> s) & 0xff);
    h *= 1099511628211;
  }
  return h;
}

@inline
function quantizeF32(x: f32, scale: f32): u32 {
  let v = x * scale;
  if (v > 2147480000.0) v = 2147480000.0;
  if (v < -2147480000.0) v = -2147480000.0;
  return <u32>(<i32>Mathf.round(v));
}

function verifyClipperInvariants(): bool {
  // 1. Triangle crossing w = 0 singularity: (-0.5,-0.5,-0.5,-0.5) to (0.5,0.5,0.5,1.5)
  setVertex(RING_A_PTR, 0, -0.5, -0.5, -0.5, -0.5, 0.0, 0.0, 1.0, 0.0, 0.0);
  setVertex(RING_A_PTR, 1, 0.4, -0.2, 0.1, 1.2, 1.0, 0.0, 0.0, 1.0, 0.0);
  setVertex(RING_A_PTR, 2, -0.2, 0.6, 0.3, 1.6, 0.0, 1.0, 0.0, 0.0, 1.0);
  const c1 = clipTriangleHomogeneous();
  if (c1 < 3) return false;
  for (let i: i32 = 0; i < c1; i++) {
    const p = OUT_NDC_PTR + <usize>(i * STRIDE_BYTES);
    const nx = load<f32>(p);
    const ny = load<f32>(p + 4);
    const nz = load<f32>(p + 8);
    const w = load<f32>(p + 12);
    if (w < W_EPS * 0.98) return false;
    if (Mathf.abs(nx) > 1.001 || Mathf.abs(ny) > 1.001 || Mathf.abs(nz) > 1.001) return false;
  }

  // 2. Large frustum-spanning triangle clipped against all 4 X/Y corners -> >= 5-gon
  setVertex(RING_A_PTR, 0, -2.5, -2.5, 0.2, 1.0, 0.0, 0.0, 1.0, 0.2, 0.1);
  setVertex(RING_A_PTR, 1, 2.5, -2.5, 0.2, 1.0, 1.0, 0.0, 0.2, 1.0, 0.1);
  setVertex(RING_A_PTR, 2, 0.0, 2.5, 0.2, 1.0, 0.5, 1.0, 0.1, 0.2, 1.0);
  const c2 = clipTriangleHomogeneous();
  if (c2 < 5) return false;

  // 3. Strictly behind camera (all w < 0) -> must return 0
  setVertex(RING_A_PTR, 0, 0.0, 0.0, -1.0, -0.5, 0.0, 0.0, 1.0, 1.0, 1.0);
  setVertex(RING_A_PTR, 1, 0.5, 0.0, -1.0, -0.8, 1.0, 0.0, 1.0, 1.0, 1.0);
  setVertex(RING_A_PTR, 2, 0.0, 0.5, -1.0, -0.2, 0.0, 1.0, 1.0, 1.0, 1.0);
  if (clipTriangleHomogeneous() != 0) return false;

  return true;
}

export function benchmark(): u64 {
  if (!verifyClipperInvariants()) {
    return 0xDEAD0001;
  }

  let hash: u64 = 14695981039346656037;
  let totalClippedTris: i32 = 0;
  let totalClippedVerts: i32 = 0;
  let rng: u32 = 0x517CC1B7;

  // 4 camera passes * 480 clip-space triangles = 1,920 triangles exercising
  // w<=0 near-plane cuts, frustum corners, trivial accepts, and trivial rejects
  for (let pass: i32 = 0; pass < 4; pass++) {
    const yaw: f32 = <f32>pass * 0.78539816;
    const cy = Mathf.cos(yaw);
    const sy = Mathf.sin(yaw);

    for (let t: i32 = 0; t < 480; t++) {
      // Deterministic view-clip triangle generator
      for (let v: i32 = 0; v < 3; v++) {
        rng = rng * 1664525 + 1013904223;
        const rx: f32 = (<f32>(<i32>(rng >> 16) & 1023) / 512.0 - 1.0) * 2.4;
        rng = rng * 1664525 + 1013904223;
        const ry: f32 = (<f32>(<i32>(rng >> 16) & 1023) / 512.0 - 1.0) * 2.4;
        rng = rng * 1664525 + 1013904223;
        const rz: f32 = (<f32>(<i32>(rng >> 16) & 1023) / 512.0 - 0.85) * 2.6;

        // Rotate in XZ and project with perspective w = z_cam
        const xCam = rx * cy - rz * sy;
        const zCam = rx * sy + rz * cy + 0.55;
        const xClip = xCam * 1.45;
        const yClip = ry * 1.85;
        const wClip = zCam;
        const zClip = (zCam - 0.35) * 1.15 - wClip * 0.25;

        const u = <f32>(v & 1);
        const vv = <f32>((v >> 1) & 1);
        const r: f32 = 0.2 + 0.25 * <f32>v;
        const g: f32 = 0.8 - 0.2 * <f32>v;
        const b: f32 = 0.35 + 0.15 * <f32>((t + v) & 3);
        setVertex(RING_A_PTR, v, xClip, yClip, zClip, wClip, u, vv, r, g, b);
      }

      const nVerts = clipTriangleHomogeneous();
      if (nVerts >= 3) {
        totalClippedVerts += nVerts;
        totalClippedTris += nVerts - 2;
        for (let i: i32 = 0; i < nVerts; i++) {
          const p = OUT_NDC_PTR + <usize>(i * STRIDE_BYTES);
          const nx = load<f32>(p);
          const ny = load<f32>(p + 4);
          const nz = load<f32>(p + 8);
          const w = load<f32>(p + 12);
          if (w < W_EPS * 0.98 || Mathf.abs(nx) > 1.002 || Mathf.abs(ny) > 1.002 || Mathf.abs(nz) > 1.002) {
            return 0xDEAD0002;
          }
          hash = fnv1a64u32(hash, quantizeF32(nx, 65536.0));
          hash = fnv1a64u32(hash, quantizeF32(ny, 65536.0));
          hash = fnv1a64u32(hash, quantizeF32(nz, 65536.0));
          hash = fnv1a64u32(hash, quantizeF32(load<f32>(p + 16), 16384.0));
          hash = fnv1a64u32(hash, quantizeF32(load<f32>(p + 24), 4096.0));
        }
      }
      hash = fnv1a64u32(hash, <u32>nVerts);
    }
  }

  if (totalClippedTris < 400 || totalClippedVerts < 1200) {
    return 0xDEAD0003;
  }

  return hash;
}
