export type PluginHook = (ctxPtr: usize, payload: u32, flags: u32) => u32;

// Plugin slot state layout in ctxPtr (16 bytes per plugin context):
// +0: stateA (u32)
// +4: stateB (u32)
// +8: invocations (u32)
// +12: accumulator (u32)

export function hookIngressRateLimit(ctxPtr: usize, payload: u32, flags: u32): u32 {
  const count = load<u32>(ctxPtr, 8) + 1;
  store<u32>(ctxPtr, count, 8);
  const tokens = load<u32>(ctxPtr, 0);
  const next = (tokens + (flags & 0xFF) + 3) & 0xFFFF;
  store<u32>(ctxPtr, next, 0);
  const out = payload ^ rotl<u32>(next, 7);
  store<u32>(ctxPtr, load<u32>(ctxPtr, 12) + out, 12);
  return out;
}

export function hookIngressNormalize(ctxPtr: usize, payload: u32, flags: u32): u32 {
  store<u32>(ctxPtr, load<u32>(ctxPtr, 8) + 1, 8);
  const bias = load<u32>(ctxPtr, 0) ^ 0x9E3779B9;
  const out = (payload + bias) ^ (flags * 0x45D9F3B);
  store<u32>(ctxPtr, out & 0xFFFF, 4);
  return out;
}

export function hookIngressXorMask(ctxPtr: usize, payload: u32, flags: u32): u32 {
  store<u32>(ctxPtr, load<u32>(ctxPtr, 8) + 1, 8);
  const mask = load<u32>(ctxPtr, 0) ^ 0xA5A55A5A ^ flags;
  store<u32>(ctxPtr, mask, 0);
  return payload ^ mask;
}

export function hookTransformCrcFold(ctxPtr: usize, payload: u32, flags: u32): u32 {
  store<u32>(ctxPtr, load<u32>(ctxPtr, 8) + 1, 8);
  let x = payload ^ flags;
  for (let i = 0; i < 4; i++) {
    x = (x >>> 1) ^ ((x & 1) != 0 ? 0xEDB88320 : 0);
  }
  store<u32>(ctxPtr, x, 4);
  return x;
}

export function hookTransformFeistelRound(ctxPtr: usize, payload: u32, flags: u32): u32 {
  store<u32>(ctxPtr, load<u32>(ctxPtr, 8) + 1, 8);
  let l: u32 = payload >>> 16;
  let r: u32 = payload & 0xFFFF;
  const k = (load<u32>(ctxPtr, 0) + flags) & 0xFFFF;
  for (let round = 0; round < 2; round++) {
    const f = (((r * 0x9E37) ^ k) + <u32>round) & 0xFFFF;
    const nl = r;
    const nr = l ^ f;
    l = nl;
    r = nr;
  }
  const out = (l << 16) | r;
  store<u32>(ctxPtr, out, 12);
  return out;
}

export function hookTransformByteSwap(ctxPtr: usize, payload: u32, flags: u32): u32 {
  store<u32>(ctxPtr, load<u32>(ctxPtr, 8) + 1, 8);
  const b0 = (payload & 0xFF) << 24;
  const b1 = (payload & 0xFF00) << 8;
  const b2 = (payload >>> 8) & 0xFF00;
  const b3 = (payload >>> 24) & 0xFF;
  const out = (b0 | b1 | b2 | b3) + (flags & 0x3F);
  store<u32>(ctxPtr, out, 4);
  return out;
}

export function hookGuardParityCheck(ctxPtr: usize, payload: u32, flags: u32): u32 {
  store<u32>(ctxPtr, load<u32>(ctxPtr, 8) + 1, 8);
  const parity = popcnt<u32>(payload ^ flags) & 1;
  const acc = load<u32>(ctxPtr, 12) + parity;
  store<u32>(ctxPtr, acc, 12);
  return parity != 0 ? (payload ^ 0x1010101) : payload;
}

export function hookGuardBoundsClamp(ctxPtr: usize, payload: u32, flags: u32): u32 {
  store<u32>(ctxPtr, load<u32>(ctxPtr, 8) + 1, 8);
  const hi: u32 = <u32>0x7FFFFFFF ^ (flags & 0xFFF);
  const out = payload > hi ? (payload & 0x0FFFFFFF) : payload;
  store<u32>(ctxPtr, out, 4);
  return out;
}

export function hookGuardChecksumTag(ctxPtr: usize, payload: u32, flags: u32): u32 {
  store<u32>(ctxPtr, load<u32>(ctxPtr, 8) + 1, 8);
  let x = payload ^ 0x811C9DC5;
  x *= 0x01000193;
  x ^= flags;
  store<u32>(ctxPtr, x, 12);
  return (payload & 0xFFFFFF00) | (x & 0xFF);
}

export function hookDispatchHashRoute(ctxPtr: usize, payload: u32, flags: u32): u32 {
  store<u32>(ctxPtr, load<u32>(ctxPtr, 8) + 1, 8);
  const bucket = ((payload ^ flags) * 2654435761) >>> 28;
  store<u32>(ctxPtr, bucket, 0);
  return payload ^ (bucket * 0x11111111);
}

export function hookDispatchPriorityBucket(ctxPtr: usize, payload: u32, flags: u32): u32 {
  store<u32>(ctxPtr, load<u32>(ctxPtr, 8) + 1, 8);
  const prio = (flags & 7) + (clz<u32>(payload | 1) & 7);
  store<u32>(ctxPtr, prio, 4);
  return rotr<u32>(payload, prio & 31);
}

export function hookDispatchAuditLog(ctxPtr: usize, payload: u32, flags: u32): u32 {
  store<u32>(ctxPtr, load<u32>(ctxPtr, 8) + 1, 8);
  const prev = load<u32>(ctxPtr, 12);
  const next = (prev * 33) ^ payload ^ flags;
  store<u32>(ctxPtr, next, 12);
  return payload ^ (next & 0xFFFF);
}
