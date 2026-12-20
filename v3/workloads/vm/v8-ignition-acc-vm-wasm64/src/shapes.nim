import values
import simd_ic

const
  MAX_FAST_PROPS* = 16
  MAX_DICT_PROPS* = 24
  MAX_MAPS*       = 256
  MAX_TRANS*      = 512
  MAX_OBJECTS*    = 1024
  MAX_ARRAYS*     = 64
  MAX_ARRAY_LEN*  = 128

type
  HiddenMap* = object
    mapId*: uint32
    parentMap*: uint32
    protoObjId*: uint32
    propCount*: uint32
    isDict*: bool
    propKeys*: array[MAX_FAST_PROPS, uint32]

  MapTransition* = object
    fromMap*: uint32
    propKey*: uint32
    toMap*: uint32

  JsObject* = object
    mapId*: uint32
    protoObjId*: uint32
    isDict*: bool
    slotKinds*: array[MAX_FAST_PROPS, ValKind]
    slotVals*: array[MAX_FAST_PROPS, int64]
    dictLen*: uint32
    dictKeys*: array[MAX_DICT_PROPS, uint32]
    dictVals*: array[MAX_DICT_PROPS, JsVal]

  JsArray* = object
    len*: uint32
    elems*: array[MAX_ARRAY_LEN, JsVal]

  ObjectHeap* = object
    maps*: array[MAX_MAPS, HiddenMap]
    mapCount*: uint32
    transitions*: array[MAX_TRANS, MapTransition]
    transCount*: uint32
    objects*: array[MAX_OBJECTS, JsObject]
    objCount*: uint32 # 0 is null sentinel; valid handles start at 1
    arrays*: array[MAX_ARRAYS, JsArray]
    arrCount*: uint32 # 0 is null sentinel; valid handles start at 1
    # Telemetry
    mapTransitions*: uint64
    dictTransitions*: uint64
    protoWalks*: uint64

proc heapReset*(h: var ObjectHeap) =
  h.mapCount = 1 # Map 0 = root empty hidden class (proto = 0)
  h.maps[0].mapId = 0
  h.maps[0].parentMap = 0
  h.maps[0].protoObjId = 0
  h.maps[0].propCount = 0
  h.maps[0].isDict = false
  for i in 0 ..< MAX_FAST_PROPS:
    h.maps[0].propKeys[i] = 0
  h.transCount = 0
  h.objCount = 1
  h.arrCount = 1
  h.mapTransitions = 0
  h.dictTransitions = 0
  h.protoWalks = 0

proc findOrCreateRootMapForProto*(h: var ObjectHeap, protoObjId: uint32): uint32 =
  if protoObjId == 0:
    return 0'u32
  for i in 0'u32 ..< h.mapCount:
    if h.maps[i].propCount == 0 and not h.maps[i].isDict and h.maps[i].protoObjId == protoObjId:
      return i
  let id = h.mapCount
  inc h.mapCount
  h.maps[id].mapId = id
  h.maps[id].parentMap = 0
  h.maps[id].protoObjId = protoObjId
  h.maps[id].propCount = 0
  h.maps[id].isDict = false
  for k in 0 ..< MAX_FAST_PROPS:
    h.maps[id].propKeys[k] = 0
  return id

proc allocObject*(h: var ObjectHeap, protoObjId: uint32 = 0): uint32 =
  if h.objCount >= MAX_OBJECTS:
    return 0'u32
  let id = h.objCount
  inc h.objCount
  let rootMap = h.findOrCreateRootMapForProto(protoObjId)
  h.objects[id].mapId = rootMap
  h.objects[id].protoObjId = protoObjId
  h.objects[id].isDict = false
  h.objects[id].dictLen = 0
  for i in 0 ..< MAX_FAST_PROPS:
    h.objects[id].slotKinds[i] = vkUndefined
    h.objects[id].slotVals[i] = 0
  return id

proc allocArray*(h: var ObjectHeap, initialLen: uint32): uint32 =
  if h.arrCount >= MAX_ARRAYS:
    return 0'u32
  let id = h.arrCount
  inc h.arrCount
  let clamped = if initialLen > uint32(MAX_ARRAY_LEN): uint32(MAX_ARRAY_LEN) else: initialLen
  h.arrays[id].len = clamped
  for i in 0'u32 ..< clamped:
    h.arrays[id].elems[i] = valUndef()
  return id

proc findOrAddTransition*(h: var ObjectHeap, fromMap: uint32, propKey: uint32): tuple[dstMap: uint32, slot: int32] =
  # Search existing transition tree edges first
  for i in 0'u32 ..< h.transCount:
    if h.transitions[i].fromMap == fromMap and h.transitions[i].propKey == propKey:
      let dst = h.transitions[i].toMap
      return (dst, int32(h.maps[dst].propCount - 1))

  # Check if parent map already full -> cannot fast-transition
  let parentCount = h.maps[fromMap].propCount
  if parentCount >= MAX_FAST_PROPS or h.mapCount >= MAX_MAPS or h.transCount >= MAX_TRANS:
    return (0'u32, -1'i32)

  # Spawn new child hidden class inheriting parent's property keys
  let newId = h.mapCount
  inc h.mapCount
  h.maps[newId].mapId = newId
  h.maps[newId].parentMap = fromMap
  h.maps[newId].protoObjId = h.maps[fromMap].protoObjId
  h.maps[newId].propCount = parentCount + 1
  h.maps[newId].isDict = false
  for k in 0 ..< MAX_FAST_PROPS:
    h.maps[newId].propKeys[k] = h.maps[fromMap].propKeys[k]
  h.maps[newId].propKeys[parentCount] = propKey

  # Record transition edge
  let ti = h.transCount
  inc h.transCount
  h.transitions[ti].fromMap = fromMap
  h.transitions[ti].propKey = propKey
  h.transitions[ti].toMap = newId
  inc h.mapTransitions
  return (newId, int32(parentCount))

