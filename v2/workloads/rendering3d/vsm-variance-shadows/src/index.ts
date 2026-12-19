import "./abort";
import {
  buildReceiverSurface,
  evaluateChebyshevShadows,
} from "./chebyshev";
import {
  buildMomentsFromDepth,
  clearDepthBuffer,
  DEPTH_PTR,
  M1_PTR,
  M2_PTR,
  RECEIVER_Z_PTR,
  renderBlockerScene,
  SHADED_RGBA_PTR,
  SHADOW_VIS_PTR,
  SM_RES,
  SM_TEXELS,
} from "./shadow_render";
import { prefilterVarianceMoments } from "./vsm_filter";

@inline
function mix64(h: u64, v: u64): u64 {
  h ^= v;
  h *= 1099511628211;
  h ^= h >> 33;
  return h;
}

// Verify Chebyshev occlusion invariants: unoccluded=1.0, umbra~=0.0, penumbra monotonic across edge.
function verifyVsmInvariants(): u32 {
  // 1. Half-plane blocker step at x = 128: z = 0.25 (left) vs z = 0.90 (right)
  for (let y: i32 = 0; y < SM_RES; y++) {
    const rowOff: usize = <usize>y * <usize>SM_RES;
    for (let x: i32 = 0; x < SM_RES; x++) {
      const ptr = (rowOff + <usize>x) * 4;
      const z: f32 = x < 128 ? 0.25 : 0.90;
      store<f32>(DEPTH_PTR + ptr, z);
      store<f32>(RECEIVER_Z_PTR + ptr, 0.55);
    }
  }
  buildMomentsFromDepth();
  prefilterVarianceMoments(2);
  evaluateChebyshevShadows(0.00002, 0.15);

  // Far inside umbra (x = 40, y = 128): t=0.55 > mu=0.25 with zero variance -> visibility ~0
  const umbraVis = load<f32>(SHADOW_VIS_PTR + (<usize>128 * <usize>SM_RES + 40) * 4);
  // Far in lit region (x = 220, y = 128): t=0.55 <= mu=0.90 -> visibility == 1.0
  const litVis = load<f32>(SHADOW_VIS_PTR + (<usize>128 * <usize>SM_RES + 220) * 4);
  // Penumbra edge (x = 126, y = 128) must lie strictly between umbra and lit
  const penumbraVis = load<f32>(SHADOW_VIS_PTR + (<usize>128 * <usize>SM_RES + 126) * 4);

  if (umbraVis > 0.01 || litVis < 0.99 || penumbraVis <= umbraVis || penumbraVis >= litVis) {
    return 0xDEAD0001;
  }

  // Monotonicity check across the shadow edge x = 120..136
  let prevVis: f32 = -1.0;
  for (let x: i32 = 120; x <= 136; x++) {
    const v = load<f32>(SHADOW_VIS_PTR + (<usize>128 * <usize>SM_RES + <usize>x) * 4);
    if (v + 1e-5 < prevVis) return 0xDEAD0002;
    prevVis = v;
  }

  clearDepthBuffer(1.0);
  return 0;
}

export function benchmark(): u64 {
  const err = verifyVsmInvariants();
  if (err != 0) return <u64>err;

  let digest: u64 = 14695981039346656037;

  // Run 3 frames with sweeping directional light & pre-filtered soft shadows
  for (let frame: i32 = 0; frame < 3; frame++) {
    const lightPhase: f32 = 0.25 + <f32>frame * 0.65;
    renderBlockerScene(lightPhase);
    prefilterVarianceMoments(2);
    buildReceiverSurface(0.08 * Mathf.cos(lightPhase), 0.06 * Mathf.sin(lightPhase));
    evaluateChebyshevShadows(0.00004, 0.22);

    for (let i: i32 = 0; i < SM_TEXELS; i += 8) {
      const off: usize = <usize>i * 4;
      const rgba = load<u32>(SHADED_RGBA_PTR + off);
      const m1q = <u64><u32>Mathf.round(load<f32>(M1_PTR + off) * 65535.0);
      const m2q = <u64><u32>Mathf.round(load<f32>(M2_PTR + off) * 65535.0);
      const visq = <u64><u32>Mathf.round(load<f32>(SHADOW_VIS_PTR + off) * 65535.0);
      digest = mix64(digest, <u64>rgba ^ (m1q << 16) ^ (m2q << 32) ^ (visq << 48));
    }
  }

  return digest;
}
