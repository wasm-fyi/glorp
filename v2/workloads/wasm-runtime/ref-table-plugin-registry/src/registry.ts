import { PluginHook } from "./plugins";

export const MAX_SLOTS: i32 = 64;
const SLOT_BYTES: usize = 32;
const CTX_BYTES: usize = 16;
const TOTAL_SLOT_MEM: usize = <usize>MAX_SLOTS * SLOT_BYTES;
const TOTAL_CTX_MEM: usize = <usize>MAX_SLOTS * CTX_BYTES;

// Slot record layout (32 bytes):
// +0: fnIndex (u32, 0 = null / empty slot)
// +4: generation (u32)
// +8: callCount (u32)
// +12: nullGuardHits (u32)
// +16: enabled (u32)
// +20: priority (u32)
// +24: stage (u32)
// +28: lastResult (u32)

const SLOTS_PTR: usize = memory.data(2048);
const CTX_PTR: usize = memory.data(1024);
const SNAP_SLOTS_PTR: usize = memory.data(2048);
const SNAP_CTX_PTR: usize = memory.data(1024);
const ORDER_PTR: usize = memory.data(256);

@inline
function slotAddr(slotId: i32): usize {
  return SLOTS_PTR + <usize>slotId * SLOT_BYTES;
}

@inline
function ctxAddr(slotId: i32): usize {
  return CTX_PTR + <usize>slotId * CTX_BYTES;
}

export function resetRegistry(): void {
  memory.fill(SLOTS_PTR, 0, TOTAL_SLOT_MEM);
  memory.fill(CTX_PTR, 0, TOTAL_CTX_MEM);
  memory.fill(ORDER_PTR, 0, <usize>MAX_SLOTS * 4);
}

export function registerPlugin(
  slotId: i32,
  hook: PluginHook | null,
  stage: u32,
  priority: u32,
  initSeed: u32
): bool {
  if (slotId < 0 || slotId >= MAX_SLOTS) return false;
  const sa = slotAddr(slotId);
  const ca = ctxAddr(slotId);
  const fnIdx: u32 = hook !== null ? hook.index : 0;
  const gen = load<u32>(sa, 4) + 1;
  store<u32>(sa, fnIdx, 0);
  store<u32>(sa, gen, 4);
  store<u32>(sa, 0, 8);
  store<u32>(sa, 0, 12);
  store<u32>(sa, fnIdx != 0 ? 1 : 0, 16);
  store<u32>(sa, priority, 20);
  store<u32>(sa, stage, 24);
  store<u32>(sa, 0, 28);

  memory.fill(ca, 0, CTX_BYTES);
  store<u32>(ca, initSeed, 0);
  return true;
}

export function hotSwapPlugin(slotId: i32, newHook: PluginHook | null): u32 {
  if (slotId < 0 || slotId >= MAX_SLOTS) return 0;
  const sa = slotAddr(slotId);
  const fnIdx: u32 = newHook !== null ? newHook.index : 0;
  const gen = load<u32>(sa, 4) + 1;
  store<u32>(sa, fnIdx, 0);
  store<u32>(sa, gen, 4);
  store<u32>(sa, fnIdx != 0 ? 1 : 0, 16);
  return gen;
}

export function setSlotEnabled(slotId: i32, enabled: bool): void {
  if (slotId < 0 || slotId >= MAX_SLOTS) return;
  store<u32>(slotAddr(slotId), enabled ? 1 : 0, 16);
}

export function dispatchSlot(slotId: i32, payload: u32, flags: u32): u32 {
  if (slotId < 0 || slotId >= MAX_SLOTS) return payload;
  const sa = slotAddr(slotId);
  const fnIdx = load<u32>(sa, 0);
  const enabled = load<u32>(sa, 16);

  // Null-guard wrapper: safely intercept unregistered/null or disabled funcref slots
  if (fnIdx == 0 || enabled == 0) {
    store<u32>(sa, load<u32>(sa, 12) + 1, 12);
    return payload ^ 0x00FF00FF;
  }

  const res = call_indirect<u32>(fnIdx, ctxAddr(slotId), payload, flags);
  store<u32>(sa, load<u32>(sa, 8) + 1, 8);
  store<u32>(sa, res, 28);
  return res;
}

export function snapshotRegistry(): void {
  memory.copy(SNAP_SLOTS_PTR, SLOTS_PTR, TOTAL_SLOT_MEM);
  memory.copy(SNAP_CTX_PTR, CTX_PTR, TOTAL_CTX_MEM);
}

export function rollbackRegistry(): void {
  memory.copy(SLOTS_PTR, SNAP_SLOTS_PTR, TOTAL_SLOT_MEM);
  memory.copy(CTX_PTR, SNAP_CTX_PTR, TOTAL_CTX_MEM);
}

export function buildPriorityDispatchOrder(stageFilter: u32): i32 {
  let count: i32 = 0;
  for (let i: i32 = 0; i < MAX_SLOTS; i++) {
    const sa = slotAddr(i);
    if (load<u32>(sa, 0) != 0 && load<u32>(sa, 16) != 0 && load<u32>(sa, 24) == stageFilter) {
      store<i32>(ORDER_PTR + <usize>count * 4, i);
      count++;
    }
  }
  // Insertion sort active slots by priority descending
  for (let i: i32 = 1; i < count; i++) {
    const keySlot = load<i32>(ORDER_PTR + <usize>i * 4);
    const keyPrio = load<u32>(slotAddr(keySlot), 20);
    let j = i - 1;
    while (j >= 0) {
      const prevSlot = load<i32>(ORDER_PTR + <usize>j * 4);
      if (load<u32>(slotAddr(prevSlot), 20) >= keyPrio) break;
      store<i32>(ORDER_PTR + <usize>(j + 1) * 4, prevSlot);
      j--;
    }
    store<i32>(ORDER_PTR + <usize>(j + 1) * 4, keySlot);
  }
  return count;
}

export function dispatchStageChain(stageFilter: u32, payloadIn: u32, flags: u32): u32 {
  const n = buildPriorityDispatchOrder(stageFilter);
  let val = payloadIn;
  for (let i: i32 = 0; i < n; i++) {
    const slotId = load<i32>(ORDER_PTR + <usize>i * 4);
    val = dispatchSlot(slotId, val, flags ^ <u32>i);
  }
  return val;
}

export function getSlotGeneration(slotId: i32): u32 {
  if (slotId < 0 || slotId >= MAX_SLOTS) return 0;
  return load<u32>(slotAddr(slotId), 4);
}

export function getSlotCalls(slotId: i32): u32 {
  if (slotId < 0 || slotId >= MAX_SLOTS) return 0;
  return load<u32>(slotAddr(slotId), 8);
}

export function getSlotNullHits(slotId: i32): u32 {
  if (slotId < 0 || slotId >= MAX_SLOTS) return 0;
  return load<u32>(slotAddr(slotId), 12);
}

export function getSlotLastResult(slotId: i32): u32 {
  if (slotId < 0 || slotId >= MAX_SLOTS) return 0;
  return load<u32>(slotAddr(slotId), 28);
}
