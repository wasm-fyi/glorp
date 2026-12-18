{.push checks: off.}

# LALR(1) table generator:
# 1) Computes nullable[] and FIRST[] bitsets over the CFG.
# 2) Builds the canonical LR(0) item-set automaton via closure & goto.
# 3) Runs DeRemer-style lookahead propagation using dummy marker bit (bit 31)
#    to compute exact LALR(1) lookahead sets for every kernel item.
# 4) Emits deterministic Action/Goto transition matrices (resolving dangling-else
#    shift/reduce conflict in favor of Shift).

import grammar

const
  MAX_STATES* = 160
  MAX_KERNEL* = 24
  MAX_CLOSURE_ITEMS* = 64
  MAX_PROP_EDGES* = 16
  STATE_HASH_SIZE* = 512

  DUMMY_BIT* = 31'u32
  DUMMY_MASK* = 1'u32 shl DUMMY_BIT

  ACT_ERR*    = 0'u16
  ACT_SHIFT*  = 1'u16
  ACT_REDUCE* = 2'u16
  ACT_ACCEPT* = 3'u16

type
  LR0Item* = object
    prod*: uint8
    dot*: uint8

  PropTarget* = object
    dstState*: int16
    dstKernIdx*: uint8

  LR0State* = object
    kernLen*: uint8
    kern*: array[MAX_KERNEL, LR0Item]
    lookaheads*: array[MAX_KERNEL, uint32]
    propCount*: array[MAX_KERNEL, uint8]
    props*: array[MAX_KERNEL, array[MAX_PROP_EDGES, PropTarget]]
    hashVal*: uint32

  ActionEntry* = object
    kind*: uint16
    val*: uint16 # state id for SHIFT, prod id for REDUCE

  LR1Item* = object
    prod*: uint8
    dot*: uint8
    la*: uint32

var
  gNullable*: array[NUM_NONTERMS, bool]
  gFirstNT*: array[NUM_NONTERMS, uint32]

  gStates*: array[MAX_STATES, LR0State]
  gNumStates*: int32 = 0
  gStateHash*: array[STATE_HASH_SIZE, int16]

  gAction*: array[MAX_STATES, array[NUM_TERMS, ActionEntry]]
  gGoto*: array[MAX_STATES, array[NUM_NONTERMS, int16]]
  gConflictsResolved*: uint32 = 0

  # Scratch buffers for closure/goto
  gClosItems*: array[MAX_CLOSURE_ITEMS, LR1Item]
  gClosLen*: int32 = 0

proc computeFirstSets*() =
  for i in 0 ..< NUM_NONTERMS:
    gNullable[i] = false
    gFirstNT[i] = 0'u32

  var changed = true
  while changed:
    changed = false
    for p in 0 ..< gNumProds:
      let lhs = gProds[p].lhs
      let rlen = int(gProds[p].rhsLen)
      var allNull = true
      for k in 0 ..< rlen:
        let sym = gProds[p].rhs[k]
        if isTerm(sym):
          let bit = 1'u32 shl sym
          if (gFirstNT[lhs] and bit) == 0'u32:
            gFirstNT[lhs] = gFirstNT[lhs] or bit
            changed = true
          allNull = false
          break
        else:
          let nt = int(sym) - NUM_TERMS
          let before = gFirstNT[lhs]
          gFirstNT[lhs] = gFirstNT[lhs] or gFirstNT[nt]
          if gFirstNT[lhs] != before:
            changed = true
          if not gNullable[nt]:
            allNull = false
            break
      if allNull and not gNullable[lhs]:
        gNullable[lhs] = true
        changed = true

