import "./abort";
import { buildCycleC5, buildSparseExpander, buildToroidalGrid, buildWeightedComplete } from "./graphs";
import { MAT_Z, matOff } from "./linalg";
import { solveMaxCutSdp } from "./sdp_admm";

@inline
function mix64(h: u64, v: u64): u64 {
  let x = h ^ v;
  x *= 1099511628211;
  return x;
}

@inline
function roundU64(v: f64): u64 {
  return <u64>(<i64>Math.round(v));
}

export function benchmark(): u64 {
  let h: u64 = 14695981039346656037;

  // 1. Self-check on C_5: exact GW SDP relaxation = 4.5225425, exact Max-Cut = 4.0
  {
    const n = buildCycleC5();
    const res = solveMaxCutSdp(n, 200, 1e-4);
    if (Math.abs(res.sdpBound - 4.5225424859) > 2e-2 || res.bestCut < 3.99 || res.bestCut > res.sdpBound + 1e-2) {
      return 0xDEAD0001;
    }
    h = mix64(h, roundU64(res.sdpBound * 1e6));
    h = mix64(h, roundU64(res.bestCut * 1e4));
    h = mix64(h, <u64>res.iters);
  }

  // 2. Weighted K_12
  {
    const n = buildWeightedComplete(12, 0x123456789ABCDEF0);
    const res = solveMaxCutSdp(n, 160, 1e-4);
    if (res.primRes > 1e-2 || res.bestCut > res.sdpBound + 5e-2) return 0xDEAD0002;
    h = mix64(h, roundU64(res.sdpBound * 1e6));
    h = mix64(h, roundU64(res.bestCut * 1e4));
    for (let i: i32 = 0; i < n; i += 3) {
      h = mix64(h, roundU64(load<f64>(MAT_Z + matOff(i, (i + 1) % n)) * 1e5));
    }
  }

  // 3. Sparse 4-regular expander (n=18)
  {
    const n = buildSparseExpander(18, 0xCAFEBABE11223344);
    const res = solveMaxCutSdp(n, 260, 2e-4);
    if (res.primRes > 3e-2 || res.bestCut > res.sdpBound + 5e-2) return 0xDEAD0003;
    h = mix64(h, roundU64(res.sdpBound * 1e6));
    h = mix64(h, roundU64(res.bestCut * 1e4));
    h = mix64(h, <u64>res.iters);
  }

  // 4. Toroidal Ising grid 4x6 (n=24)
  {
    const n = buildToroidalGrid(4, 6, 0xDEADBEEF55667788);
    const res = solveMaxCutSdp(n, 220, 3e-4);
    if (res.primRes > 3e-2 || res.bestCut > res.sdpBound + 5e-2) return 0xDEAD0004;
    h = mix64(h, roundU64(res.sdpBound * 1e6));
    h = mix64(h, roundU64(res.bestCut * 1e4));
    for (let i: i32 = 0; i < n; i += 4) {
      h = mix64(h, roundU64(load<f64>(MAT_Z + matOff(i, (i + 5) % n)) * 1e5));
    }
  }

  // 5. Weighted dense K_28
  {
    const n = buildWeightedComplete(28, 0x0F1E2D3C4B5A6978);
    const res = solveMaxCutSdp(n, 180, 3e-4);
    if (res.primRes > 5e-2 || res.bestCut > res.sdpBound + 1e-1) return 0xDEAD0005;
    h = mix64(h, roundU64(res.sdpBound * 1e6));
    h = mix64(h, roundU64(res.bestCut * 1e4));
    h = mix64(h, <u64>res.iters);
  }

  return h;
}
