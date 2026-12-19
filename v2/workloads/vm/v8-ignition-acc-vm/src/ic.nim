import values
import simd_ic
import shapes

const
  MAX_IC_SLOTS* = 128

type
  IcState* = enum
    icUninit = 0
    icMono   = 1
    icPoly   = 2
    icMega   = 3

  LoadIcSlot* = object
    state*: IcState
    entryCount*: uint32
    maps* {.align(16).}: array[4, uint32]
    slots* {.align(16).}: array[4, uint32]
    # holderObjId == 0 means own property; >0 means cached prototype holder!
    holders*: array[4, uint32]

  StoreIcSlot* = object
    state*: IcState
    entryCount*: uint32
    srcMaps* {.align(16).}: array[4, uint32]
    dstMaps* {.align(16).}: array[4, uint32]
    slots* {.align(16).}: array[4, uint32]

  FeedbackVector* = object
    loadIcs*: array[MAX_IC_SLOTS, LoadIcSlot]
    storeIcs*: array[MAX_IC_SLOTS, StoreIcSlot]
    monoHits*: uint64
    polyHits*: uint64
    megaHits*: uint64
    icMisses*: uint64

proc feedbackReset*(fv: var FeedbackVector) =
  for i in 0 ..< MAX_IC_SLOTS:
    fv.loadIcs[i].state = icUninit
    fv.loadIcs[i].entryCount = 0
    fv.storeIcs[i].state = icUninit
    fv.storeIcs[i].entryCount = 0
    for k in 0 ..< 4:
      fv.loadIcs[i].maps[k] = 0xFFFF_FFFF'u32
      fv.loadIcs[i].slots[k] = 0
      fv.loadIcs[i].holders[k] = 0
      fv.storeIcs[i].srcMaps[k] = 0xFFFF_FFFF'u32
      fv.storeIcs[i].dstMaps[k] = 0
      fv.storeIcs[i].slots[k] = 0
  fv.monoHits = 0
  fv.polyHits = 0
  fv.megaHits = 0
  fv.icMisses = 0

proc readSlotFromObj*(h: var ObjectHeap, objId: uint32, slot: int32): JsVal {.inline.} =
  JsVal(kind: h.objects[objId].slotKinds[slot], payload: h.objects[objId].slotVals[slot])

proc icLoadNamed*(fv: var FeedbackVector, h: var ObjectHeap, icIdx: uint32, objId: uint32, propKey: uint32): JsVal =
  if objId == 0:
    return valUndef()
  let objMap = h.objects[objId].mapId
  let isDict = h.objects[objId].isDict
  let ic = addr fv.loadIcs[icIdx and (MAX_IC_SLOTS - 1)]

  if not isDict:
    case ic.state
    of icMono:
      if ic.maps[0] == objMap:
        inc fv.monoHits
        let holder = if ic.holders[0] == 0: objId else: ic.holders[0]
        return h.readSlotFromObj(holder, int32(ic.slots[0]))
    of icPoly:
      # 4-way SIMD128 polymorphic inline cache probe returning multi-value {found, slot}!
      let pr = picProbe4x(addr ic.maps[0], addr ic.slots[0], objMap, ic.entryCount)
      if pr.found != 0:
        inc fv.polyHits
        # Decode holder bit packed in high 16 bits of slots[] (low 16 = slot, high 16 = holderId)
        let packed = uint32(pr.slot)
        let slotIdx = int32(packed and 0xFFFF'u32)
        let holderId = packed shr 16
        let target = if holderId == 0: objId else: holderId
        return h.readSlotFromObj(target, slotIdx)
    of icMega:
      inc fv.megaHits
      let r = h.lookupWithProtoSlow(objId, propKey)
      return r.val
    of icUninit:
      discard

  # IC Miss -> slow lookup & state transition (Uninit -> Mono -> Poly(<=4) -> Mega)
  inc fv.icMisses
  let r = h.lookupWithProtoSlow(objId, propKey)
  if r.found and not isDict and r.slot >= 0 and ic.state != icMega:
    let holderField = if r.holderId == objId: 0'u32 else: r.holderId
    let packedSlot = (holderField shl 16) or uint32(r.slot)
    if ic.state == icUninit:
      ic.state = icMono
      ic.entryCount = 1
      ic.maps[0] = objMap
      ic.slots[0] = uint32(r.slot)
      ic.holders[0] = holderField
    elif ic.state == icMono:
      # Upgrade Mono -> Poly (re-pack entry 0 with holder in high 16 bits for SIMD probe!)
      ic.slots[0] = (ic.holders[0] shl 16) or (ic.slots[0] and 0xFFFF'u32)
      ic.maps[1] = objMap
      ic.slots[1] = packedSlot
      ic.holders[1] = holderField
      ic.entryCount = 2
      ic.state = icPoly
    elif ic.entryCount < 4:
      let e = ic.entryCount
      ic.maps[e] = objMap
      ic.slots[e] = packedSlot
      ic.holders[e] = holderField
      inc ic.entryCount
    else:
      ic.state = icMega
  return r.val

proc icStoreNamed*(fv: var FeedbackVector, h: var ObjectHeap, icIdx: uint32, objId: uint32, propKey: uint32, val: JsVal) =
  if objId == 0:
    return
  let objMap = h.objects[objId].mapId
  let isDict = h.objects[objId].isDict
  let ic = addr fv.storeIcs[icIdx and (MAX_IC_SLOTS - 1)]

  if not isDict:
    case ic.state
    of icMono:
      if ic.srcMaps[0] == objMap:
        inc fv.monoHits
        h.objects[objId].mapId = ic.dstMaps[0]
        let s = int32(ic.slots[0])
        h.objects[objId].slotKinds[s] = val.kind
        h.objects[objId].slotVals[s] = val.payload
        return
    of icPoly:
      # 4-way SIMD128 StoreIC transition probe returning multi-value {found, dst_map, slot}!
      let sr = storeIcProbe4x(addr ic.srcMaps[0], addr ic.dstMaps[0], addr ic.slots[0], objMap, ic.entryCount)
      if sr.found != 0:
        inc fv.polyHits
        h.objects[objId].mapId = uint32(sr.dst_map)
        h.objects[objId].slotKinds[sr.slot] = val.kind
        h.objects[objId].slotVals[sr.slot] = val.payload
        return
    of icMega:
      inc fv.megaHits
      discard h.storeOwnSlow(objId, propKey, val)
      return
    of icUninit:
      discard

  # IC Miss -> slow store (updates existing slot or transitions hidden class)
  inc fv.icMisses
  let res = h.storeOwnSlow(objId, propKey, val)
  if res.fastOk and ic.state != icMega:
    if ic.state == icUninit:
      ic.state = icMono
      ic.entryCount = 1
      ic.srcMaps[0] = res.srcMap
      ic.dstMaps[0] = res.dstMap
      ic.slots[0] = uint32(res.slot)
    elif ic.state == icMono:
      ic.srcMaps[1] = res.srcMap
      ic.dstMaps[1] = res.dstMap
      ic.slots[1] = uint32(res.slot)
      ic.entryCount = 2
      ic.state = icPoly
    elif ic.entryCount < 4:
      let e = ic.entryCount
      ic.srcMaps[e] = res.srcMap
      ic.dstMaps[e] = res.dstMap
      ic.slots[e] = uint32(res.slot)
      inc ic.entryCount
    else:
      ic.state = icMega
