import "./abort";
import {
  PluginHook,
  hookIngressRateLimit,
  hookIngressNormalize,
  hookIngressXorMask,
  hookTransformCrcFold,
  hookTransformFeistelRound,
  hookTransformByteSwap,
  hookGuardParityCheck,
  hookGuardBoundsClamp,
  hookGuardChecksumTag,
  hookDispatchHashRoute,
  hookDispatchPriorityBucket,
  hookDispatchAuditLog,
} from "./plugins";
import {
  MAX_SLOTS,
  resetRegistry,
  registerPlugin,
  hotSwapPlugin,
  setSlotEnabled,
  dispatchSlot,
  snapshotRegistry,
  rollbackRegistry,
  dispatchStageChain,
  getSlotGeneration,
  getSlotCalls,
  getSlotNullHits,
  getSlotLastResult,
} from "./registry";

@inline
function fnv1a64(h: u64, v: u64): u64 {
  return (h ^ v) * 1099511628211;
}

function selectPluginByIndex(idx: i32): PluginHook | null {
  switch (idx) {
    case 0: return hookIngressRateLimit;
    case 1: return hookIngressNormalize;
    case 2: return hookIngressXorMask;
    case 3: return hookTransformCrcFold;
    case 4: return hookTransformFeistelRound;
    case 5: return hookTransformByteSwap;
    case 6: return hookGuardParityCheck;
    case 7: return hookGuardBoundsClamp;
    case 8: return hookGuardChecksumTag;
    case 9: return hookDispatchHashRoute;
    case 10: return hookDispatchPriorityBucket;
    case 11: return hookDispatchAuditLog;
    default: return null;
  }
}

function runRegistryKAT(): bool {
  resetRegistry();

  // Register slot 0 and hot-swap it, then test null-guard safety
  registerPlugin(0, hookIngressXorMask, 0, 10, 0x1234);
  const r0 = dispatchSlot(0, 0xCAFEBABE, 0x05);
  if (getSlotCalls(0) != 1 || getSlotGeneration(0) != 1) return false;

  const gen2 = hotSwapPlugin(0, hookTransformByteSwap);
  if (gen2 != 2) return false;
  const r1 = dispatchSlot(0, r0, 0x07);
  if (getSlotCalls(0) != 2 || r1 == r0) return false;

  // Snapshot before clearing slot 0 to null
  snapshotRegistry();
  hotSwapPlugin(0, null);
  const rNull = dispatchSlot(0, 0x11223344, 0);
  if (rNull != (0x11223344 ^ 0x00FF00FF) || getSlotNullHits(0) != 1) return false;

  // Rollback via memory.copy and confirm slot 0 is restored cleanly
  rollbackRegistry();
  if (getSlotGeneration(0) != 2 || getSlotNullHits(0) != 0) return false;
  const r2 = dispatchSlot(0, 0x11223344, 0x03);
  if (getSlotCalls(0) != 3 || r2 == 0) return false;

  return true;
}

export function benchmark(): u64 {
  if (!runRegistryKAT()) return 0xDEAD0001;

  resetRegistry();
  let h: u64 = 14695981039346656037;

  // Populate 32 plugin slots across 4 stages (leaving 32 sparse slots initially null)
  for (let s: i32 = 0; s < 32; s++) {
    const stage: u32 = <u32>(s & 3);
    const pluginIdx = <i32>stage * 3 + (s % 3);
    const hook = selectPluginByIndex(pluginIdx);
    registerPlugin(s, hook, stage, <u32>(100 - s * 2), <u32>(0x1000 + s * 97));
  }
  snapshotRegistry();

  // Simulate 512 packets flowing through the 4-stage hot-swappable plugin pipeline
  let rng: u64 = 0x5566778899AABBCC;
  let pkt: u32 = 0x13572468;

  for (let step: i32 = 0; step < 512; step++) {
    rng += 0x9E3779B97F4A7C15;
    let z = rng;
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
    z = z ^ (z >> 31);

    const flags: u32 = <u32>(z & 0xFFFF);

    // Periodically hot-swap plugins, toggle slots, or null-out & restore via snapshot
    if ((step & 15) == 7) {
      const slot = <i32>((z >> 16) % 48); // includes sparse null slots 32..47
      const newIdx = <i32>((z >> 24) % 14); // 12 or 13 yields null!
      hotSwapPlugin(slot, selectPluginByIndex(newIdx));
    }
    if ((step & 31) == 19) {
      const slot = <i32>((z >> 32) & 31);
      setSlotEnabled(slot, (z & 1) == 0);
    }
    if (step == 256) {
      // Snapshot mid-run state, test fault injection + rollback
      snapshotRegistry();
      hotSwapPlugin(1, null);
      const faultOut = dispatchSlot(1, pkt, flags);
      h = fnv1a64(h, faultOut);
      rollbackRegistry();
    }

    // Dispatch all 4 pipeline stages in priority order
    for (let st: u32 = 0; st < 4; st++) {
      pkt = dispatchStageChain(st, pkt, flags ^ st);
    }
    // Also probe direct slot dispatch (may hit null-guard safely!)
    const probeSlot = <i32>((z >> 40) & 63);
    pkt = dispatchSlot(probeSlot, pkt, flags);

    h = fnv1a64(h, pkt);
  }

  // Fold full registry telemetry across all 64 slots into checksum
  for (let s: i32 = 0; s < MAX_SLOTS; s++) {
    h = fnv1a64(h, getSlotGeneration(s));
    h = fnv1a64(h, getSlotCalls(s));
    h = fnv1a64(h, getSlotNullHits(s));
    h = fnv1a64(h, getSlotLastResult(s));
  }

  return h;
}
