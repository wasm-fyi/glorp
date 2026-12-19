// Static memory arenas for zero-leak idempotency with --runtime stub

@external("fault", "eval_fault_basis")
export declare function evalFaultBasis(
  prngU32: u32,
  num: i32,
  denomKind: i32,
  baseVal: i32,
  jitterF: f64
): i32;

// Predicate AST node ops
export const OP_TRUE: i32 = 0;
export const OP_AND: i32 = 1;
export const OP_OR: i32 = 2;
export const OP_NOT: i32 = 3;
export const OP_METHOD_MASK: i32 = 4;
export const OP_PATH_PREFIX: i32 = 5;
export const OP_HEADER_EQ: i32 = 6;
export const OP_HEADER_PRESENT: i32 = 7;
export const OP_TIER_GE: i32 = 8;

// HttpMethod bitflags
export const METHOD_GET: u32 = 1;
export const METHOD_POST: u32 = 2;
export const METHOD_PUT: u32 = 4;
export const METHOD_DELETE: u32 = 8;

// Header IDs (0..7)
export const HDR_CANARY: i32 = 0;
export const HDR_FAULT_INJECT: i32 = 1;
export const HDR_REGION: i32 = 2;
export const HDR_TENANT_TIER: i32 = 3;
export const HDR_AUTH: i32 = 4;
export const HDR_CHAOS_MODE: i32 = 5;

// Static node table: 128 nodes * 16 bytes = 2048 bytes
// Layout per node: [op: i32, argA: i32, argB: i32, hashVal: u32]
const NODE_CAP: i32 = 128;
const NODES_PTR: usize = memory.data(2048);

// Static rule table: 24 rules * 32 bytes = 768 bytes
// Layout: [rootNode:i32, weight:i32, abortNum:i32, abortDenom:i32, abortStatus:i32, delayNum:i32, delayDenom:i32, delayMs:i32]
const RULE_CAP: i32 = 24;
const RULES_PTR: usize = memory.data(768);

export class HttpRequest {
  methodMask: u32 = METHOD_GET;
  pathHash: u32 = 0;
  pathPrefixHash: u32 = 0;
  hdrPresentMask: u32 = 0;
  hdrVal0: u32 = 0; // canary
  hdrVal1: u32 = 0; // fault_inject
  hdrVal2: u32 = 0; // region
  tenantTier: i32 = 0;
  hdrVal4: u32 = 0; // auth
  hdrVal5: u32 = 0; // chaos_mode
  reqSeed: u32 = 1;
}

export class FaultDecision {
  matchedRule: i32 = -1;
  aborted: bool = false;
  abortStatus: i32 = 200;
  delayed: bool = false;
  delayMs: i32 = 0;
}

let nodeCount: i32 = 0;
let ruleCount: i32 = 0;

export function resetDsl(): void {
  nodeCount = 0;
  ruleCount = 0;
  memory.fill(NODES_PTR, 0, <usize>(NODE_CAP * 16));
  memory.fill(RULES_PTR, 0, <usize>(RULE_CAP * 32));
}

export function addPredNode(op: i32, argA: i32, argB: i32, hashVal: u32): i32 {
  const idx = nodeCount;
  if (idx >= NODE_CAP) return 0;
  nodeCount++;
  const p = NODES_PTR + <usize>(idx << 4);
  store<i32>(p, op);
  store<i32>(p + 4, argA);
  store<i32>(p + 8, argB);
  store<u32>(p + 12, hashVal);
  return idx;
}

export function addFaultRule(
  rootNode: i32,
  weight: i32,
  abortNum: i32,
  abortDenom: i32,
  abortStatus: i32,
  delayNum: i32,
  delayDenom: i32,
  delayMs: i32
): void {
  const idx = ruleCount;
  if (idx >= RULE_CAP) return;
  ruleCount++;
  const p = RULES_PTR + <usize>(idx << 5);
  store<i32>(p, rootNode);
  store<i32>(p + 4, weight);
  store<i32>(p + 8, abortNum);
  store<i32>(p + 12, abortDenom);
  store<i32>(p + 16, abortStatus);
  store<i32>(p + 20, delayNum);
  store<i32>(p + 24, delayDenom);
  store<i32>(p + 28, delayMs);
}