proc firstOfSuffix(prod: int, startDot: int, tailLa: uint32): uint32 =
  var res = 0'u32
  let rlen = int(gProds[prod].rhsLen)
  var allNull = true
  for k in startDot ..< rlen:
    let sym = gProds[prod].rhs[k]
    if isTerm(sym):
      res = res or (1'u32 shl sym)
      allNull = false
      break
    else:
      let nt = int(sym) - NUM_TERMS
      res = res or gFirstNT[nt]
      if not gNullable[nt]:
        allNull = false
        break
  if allNull:
    res = res or tailLa
  res

proc sortKernel(items: var array[MAX_KERNEL, LR0Item], n: int) =
  for i in 1 ..< n:
    let key = items[i]
    var j = i - 1
    while j >= 0 and (items[j].prod > key.prod or (items[j].prod == key.prod and items[j].dot > key.dot)):
      items[j + 1] = items[j]
      j -= 1
    items[j + 1] = key

proc hashKernel(items: array[MAX_KERNEL, LR0Item], n: int): uint32 =
  var h = 2166136261'u32
  for i in 0 ..< n:
    h = (h xor uint32(items[i].prod)) * 16777619'u32
    h = (h xor uint32(items[i].dot)) * 16777619'u32
  h

proc findOrInsertState(items: var array[MAX_KERNEL, LR0Item], n: int): int32 =
  sortKernel(items, n)
  let h = hashKernel(items, n)
  var slot = int(h and uint32(STATE_HASH_SIZE - 1))
  while gStateHash[slot] >= 0:
    let sid = int(gStateHash[slot])
    if gStates[sid].hashVal == h and int(gStates[sid].kernLen) == n:
      var eq = true
      for i in 0 ..< n:
        if gStates[sid].kern[i].prod != items[i].prod or gStates[sid].kern[i].dot != items[i].dot:
          eq = false
          break
      if eq:
        return int32(sid)
    slot = (slot + 1) and (STATE_HASH_SIZE - 1)

  let sid = gNumStates
  if sid >= MAX_STATES:
    return -1
  gNumStates += 1
  gStateHash[slot] = int16(sid)
  gStates[sid].kernLen = uint8(n)
  gStates[sid].hashVal = h
  for i in 0 ..< n:
    gStates[sid].kern[i] = items[i]
    gStates[sid].lookaheads[i] = 0'u32
    gStates[sid].propCount[i] = 0'u8
  return sid

proc computeLR1Closure(seedProd: uint8, seedDot: uint8, seedLa: uint32) =
  gClosLen = 1
  gClosItems[0] = LR1Item(prod: seedProd, dot: seedDot, la: seedLa)

  var idx = 0'i32
  while idx < gClosLen:
    let cur = gClosItems[idx]
    idx += 1
    let p = int(cur.prod)
    let d = int(cur.dot)
    if d < int(gProds[p].rhsLen):
      let sym = gProds[p].rhs[d]
      if isNonTerm(sym):
        let nt = uint16(int(sym) - NUM_TERMS)
        let followLa = firstOfSuffix(p, d + 1, cur.la)
        for q in 0 ..< gNumProds:
          if gProds[q].lhs == nt:
            var found = false
            for m in 0 ..< gClosLen:
              if int(gClosItems[m].prod) == q and gClosItems[m].dot == 0'u8:
                let oldLa = gClosItems[m].la
                gClosItems[m].la = oldLa or followLa
                if gClosItems[m].la != oldLa and m < idx:
                  # re-visit by appending/resetting? Simple fixed-point loop below handles multi-pass!
                  discard
                found = true
                break
            if not found and gClosLen < MAX_CLOSURE_ITEMS:
              gClosItems[gClosLen] = LR1Item(prod: uint8(q), dot: 0'u8, la: followLa)
              gClosLen += 1

  # Fixed-point pass over closure lookaheads so cyclic epsilon/left-recursive lookaheads converge
  var changed = true
  while changed:
    changed = false
    for i in 0 ..< gClosLen:
      let cur = gClosItems[i]
      let p = int(cur.prod)
      let d = int(cur.dot)
      if d < int(gProds[p].rhsLen):
        let sym = gProds[p].rhs[d]
        if isNonTerm(sym):
          let nt = uint16(int(sym) - NUM_TERMS)
          let followLa = firstOfSuffix(p, d + 1, cur.la)
          for m in 0 ..< gClosLen:
            if gProds[int(gClosItems[m].prod)].lhs == nt and gClosItems[m].dot == 0'u8:
              let oldLa = gClosItems[m].la
              let newLa = oldLa or followLa
              if newLa != oldLa:
                gClosItems[m].la = newLa
                changed = true

proc buildLALR1Tables*(): bool =
  computeFirstSets()

  for i in 0 ..< STATE_HASH_SIZE:
    gStateHash[i] = -1'i16
  gNumStates = 0
  gConflictsResolved = 0

  for s in 0 ..< MAX_STATES:
    for t in 0 ..< NUM_TERMS:
      gAction[s][t] = ActionEntry(kind: ACT_ERR, val: 0'u16)
    for nt in 0 ..< NUM_NONTERMS:
      gGoto[s][nt] = -1'i16

  var initKern: array[MAX_KERNEL, LR0Item]
  initKern[0] = LR0Item(prod: 0'u8, dot: 0'u8)
  let s0 = findOrInsertState(initKern, 1)
  if s0 < 0: return false
  # Seed S' -> . Program with EOF
  gStates[s0].lookaheads[0] = 1'u32 shl T_EOF

  # Pass 1: Build full LR(0) state graph & record GOTO transitions
  var sIdx = 0'i32
  var nextKern: array[MAX_KERNEL, LR0Item]
  while sIdx < gNumStates:
    let klen = int(gStates[sIdx].kernLen)
    # Build LR(0) closure of state sIdx
    gClosLen = 0
    for k in 0 ..< klen:
      gClosItems[gClosLen] = LR1Item(prod: gStates[sIdx].kern[k].prod, dot: gStates[sIdx].kern[k].dot, la: 0'u32)
      gClosLen += 1

    var cPos = 0'i32
    while cPos < gClosLen:
      let cur = gClosItems[cPos]
      cPos += 1
      let p = int(cur.prod)
      let d = int(cur.dot)
      if d < int(gProds[p].rhsLen):
        let sym = gProds[p].rhs[d]
        if isNonTerm(sym):
          let nt = uint16(int(sym) - NUM_TERMS)
          for q in 0 ..< gNumProds:
            if gProds[q].lhs == nt:
              var exists = false
              for m in 0 ..< gClosLen:
                if int(gClosItems[m].prod) == q and gClosItems[m].dot == 0'u8:
                  exists = true
                  break
              if not exists and gClosLen < MAX_CLOSURE_ITEMS:
                gClosItems[gClosLen] = LR1Item(prod: uint8(q), dot: 0'u8, la: 0'u32)
                gClosLen += 1

    # Group transitions by next symbol X
    for sym in 0'u16 ..< uint16(NUM_SYMBOLS):
      if sym == T_EOF: continue
      var nk = 0
      for m in 0 ..< gClosLen:
        let p = int(gClosItems[m].prod)
        let d = int(gClosItems[m].dot)
        if d < int(gProds[p].rhsLen) and gProds[p].rhs[d] == sym:
          if nk < MAX_KERNEL:
            nextKern[nk] = LR0Item(prod: uint8(p), dot: uint8(d + 1))
            nk += 1
      if nk > 0:
        let dst = findOrInsertState(nextKern, nk)
        if dst < 0: return false
        if isTerm(sym):
          gAction[sIdx][sym] = ActionEntry(kind: ACT_SHIFT, val: uint16(dst))
        else:
          let nt = int(sym) - NUM_TERMS
          gGoto[sIdx][nt] = int16(dst)

    sIdx += 1

  # Pass 2: Compute spontaneous lookaheads and propagation edges for each kernel item
  for sid in 0 ..< gNumStates:
    let klen = int(gStates[sid].kernLen)
    for ki in 0 ..< klen:
      let kItem = gStates[sid].kern[ki]
      computeLR1Closure(kItem.prod, kItem.dot, DUMMY_MASK)
      for m in 0 ..< gClosLen:
        let ci = gClosItems[m]
        let p = int(ci.prod)
        let d = int(ci.dot)
        if d < int(gProds[p].rhsLen):
          let sym = gProds[p].rhs[d]
          if sym == T_EOF: continue
          var dstSid = -1'i32
          if isTerm(sym):
            if gAction[sid][sym].kind == ACT_SHIFT:
              dstSid = int32(gAction[sid][sym].val)
          else:
            dstSid = int32(gGoto[sid][int(sym) - NUM_TERMS])
          if dstSid >= 0:
            # Find matching kernel item in dstSid
            var dstKi = -1
            let dklen = int(gStates[dstSid].kernLen)
            for dk in 0 ..< dklen:
              if gStates[dstSid].kern[dk].prod == ci.prod and int(gStates[dstSid].kern[dk].dot) == d + 1:
                dstKi = dk
                break
            if dstKi >= 0:
              let spont = ci.la and (not DUMMY_MASK)
              gStates[dstSid].lookaheads[dstKi] = gStates[dstSid].lookaheads[dstKi] or spont
              if (ci.la and DUMMY_MASK) != 0'u32:
                let pc = int(gStates[sid].propCount[ki])
                var dup = false
                for e in 0 ..< pc:
                  if gStates[sid].props[ki][e].dstState == int16(dstSid) and int(gStates[sid].props[ki][e].dstKernIdx) == dstKi:
                    dup = true
                    break
                if not dup and pc < MAX_PROP_EDGES:
                  gStates[sid].props[ki][pc] = PropTarget(dstState: int16(dstSid), dstKernIdx: uint8(dstKi))
                  gStates[sid].propCount[ki] = uint8(pc + 1)

  # Pass 3: Propagate LALR(1) lookaheads to fixed point
  var propChanged = true
  while propChanged:
    propChanged = false
    for sid in 0 ..< gNumStates:
      let klen = int(gStates[sid].kernLen)
      for ki in 0 ..< klen:
        let la = gStates[sid].lookaheads[ki]
        if la == 0'u32: continue
        let pc = int(gStates[sid].propCount[ki])
        for e in 0 ..< pc:
          let pt = gStates[sid].props[ki][e]
          let dstS = int(pt.dstState)
          let dstK = int(pt.dstKernIdx)
          let oldLa = gStates[dstS].lookaheads[dstK]
          let newLa = oldLa or la
          if newLa != oldLa:
            gStates[dstS].lookaheads[dstK] = newLa
            propChanged = true

  # Pass 4: Populate REDUCE and ACCEPT entries in Action table
  for sid in 0 ..< gNumStates:
    let klen = int(gStates[sid].kernLen)
    # Build full closure with final LALR(1) lookaheads to find all reducible items
    gClosLen = 0
    for ki in 0 ..< klen:
      gClosItems[gClosLen] = LR1Item(
        prod: gStates[sid].kern[ki].prod,
        dot: gStates[sid].kern[ki].dot,
        la: gStates[sid].lookaheads[ki]
      )
      gClosLen += 1

    var changed = true
    while changed:
      changed = false
      var i = 0'i32
      while i < gClosLen:
        let cur = gClosItems[i]
        i += 1
        let p = int(cur.prod)
        let d = int(cur.dot)
        if d < int(gProds[p].rhsLen):
          let sym = gProds[p].rhs[d]
          if isNonTerm(sym):
            let nt = uint16(int(sym) - NUM_TERMS)
            let followLa = firstOfSuffix(p, d + 1, cur.la)
            for q in 0 ..< gNumProds:
              if gProds[q].lhs == nt:
                var found = false
                for m in 0 ..< gClosLen:
                  if int(gClosItems[m].prod) == q and gClosItems[m].dot == 0'u8:
                    let oldLa = gClosItems[m].la
                    let newLa = oldLa or followLa
                    if newLa != oldLa:
                      gClosItems[m].la = newLa
                      changed = true
                    found = true
                    break
                if not found and gClosLen < MAX_CLOSURE_ITEMS:
                  gClosItems[gClosLen] = LR1Item(prod: uint8(q), dot: 0'u8, la: followLa)
                  gClosLen += 1
                  changed = true

    for m in 0 ..< gClosLen:
      let ci = gClosItems[m]
      let p = int(ci.prod)
      let d = int(ci.dot)
      if d == int(gProds[p].rhsLen):
        if p == 0:
          if (ci.la and (1'u32 shl T_EOF)) != 0'u32:
            gAction[sid][T_EOF] = ActionEntry(kind: ACT_ACCEPT, val: 0'u16)
        else:
          for t in 0 ..< NUM_TERMS:
            if (ci.la and (1'u32 shl t)) != 0'u32:
              let curAct = gAction[sid][t]
              if curAct.kind == ACT_ERR:
                gAction[sid][t] = ActionEntry(kind: ACT_REDUCE, val: uint16(p))
              elif curAct.kind == ACT_SHIFT:
                # Dangling-else shift/reduce conflict: Shift wins
                gConflictsResolved += 1
              elif curAct.kind == ACT_REDUCE and int(curAct.val) != p:
                if uint16(p) < curAct.val:
                  gAction[sid][t] = ActionEntry(kind: ACT_REDUCE, val: uint16(p))
                gConflictsResolved += 1
  return true