proc convertToDictionary*(h: var ObjectHeap, objId: uint32) =
  if h.objects[objId].isDict:
    return
  let mid = h.objects[objId].mapId
  let n = h.maps[mid].propCount
  h.objects[objId].dictLen = 0
  for i in 0'u32 ..< n:
    let dIdx = h.objects[objId].dictLen
    h.objects[objId].dictKeys[dIdx] = h.maps[mid].propKeys[i]
    h.objects[objId].dictVals[dIdx] = JsVal(
      kind: h.objects[objId].slotKinds[i],
      payload: h.objects[objId].slotVals[i]
    )
    inc h.objects[objId].dictLen
  h.objects[objId].isDict = true
  h.objects[objId].mapId = 0xFFFF_FFFE'u32 # sentinel dictionary map ID
  inc h.dictTransitions

proc cloneObjectSlots*(h: var ObjectHeap, dstObjId: uint32, srcObjId: uint32) =
  let mid = h.objects[srcObjId].mapId
  h.objects[dstObjId].mapId = mid
  h.objects[dstObjId].protoObjId = h.objects[srcObjId].protoObjId
  h.objects[dstObjId].isDict = h.objects[srcObjId].isDict
  if not h.objects[srcObjId].isDict:
    let cnt = h.maps[mid].propCount
    if cnt > 0:
      simdCopyI64Slots(addr h.objects[dstObjId].slotVals[0], addr h.objects[srcObjId].slotVals[0], cnt)
      for i in 0'u32 ..< cnt:
        h.objects[dstObjId].slotKinds[i] = h.objects[srcObjId].slotKinds[i]

proc lookupOwnSlow*(h: var ObjectHeap, objId: uint32, propKey: uint32): tuple[found: bool, slot: int32, val: JsVal] =
  if h.objects[objId].isDict:
    for i in 0'u32 ..< h.objects[objId].dictLen:
      if h.objects[objId].dictKeys[i] == propKey:
        return (true, -1'i32, h.objects[objId].dictVals[i])
    return (false, -1'i32, valUndef())

  let mid = h.objects[objId].mapId
  let cnt = h.maps[mid].propCount
  if cnt == 0:
    return (false, -1'i32, valUndef())

  # Use SIMD128 4-way descriptor search returning multi-value {found, slot}
  let pr = shapeFindPropSimd(addr h.maps[mid].propKeys[0], cnt, propKey)
  if pr.found != 0:
    let s = pr.slot
    return (true, s, JsVal(kind: h.objects[objId].slotKinds[s], payload: h.objects[objId].slotVals[s]))
  return (false, -1'i32, valUndef())

proc lookupWithProtoSlow*(h: var ObjectHeap, objId: uint32, propKey: uint32): tuple[found: bool, holderId: uint32, slot: int32, val: JsVal] =
  var cur = objId
  var depth = 0
  while cur != 0 and depth < 8:
    if depth > 0:
      inc h.protoWalks
    let r = h.lookupOwnSlow(cur, propKey)
    if r.found:
      return (true, cur, r.slot, r.val)
    cur = h.objects[cur].protoObjId
    inc depth
  return (false, 0'u32, -1'i32, valUndef())

proc storeOwnSlow*(h: var ObjectHeap, objId: uint32, propKey: uint32, val: JsVal): tuple[srcMap: uint32, dstMap: uint32, slot: int32, fastOk: bool] =
  if h.objects[objId].isDict:
    for i in 0'u32 ..< h.objects[objId].dictLen:
      if h.objects[objId].dictKeys[i] == propKey:
        h.objects[objId].dictVals[i] = val
        return (0'u32, 0'u32, -1'i32, false)
    if h.objects[objId].dictLen < MAX_DICT_PROPS:
      let idx = h.objects[objId].dictLen
      h.objects[objId].dictKeys[idx] = propKey
      h.objects[objId].dictVals[idx] = val
      inc h.objects[objId].dictLen
    return (0'u32, 0'u32, -1'i32, false)

  let curMap = h.objects[objId].mapId
  let cnt = h.maps[curMap].propCount
  if cnt > 0:
    let pr = shapeFindPropSimd(addr h.maps[curMap].propKeys[0], cnt, propKey)
    if pr.found != 0:
      let s = pr.slot
      h.objects[objId].slotKinds[s] = val.kind
      h.objects[objId].slotVals[s] = val.payload
      return (curMap, curMap, s, true)

  # Transition to child hidden class
  let tr = h.findOrAddTransition(curMap, propKey)
  if tr.slot >= 0:
    h.objects[objId].mapId = tr.dstMap
    h.objects[objId].slotKinds[tr.slot] = val.kind
    h.objects[objId].slotVals[tr.slot] = val.payload
    return (curMap, tr.dstMap, tr.slot, true)

  # Overflow fast slots -> transition to dictionary mode
  h.convertToDictionary(objId)
  return h.storeOwnSlow(objId, propKey, val)

proc deleteOwnProp*(h: var ObjectHeap, objId: uint32, propKey: uint32): bool =
  if not h.objects[objId].isDict:
    h.convertToDictionary(objId)
  for i in 0'u32 ..< h.objects[objId].dictLen:
    if h.objects[objId].dictKeys[i] == propKey:
      let last = h.objects[objId].dictLen - 1
      h.objects[objId].dictKeys[i] = h.objects[objId].dictKeys[last]
      h.objects[objId].dictVals[i] = h.objects[objId].dictVals[last]
      dec h.objects[objId].dictLen
      return true
  return false
