## Rollout-bucket table, prerequisite DAG evaluator, and feature flag engine.

import murmur3
import predicates

const
  MAX_VARIANTS* = 6
  MAX_RULES*    = 4
  MAX_PREREQS*  = 3
  MAX_FLAGS*    = 24
  BUCKET_SCALE* = 100000'u32

type
  RolloutSlot* = object
    variant*: uint8
    weight*: uint32  ## basis points out of 100000

  RolloutTable* = object
    slotCount*: uint8
    slots*: array[MAX_VARIANTS, RolloutSlot]
    salt*: SmallStr
    bucketAttr*: AttrKey
    seed*: uint32

  TargetRule* = object
    predRoot*: int16
    useRollout*: bool
    fixedVariant*: uint8
    rollout*: RolloutTable

  Prereq* = object
    flagIdx*: uint8
    reqVariant*: uint8

  FlagDef* = object
    key*: SmallStr
    enabled*: bool
    offVariant*: uint8
    prereqCount*: uint8
    prereqs*: array[MAX_PREREQS, Prereq]
    ruleCount*: uint8
    rules*: array[MAX_RULES, TargetRule]
    fallthroughRollout*: RolloutTable

  EvalReason* = enum
    erOff = 0
    erPrereqFailed = 1
    erRuleMatch = 2
    erFallthrough = 3
    erCycle = 4

  EvalResult* = object
    variant*: uint8
    reason*: EvalReason
    bucket*: uint32

  VisitState* = enum
    vsUnvisited = 0
    vsVisiting = 1
    vsDone = 2

  FlagRegistry* = object
    pool*: PredPool
    flags*: array[MAX_FLAGS, FlagDef]
    count*: int

proc makeRollout*(salt: SmallStr, bucketAttr: AttrKey, seed: uint32,
                  variants: openArray[(uint8, uint32)]): RolloutTable =
  result.salt = salt
  result.bucketAttr = bucketAttr
  result.seed = seed
  result.slotCount = uint8(min(variants.len, MAX_VARIANTS))
  for i in 0 ..< int(result.slotCount):
    result.slots[i].variant = variants[i][0]
    result.slots[i].weight = variants[i][1]

proc computeBucket*(rt: RolloutTable, flagKey: SmallStr, ctx: EvalContext): uint32 =
  var attrVal = ctx.attrs[ord(rt.bucketAttr)]
  if not ctx.hasAttr[ord(rt.bucketAttr)]:
    attrVal = ctx.attrs[ord(akUserId)]
  let h = murmur3_32_parts(
    unsafeAddr rt.salt.data[0], int(rt.salt.len), uint8(':'),
    unsafeAddr attrVal.data[0], int(attrVal.len),
    rt.seed xor uint32(flagKey.len)
  )
  result = h mod BUCKET_SCALE

proc pickRollout*(rt: RolloutTable, flagKey: SmallStr, ctx: EvalContext): (uint8, uint32) =
  let b = computeBucket(rt, flagKey, ctx)
  var acc = 0'u32
  for i in 0 ..< int(rt.slotCount):
    acc += rt.slots[i].weight
    if b < acc:
      return (rt.slots[i].variant, b)
  if rt.slotCount > 0:
    return (rt.slots[int(rt.slotCount) - 1].variant, b)
  return (0'u8, b)

proc evalFlag*(reg: FlagRegistry, flagIdx: int, ctx: EvalContext,
               states: var array[MAX_FLAGS, VisitState],
               cache: var array[MAX_FLAGS, EvalResult]): EvalResult =
  if states[flagIdx] == vsDone:
    return cache[flagIdx]
  if states[flagIdx] == vsVisiting:
    return EvalResult(variant: reg.flags[flagIdx].offVariant, reason: erCycle, bucket: 0'u32)

  states[flagIdx] = vsVisiting
  let fl = reg.flags[flagIdx]

  if not fl.enabled:
    let res = EvalResult(variant: fl.offVariant, reason: erOff, bucket: 0'u32)
    states[flagIdx] = vsDone
    cache[flagIdx] = res
    return res

  # Check prerequisite DAG
  for p in 0 ..< int(fl.prereqCount):
    let pr = fl.prereqs[p]
    let pRes = evalFlag(reg, int(pr.flagIdx), ctx, states, cache)
    if pRes.reason == erOff or pRes.reason == erPrereqFailed or pRes.reason == erCycle or
       pRes.variant != pr.reqVariant:
      let res = EvalResult(variant: fl.offVariant, reason: erPrereqFailed, bucket: pRes.bucket)
      states[flagIdx] = vsDone
      cache[flagIdx] = res
      return res

  # Evaluate segment predicate rules in priority order
  for r in 0 ..< int(fl.ruleCount):
    let rule = fl.rules[r]
    if evalPred(reg.pool, rule.predRoot, ctx):
      if rule.useRollout:
        let (v, b) = pickRollout(rule.rollout, fl.key, ctx)
        let res = EvalResult(variant: v, reason: erRuleMatch, bucket: b)
        states[flagIdx] = vsDone
        cache[flagIdx] = res
        return res
      else:
        let res = EvalResult(variant: rule.fixedVariant, reason: erRuleMatch, bucket: 0'u32)
        states[flagIdx] = vsDone
        cache[flagIdx] = res
        return res

  # Fallthrough rollout table
  let (v, b) = pickRollout(fl.fallthroughRollout, fl.key, ctx)
  let res = EvalResult(variant: v, reason: erFallthrough, bucket: b)
  states[flagIdx] = vsDone
  cache[flagIdx] = res
  result = res
