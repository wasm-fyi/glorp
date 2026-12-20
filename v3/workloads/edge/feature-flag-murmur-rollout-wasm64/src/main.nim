{.push checks: off.}
## Main driver: builds a 24-flag enterprise feature-flag registry and evaluates 300 user contexts.

import murmur3
import predicates
import engine

var gReg: FlagRegistry
var gCtx: EvalContext

proc addFlag(reg: var FlagRegistry, f: FlagDef): int =
  let idx = reg.count
  reg.flags[idx] = f
  inc reg.count
  result = idx

proc buildRegistry(reg: var FlagRegistry) =
  reg.count = 0
  reg.pool.count = 0

  let sUs = makeStr("US")
  let sCa = makeStr("CA")
  let sDe = makeStr("DE")
  let sJp = makeStr("JP")
  let sGb = makeStr("GB")
  let sEnt = makeStr("enterprise")
  let sPro = makeStr("pro")
  let sFree = makeStr("free")
  let sIos = makeStr("ios")
  let sAndroid = makeStr("android")
  let sWeb = makeStr("web")
  let sTrue = makeStr("true")
  let sAcme = makeStr("acme-")
  let sCorp = makeStr("@corp.example")
  let sBeta = makeStr("beta")
  let sV250 = makeStr("2.5.0")
  let sV300 = makeStr("3.0.0")
  let sV180 = makeStr("1.8.0")

  # 0: core-edge-runtime (foundation flag, 95% on)
  var f0: FlagDef
  f0.key = makeStr("core-edge-runtime")
  f0.enabled = true
  f0.offVariant = 0
  f0.fallthroughRollout = makeRollout(makeStr("salt-core-0"), akUserId, 0x13572468'u32,
                                      [(1'u8, 95000'u32), (0'u8, 5000'u32)])
  discard addFlag(reg, f0)

  # 1: experiment-framework (prereq: core-edge-runtime == 1)
  var f1: FlagDef
  f1.key = makeStr("experiment-framework")
  f1.enabled = true
  f1.offVariant = 0
  f1.prereqCount = 1
  f1.prereqs[0] = Prereq(flagIdx: 0, reqVariant: 1)
  let pBeta = makeCmp(reg.pool, pkEq, akBetaOptIn, sTrue)
  f1.ruleCount = 1
  f1.rules[0] = TargetRule(predRoot: pBeta, useRollout: false, fixedVariant: 1)
  f1.fallthroughRollout = makeRollout(makeStr("salt-exp-1"), akUserId, 0x24681357'u32,
                                      [(1'u8, 80000'u32), (0'u8, 20000'u32)])
  discard addFlag(reg, f1)

  # 2: edge-session-cache (prereq: core-edge-runtime == 1)
  var f2: FlagDef
  f2.key = makeStr("edge-session-cache")
  f2.enabled = true
  f2.offVariant = 0
  f2.prereqCount = 1
  f2.prereqs[0] = Prereq(flagIdx: 0, reqVariant: 1)
  let pEntOrPro = makeIn(reg.pool, akPlan, [sEnt, sPro])
  let pLowLat = makeNumCmp(reg.pool, pkNumLt, akLatencyMs, 180)
  let pCacheRule = makeAnd(reg.pool, pEntOrPro, pLowLat)
  f2.ruleCount = 1
  f2.rules[0] = TargetRule(predRoot: pCacheRule, useRollout: false, fixedVariant: 2)
  f2.fallthroughRollout = makeRollout(makeStr("salt-cache-2"), akOrg, 0xdeadbeef'u32,
                                      [(2'u8, 30000'u32), (1'u8, 50000'u32), (0'u8, 20000'u32)])
  discard addFlag(reg, f2)

  # 3: new-checkout-v2 (prereqs: 1==1 and 2>=1 -> here reqVariant 2 on f2 or 1 on f1)
  var f3: FlagDef
  f3.key = makeStr("new-checkout-v2")
  f3.enabled = true
  f3.offVariant = 0
  f3.prereqCount = 2
  f3.prereqs[0] = Prereq(flagIdx: 1, reqVariant: 1)
  f3.prereqs[1] = Prereq(flagIdx: 2, reqVariant: 1)
  let pGeo = makeIn(reg.pool, akCountry, [sUs, sCa, sGb])
  let pVer = makeCmp(reg.pool, pkSemverGte, akAppVersion, sV250)
  let pNotFree = makeCmp(reg.pool, pkNeq, akPlan, sFree)
  let pChk1 = makeAnd(reg.pool, pGeo, makeAnd(reg.pool, pVer, pNotFree))
  let pCorpMail = makeCmp(reg.pool, pkSuffix, akEmail, sCorp)
  f3.ruleCount = 2
  f3.rules[0] = TargetRule(predRoot: pCorpMail, useRollout: false, fixedVariant: 2)
  f3.rules[1] = TargetRule(predRoot: pChk1, useRollout: true,
                           rollout: makeRollout(makeStr("salt-chk-r1"), akUserId, 0x9e3779b9'u32,
                                                [(2'u8, 40000'u32), (1'u8, 40000'u32), (0'u8, 20000'u32)]))
  f3.fallthroughRollout = makeRollout(makeStr("salt-chk-ft"), akUserId, 0x11223344'u32,
                                      [(1'u8, 15000'u32), (0'u8, 85000'u32)])
  discard addFlag(reg, f3)

  # Flags 4..23: diverse multi-rule, semver, numeric, prefix/suffix, and chained prerequisite flags
  for k in 4 ..< MAX_FLAGS:
    var fl: FlagDef
    var keyBuf: array[MAX_STR_LEN, uint8]
    let pfx = cstring("edge-feature-")
    let pfxLen = 13
    for i in 0 ..< pfxLen:
      keyBuf[i] = uint8(pfx[i])
    keyBuf[pfxLen] = uint8(ord('0') + (k div 10))
    keyBuf[pfxLen + 1] = uint8(ord('0') + (k mod 10))
    fl.key = makeStrDyn(keyBuf, pfxLen + 2)
    fl.enabled = (k != 19) # flag 19 intentionally disabled

    if k mod 5 == 0:
      fl.prereqCount = 1
      fl.prereqs[0] = Prereq(flagIdx: uint8(k mod 4), reqVariant: 1)
    elif k mod 7 == 0:
      fl.prereqCount = 2
      fl.prereqs[0] = Prereq(flagIdx: 0, reqVariant: 1)
      fl.prereqs[1] = Prereq(flagIdx: uint8(k - 3), reqVariant: 1)

    let pOrg = makeCmp(reg.pool, pkPrefix, akOrg, sAcme)
    let pMob = makeIn(reg.pool, akPlatform, [sIos, sAndroid])
    let pVer3 = makeCmp(reg.pool, pkSemverGte, akAppVersion, sV300)
    let pVerOld = makeCmp(reg.pool, pkSemverLt, akAppVersion, sV180)
    let pOldAcct = makeNumCmp(reg.pool, pkNumGte, akAccountAgeDays, int64(30 * (k mod 6 + 1)))
    let pEmailBeta = makeCmp(reg.pool, pkContains, akEmail, sBeta)
    let pNotDe = makeNot(reg.pool, makeCmp(reg.pool, pkEq, akCountry, sDe))

    let r0 = makeOr(reg.pool, pOrg, pEmailBeta)
    let r1 = makeAnd(reg.pool, makeOr(reg.pool, pMob, makeCmp(reg.pool, pkEq, akPlatform, sWeb)),
                     makeAnd(reg.pool, pVer3, pOldAcct))
    let r2 = makeAnd(reg.pool, makeIn(reg.pool, akCountry, [sJp, sUs, sCa]),
                     makeAnd(reg.pool, pNotDe, makeNot(reg.pool, pVerOld)))

    fl.ruleCount = 3
    fl.rules[0] = TargetRule(predRoot: r0, useRollout: false, fixedVariant: uint8((k mod 3) + 1))
    fl.rules[1] = TargetRule(predRoot: r1, useRollout: true,
                             rollout: makeRollout(fl.key, akOrg, uint32(0xa5a50000'u32 + uint32(k)),
                                                  [(3'u8, 25000'u32), (2'u8, 35000'u32), (1'u8, 40000'u32)]))
    fl.rules[2] = TargetRule(predRoot: r2, useRollout: true,
                             rollout: makeRollout(fl.key, akUserId, uint32(0x5a5a0000'u32 + uint32(k)),
                                                  [(2'u8, 45000'u32), (1'u8, 35000'u32), (0'u8, 20000'u32)]))
    fl.fallthroughRollout = makeRollout(fl.key, akUserId, uint32(0x7f7f0000'u32 + uint32(k * 131)),
                                        [(2'u8, 20000'u32), (1'u8, 50000'u32), (0'u8, 30000'u32)])
    discard addFlag(reg, fl)

proc fillContext(ctx: var EvalContext, seed: var uint64, idx: int) =
  let countries = [makeStr("US"), makeStr("CA"), makeStr("DE"), makeStr("JP"), makeStr("GB"), makeStr("FR")]
  let plans     = [makeStr("enterprise"), makeStr("pro"), makeStr("free")]
  let vers      = [makeStr("1.6.2"), makeStr("2.4.9"), makeStr("2.5.0"), makeStr("3.1.4"), makeStr("3.4.0")]
  let plats     = [makeStr("ios"), makeStr("android"), makeStr("web")]
  let orgs      = [makeStr("acme-cloud"), makeStr("acme-retail"), makeStr("globex"), makeStr("initech"), makeStr("umbrella")]

  # User ID: "usr-XXXXXXXX"
  var uBuf: array[MAX_STR_LEN, uint8]
  uBuf[0] = uint8('u'); uBuf[1] = uint8('s'); uBuf[2] = uint8('r'); uBuf[3] = uint8('-')
  let r0 = splitmix64(seed)
  for i in 0 ..< 8:
    let nib = int((r0 shr (i * 4)) and 0xF'u64)
    uBuf[4 + i] = uint8(if nib < 10: ord('0') + nib else: ord('a') + (nib - 10))
  ctx.attrs[ord(akUserId)] = makeStrDyn(uBuf, 12)
  ctx.hasAttr[ord(akUserId)] = true

  let r1 = splitmix64(seed)
  ctx.attrs[ord(akCountry)] = countries[int(r1 mod 6)]
  ctx.hasAttr[ord(akCountry)] = true

  ctx.attrs[ord(akPlan)] = plans[int((r1 shr 8) mod 3)]
  ctx.hasAttr[ord(akPlan)] = true

  ctx.attrs[ord(akAppVersion)] = vers[int((r1 shr 16) mod 5)]
  ctx.hasAttr[ord(akAppVersion)] = true

  ctx.attrs[ord(akPlatform)] = plats[int((r1 shr 24) mod 3)]
  ctx.hasAttr[ord(akPlatform)] = true

  ctx.attrs[ord(akOrg)] = orgs[int((r1 shr 32) mod 5)]
  ctx.hasAttr[ord(akOrg)] = true

  ctx.attrs[ord(akBetaOptIn)] = if ((r1 shr 40) and 3) == 0: makeStr("true") else: makeStr("false")
  ctx.hasAttr[ord(akBetaOptIn)] = true

  # Email
  if idx mod 7 == 0:
    ctx.attrs[ord(akEmail)] = makeStr("eng-beta@corp.example")
  elif idx mod 5 == 0:
    ctx.attrs[ord(akEmail)] = makeStr("lead@corp.example")
  else:
    ctx.attrs[ord(akEmail)] = makeStr("user@public.net")
  ctx.hasAttr[ord(akEmail)] = true

  let r2 = splitmix64(seed)
  ctx.nums[ord(akLatencyMs)] = int64(20 + (r2 mod 400))
  ctx.hasAttr[ord(akLatencyMs)] = true

  ctx.nums[ord(akAccountAgeDays)] = int64(1 + ((r2 shr 16) mod 900))
  ctx.hasAttr[ord(akAccountAgeDays)] = true

proc verifyMurmurKAT(): bool =
  let emptyHash = murmur3_32(nil, 0, 0'u32)
  if emptyHash != 0'u32:
    return false
  let s = makeStr("hello")
  let h1 = murmur3_32(unsafeAddr s.data[0], 5, 0'u32)
  # Standard MurmurHash3_x86_32("hello", seed=0) == 0x248bfa47
  result = (h1 == 0x248bfa47'u32)

proc benchmark*(): uint64 {.exportc.} =
  if not verifyMurmurKAT():
    return 0xDEAD0001'u64

  buildRegistry(gReg)

  var prng = 0x517cc1b727220a95'u64
  var acc = FNV1A_OFFSET

  for i in 0 ..< 300:
    fillContext(gCtx, prng, i)
    var states: array[MAX_FLAGS, VisitState]
    var cache: array[MAX_FLAGS, EvalResult]
    for f in 0 ..< gReg.count:
      let res = evalFlag(gReg, f, gCtx, states, cache)
      acc = fnvMixU64(acc, uint64(f))
      acc = fnvMixU64(acc, uint64(res.variant))
      acc = fnvMixU64(acc, uint64(ord(res.reason)))
      acc = fnvMixU64(acc, uint64(res.bucket))

  result = acc