export function fnv32(s: string): u32 {
  let h: u32 = 2166136261;
  for (let i = 0; i < s.length; i++) {
    h ^= <u32>s.charCodeAt(i);
    h *= 16777619;
  }
  return h;
}

function getHeaderVal(req: HttpRequest, hdrId: i32): u32 {
  if (hdrId == HDR_CANARY) return req.hdrVal0;
  if (hdrId == HDR_FAULT_INJECT) return req.hdrVal1;
  if (hdrId == HDR_REGION) return req.hdrVal2;
  if (hdrId == HDR_AUTH) return req.hdrVal4;
  if (hdrId == HDR_CHAOS_MODE) return req.hdrVal5;
  return 0;
}

export function evalPredicate(nodeIdx: i32, req: HttpRequest): bool {
  const p = NODES_PTR + <usize>(nodeIdx << 4);
  const op = load<i32>(p);
  const argA = load<i32>(p + 4);
  const argB = load<i32>(p + 8);
  const hval = load<u32>(p + 12);

  if (op == OP_TRUE) return true;
  if (op == OP_AND) return evalPredicate(argA, req) && evalPredicate(argB, req);
  if (op == OP_OR) return evalPredicate(argA, req) || evalPredicate(argB, req);
  if (op == OP_NOT) return !evalPredicate(argA, req);
  if (op == OP_METHOD_MASK) return (req.methodMask & hval) != 0;
  if (op == OP_PATH_PREFIX) return req.pathPrefixHash == hval;
  if (op == OP_HEADER_PRESENT) return (req.hdrPresentMask & (1 << argA)) != 0;
  if (op == OP_HEADER_EQ) {
    return ((req.hdrPresentMask & (1 << argA)) != 0) && (getHeaderVal(req, argA) == hval);
  }
  if (op == OP_TIER_GE) return req.tenantTier >= argA;
  return false;
}

@inline
function xorshift32(x: u32): u32 {
  let s = x == 0 ? 0x9e3779b9 : x;
  s ^= s << 13;
  s ^= s >> 17;
  s ^= s << 5;
  return s;
}

export function evaluateFaultRules(req: HttpRequest, out: FaultDecision): void {
  out.matchedRule = -1;
  out.aborted = false;
  out.abortStatus = 200;
  out.delayed = false;
  out.delayMs = 0;

  let rng = xorshift32(req.reqSeed);

  for (let r: i32 = 0; r < ruleCount; r++) {
    const p = RULES_PTR + <usize>(r << 5);
    const rootNode = load<i32>(p);
    if (!evalPredicate(rootNode, req)) continue;

    out.matchedRule = r;
    const weight = load<i32>(p + 4);
    const abortNum = load<i32>(p + 8);
    const abortDenom = load<i32>(p + 12);
    const abortStatus = load<i32>(p + 16);
    const delayNum = load<i32>(p + 20);
    const delayDenom = load<i32>(p + 24);
    const delayMs = load<i32>(p + 28);

    // Weighted gate check (0..1000)
    rng = xorshift32(rng);
    if (<i32>(rng % 1000) >= weight) continue;

    // Delay evaluation with deterministic fractional jitter via extended-const + multivalue WAT kernel
    if (delayNum > 0) {
      rng = xorshift32(rng);
      const jitter = (<f64>(rng & 255) / 255.0) * (<f64>delayMs * 0.35);
      const resDelay = evalFaultBasis(rng, delayNum, delayDenom, delayMs, jitter);
      if ((resDelay >>> 24) != 0) {
        out.delayed = true;
        out.delayMs = resDelay & 0xFFFFFF;
      }
    }

    // Abort evaluation
    if (abortNum > 0) {
      rng = xorshift32(rng);
      const resAbort = evalFaultBasis(rng, abortNum, abortDenom, abortStatus, 0.0);
      if ((resAbort >>> 24) != 0) {
        out.aborted = true;
        out.abortStatus = resAbort & 0xFFFFFF;
        return;
      }
    }
    return;
  }
}
