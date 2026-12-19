import "./abort";
import {
  FaultDecision,
  HDR_AUTH,
  HDR_CANARY,
  HDR_CHAOS_MODE,
  HDR_FAULT_INJECT,
  HDR_REGION,
  HttpRequest,
  METHOD_DELETE,
  METHOD_GET,
  METHOD_POST,
  METHOD_PUT,
  OP_AND,
  OP_HEADER_EQ,
  OP_HEADER_PRESENT,
  OP_METHOD_MASK,
  OP_NOT,
  OP_OR,
  OP_PATH_PREFIX,
  OP_TIER_GE,
  OP_TRUE,
  addFaultRule,
  addPredNode,
  evaluateFaultRules,
  fnv32,
  resetDsl,
} from "./dsl";

const H_PREFIX_CHECKOUT: u32 = fnv32("/api/v2/checkout");
const H_PREFIX_AUTH: u32 = fnv32("/v1/auth");
const H_PREFIX_GRAPHQL: u32 = fnv32("/graphql");
const H_PREFIX_CDN: u32 = fnv32("/cdn/assets");

const H_VAL_TRUE: u32 = fnv32("true");
const H_VAL_FORCE: u32 = fnv32("force-abort");
const H_VAL_SJC: u32 = fnv32("us-west-sjc");
const H_VAL_FRA: u32 = fnv32("eu-central-fra");
const H_VAL_SHADOW: u32 = fnv32("shadow-jitter");

function buildChaosPolicy(): void {
  resetDsl();

  // Rule 0: Explicit chaos force-abort header on non-GET mutations
  const nForceHdr = addPredNode(OP_HEADER_EQ, HDR_FAULT_INJECT, 0, H_VAL_FORCE);
  const nMut = addPredNode(OP_METHOD_MASK, 0, 0, METHOD_POST | METHOD_PUT | METHOD_DELETE);
  const r0 = addPredNode(OP_AND, nForceHdr, nMut, 0);
  addFaultRule(r0, 1000, 100, 0, 503, 50, 0, 120); // 100% abort 503, 50% delay 120ms

  // Rule 1: Canary checkout POST/PUT without auth header -> 429/500 chaos injection
  const nCanary = addPredNode(OP_HEADER_EQ, HDR_CANARY, 0, H_VAL_TRUE);
  const nCheckout = addPredNode(OP_PATH_PREFIX, 0, 0, H_PREFIX_CHECKOUT);
  const nAuth = addPredNode(OP_HEADER_PRESENT, HDR_AUTH, 0, 0);
  const nNoAuth = addPredNode(OP_NOT, nAuth, 0, 0);
  const r1a = addPredNode(OP_AND, nCanary, nCheckout, 0);
  const r1 = addPredNode(OP_AND, r1a, nNoAuth, 0);
  addFaultRule(r1, 850, 2500, 1, 500, 4000, 1, 250); // 25% abort, 40% delay (10K basis)

  // Rule 2: Region SJC or FRA + GraphQL with tier >= 2 -> PPM-basis slow tail latency + rare 504
  const nSjc = addPredNode(OP_HEADER_EQ, HDR_REGION, 0, H_VAL_SJC);
  const nFra = addPredNode(OP_HEADER_EQ, HDR_REGION, 0, H_VAL_FRA);
  const nReg = addPredNode(OP_OR, nSjc, nFra, 0);
  const nGql = addPredNode(OP_PATH_PREFIX, 0, 0, H_PREFIX_GRAPHQL);
  const nTier = addPredNode(OP_TIER_GE, 2, 0, 0);
  const r2a = addPredNode(OP_AND, nReg, nGql, 0);
  const r2 = addPredNode(OP_AND, r2a, nTier, 0);
  addFaultRule(r2, 900, 35000, 2, 504, 150000, 2, 480); // 3.5% abort, 15% delay (1M basis)

  // Rule 3: Auth path shadow-jitter chaos mode
  const nAuthPath = addPredNode(OP_PATH_PREFIX, 0, 0, H_PREFIX_AUTH);
  const nShadow = addPredNode(OP_HEADER_EQ, HDR_CHAOS_MODE, 0, H_VAL_SHADOW);
  const r3 = addPredNode(OP_AND, nAuthPath, nShadow, 0);
  addFaultRule(r3, 750, 8, 0, 502, 65, 0, 90);

  // Rule 4: CDN assets GET tail-latency soak test (delay only, 10K basis)
  const nCdn = addPredNode(OP_PATH_PREFIX, 0, 0, H_PREFIX_CDN);
  const nGet = addPredNode(OP_METHOD_MASK, 0, 0, METHOD_GET);
  const r4 = addPredNode(OP_AND, nCdn, nGet, 0);
  addFaultRule(r4, 600, 50, 1, 503, 1250, 1, 45);

  // Rule 5: Default catch-all background 0.5% chaos fault baseline
  const r5 = addPredNode(OP_TRUE, 0, 0, 0);
  addFaultRule(r5, 500, 5000, 2, 429, 20000, 2, 25);
}

