# Trust-domain trie, path-prefix / wildcard matcher, and X.509 SAN URI TLV extractor

type
  BundleState* = enum
    bsUnknown = 0
    bsTrusted = 1
    bsFederated = 2
    bsRevoked = 3

  RuleAction* = enum
    raNoMatch = 0
    raAllow = 1
    raDeny = 2

  TrieNode* = object
    ch*: int8
    state*: uint8
    bundleId*: uint16
    firstChild*: int16
    nextSibling*: int16

  PolicyRule* = object
    bundleId*: uint16
    action*: uint8
    prefixMode*: uint8   # 0 = exact, 1 = prefix, 2 = segment wildcard '*'
    patOff*: uint16
    patLen*: uint16
    priority*: uint16

const
  MaxTrieNodes* = 512
  MaxRules* = 64
  MaxPatBytes* = 4096

var
  trieNodes: array[MaxTrieNodes, TrieNode]
  trieCount: int32 = 0
  rules: array[MaxRules, PolicyRule]
  ruleCount: int32 = 0
  patPool: array[MaxPatBytes, char]
  patLen: int32 = 0

proc spiffeTrieReset*() =
  trieCount = 1
  trieNodes[0].ch = 0'i8
  trieNodes[0].state = uint8(bsUnknown)
  trieNodes[0].bundleId = 0'u16
  trieNodes[0].firstChild = -1'i16
  trieNodes[0].nextSibling = -1'i16
  ruleCount = 0
  patLen = 0

proc insertTrustDomain*(domain: cstring, n: int32, state: BundleState, bundleId: uint16) =
  var cur: int32 = 0
  var i: int32 = n - 1 # reverse insert (DNS label order)
  while i >= 0:
    let c = cast[int8](domain[i])
    var child = int32(trieNodes[cur].firstChild)
    var found: int32 = -1
    while child >= 0:
      if trieNodes[child].ch == c:
        found = child
        break
      child = int32(trieNodes[child].nextSibling)
    if found < 0:
      if trieCount >= MaxTrieNodes:
        return
      let idx = trieCount
      trieCount += 1
      trieNodes[idx].ch = c
      trieNodes[idx].state = uint8(bsUnknown)
      trieNodes[idx].bundleId = 0'u16
      trieNodes[idx].firstChild = -1'i16
      trieNodes[idx].nextSibling = trieNodes[cur].firstChild
      trieNodes[cur].firstChild = int16(idx)
      found = idx
    cur = found
    i -= 1
  trieNodes[cur].state = uint8(state)
  trieNodes[cur].bundleId = bundleId

proc lookupTrustDomain*(buf: ptr uint8, off: int32, n: int32): tuple[state: BundleState, bundleId: uint16] =
  var cur: int32 = 0
  var i: int32 = off + n - 1
  while i >= off:
    let c = cast[int8](cast[ptr UncheckedArray[uint8]](buf)[i])
    var child = int32(trieNodes[cur].firstChild)
    var found: int32 = -1
    while child >= 0:
      if trieNodes[child].ch == c:
        found = child
        break
      child = int32(trieNodes[child].nextSibling)
    if found < 0:
      return (bsUnknown, 0'u16)
    cur = found
    i -= 1
  result = (BundleState(trieNodes[cur].state), trieNodes[cur].bundleId)

proc addPolicyRule*(bundleId: uint16, action: RuleAction, prefixMode: uint8, pat: cstring, n: int32, prio: uint16) =
  if ruleCount >= MaxRules or patLen + n > MaxPatBytes:
    return
  let off = patLen
  var i: int32 = 0
  while i < n:
    patPool[off + i] = pat[i]
    i += 1
  patLen += n
  rules[ruleCount].bundleId = bundleId
  rules[ruleCount].action = uint8(action)
  rules[ruleCount].prefixMode = prefixMode
  rules[ruleCount].patOff = uint16(off)
  rules[ruleCount].patLen = uint16(n)
  rules[ruleCount].priority = prio
  ruleCount += 1

proc matchSegmentPattern(patOff: int32, pLen: int32, pathBuf: ptr uint8, pathOff: int32, pathLen: int32): bool =
  let arr = cast[ptr UncheckedArray[uint8]](pathBuf)
  var pi: int32 = 0
  var si: int32 = 0
  while pi < pLen and si < pathLen:
    let pc = patPool[patOff + pi]
    if pc == '*':
      # Single segment wildcard up to next '/'
      while si < pathLen and char(arr[pathOff + si]) != '/':
        si += 1
      pi += 1
    else:
      if pc != char(arr[pathOff + si]):
        return false
      pi += 1
      si += 1
  return pi == pLen and si == pathLen

proc matchPolicy*(bundleId: uint16, buf: ptr uint8, pathOff: int32, pathLen: int32): tuple[action: RuleAction, ruleIdx: int32] =
  let arr = cast[ptr UncheckedArray[uint8]](buf)
  var bestAllowPrio: int32 = -1
  var bestAllowIdx: int32 = -1
  var bestDenyPrio: int32 = -1
  var bestDenyIdx: int32 = -1

  var r: int32 = 0
  while r < ruleCount:
    let rl = rules[r]
    if rl.bundleId == 0'u16 or rl.bundleId == bundleId:
      let po = int32(rl.patOff)
      let pl = int32(rl.patLen)
      var matched = false
      if rl.prefixMode == 0'u8:
        if pathLen == pl:
          matched = true
          var k: int32 = 0
          while k < pl:
            if patPool[po + k] != char(arr[pathOff + k]):
              matched = false
              break
            k += 1
      elif rl.prefixMode == 1'u8:
        if pathLen >= pl:
          matched = true
          var k: int32 = 0
          while k < pl:
            if patPool[po + k] != char(arr[pathOff + k]):
              matched = false
              break
            k += 1
          if matched and pathLen > pl and char(arr[pathOff + pl]) != '/' and patPool[po + pl - 1] != '/':
            matched = false
      else:
        matched = matchSegmentPattern(po, pl, buf, pathOff, pathLen)

      if matched:
        let pr = int32(rl.priority)
        if rl.action == uint8(raDeny):
          if pr > bestDenyPrio:
            bestDenyPrio = pr
            bestDenyIdx = r
        elif rl.action == uint8(raAllow):
          if pr > bestAllowPrio:
            bestAllowPrio = pr
            bestAllowIdx = r
    r += 1

  # Explicit deny beats allow at equal or higher priority
  if bestDenyPrio >= 0 and bestDenyPrio >= bestAllowPrio:
    return (raDeny, bestDenyIdx)
  if bestAllowPrio >= 0:
    return (raAllow, bestAllowIdx)
  return (raNoMatch, -1)