function mix64(h: u64, v: u64): u64 {
  let z = h ^ v;
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
  z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
  return z ^ (z >> 31);
}

export function benchmark(): u64 {
  buildChaosPolicy();

  const req = new HttpRequest();
  const dec = new FaultDecision();

  const methods: StaticArray<u32> = [METHOD_GET, METHOD_POST, METHOD_PUT, METHOD_DELETE];
  const prefixes: StaticArray<u32> = [
    H_PREFIX_CHECKOUT,
    H_PREFIX_AUTH,
    H_PREFIX_GRAPHQL,
    H_PREFIX_CDN,
  ];
  const regions: StaticArray<u32> = [H_VAL_SJC, H_VAL_FRA, fnv32("ap-northeast-nrt")];

  let abortCnt: u64 = 0;
  let delayCnt: u64 = 0;
  let totalDelayMs: u64 = 0;
  let statusSum: u64 = 0;
  let acc: u64 = 14695981039346656037;

  let seed: u64 = 0x454e564f5944534c;
  for (let i: i32 = 0; i < 2048; i++) {
    seed += 0x9e3779b97f4a7c15;
    let z = seed;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
    z = z ^ (z >> 31);

    req.methodMask = unchecked(methods[<i32>(z & 3)]);
    req.pathPrefixHash = unchecked(prefixes[<i32>((z >> 2) & 3)]);
    req.pathHash = req.pathPrefixHash ^ <u32>(i * 131);
    req.hdrPresentMask = <u32>((z >> 4) & 63);
    req.hdrVal0 = ((z >> 10) & 1) == 0 ? H_VAL_TRUE : 0;
    req.hdrVal1 = ((z >> 11) & 15) == 0 ? H_VAL_FORCE : 0;
    req.hdrVal2 = unchecked(regions[<i32>((z >> 15) % 3)]);
    req.tenantTier = <i32>((z >> 17) & 3);
    req.hdrVal4 = 1;
    req.hdrVal5 = ((z >> 19) & 3) == 0 ? H_VAL_SHADOW : 0;
    req.reqSeed = <u32>(z ^ <u64>i);

    evaluateFaultRules(req, dec);
    if (dec.aborted) abortCnt++;
    if (dec.delayed) {
      delayCnt++;
      totalDelayMs += <u64>dec.delayMs;
    }
    statusSum += <u64>dec.abortStatus;
    acc = mix64(
      acc,
      (<u64>(dec.matchedRule + 1) << 40) |
        (<u64>(dec.aborted ? 1 : 0) << 39) |
        (<u64>dec.abortStatus << 20) |
        <u64>dec.delayMs
    );
  }

  acc = mix64(acc, (abortCnt << 32) | delayCnt);
  acc = mix64(acc, (totalDelayMs << 24) ^ statusSum);
  return acc;
}
