const
  MaxNodes* = 96
  MaxMsgs* = 40
  MaxMissing* = 64
  MaxEvents* = 32768
  WordsPerSet* = 2 # 2 * 64 = 128 bits >= MaxNodes

type
  BitSet128* = array[WordsPerSet, uint64]

  EventKind* = enum
    evGossip
    evIHave
    evGraft
    evPrune
    evTimerCheck

  SimEvent* = object
    tick*: uint64
    seqId*: uint32
    kind*: EventKind
    src*: int16
    dst*: int16
    msgId*: int16
    hop*: int16
    payloadDigest*: uint64

  MissingEntry* = object
    msgId*: int16
    sender*: int16
    hop*: int16
    expiryTick*: uint64
    active*: bool

  NodeState* = object
    alive*: bool
    region*: int8
    peers*: BitSet128
    eagerPeers*: BitSet128
    lazyPeers*: BitSet128
    receivedMask*: uint64 # supports up to 64 messages
    receivedHop*: array[MaxMsgs, int16]
    receivedDigest*: array[MaxMsgs, uint64]
    receivedTick*: array[MaxMsgs, uint64]
    missing*: array[MaxMissing, MissingEntry]
    missingHead*: int32

  SimMetrics* = object
    totalDelivered*: uint64
    eagerMsgs*: uint64
    ihaveMsgs*: uint64
    graftMsgs*: uint64
    pruneMsgs*: uint64
    duplicateEager*: uint64
    treeRepairs*: uint64
    maxLatencyTick*: uint64

  PlumtreeSim* = object
    numNodes*: int32
    ihaveTimeout*: uint64
    optimizeDiff*: int16
    rtt*: array[MaxNodes, array[MaxNodes, uint16]]
    linkDown*: array[MaxNodes, BitSet128]
    nodes*: array[MaxNodes, NodeState]
    metrics*: SimMetrics
    heap*: array[MaxEvents, SimEvent]
    heapLen*: int32
    nextSeq*: uint32

proc bsClear*(b: var BitSet128) {.inline.} =
  b[0] = 0'u64
  b[1] = 0'u64

proc bsSet*(b: var BitSet128, idx: int32) {.inline.} =
  let w = idx shr 6
  let bit = idx and 63
  b[w] = b[w] or (1'u64 shl bit)

proc bsClr*(b: var BitSet128, idx: int32) {.inline.} =
  let w = idx shr 6
  let bit = idx and 63
  b[w] = b[w] and (not (1'u64 shl bit))

proc bsHas*(b: BitSet128, idx: int32): bool {.inline.} =
  let w = idx shr 6
  let bit = idx and 63
  (b[w] and (1'u64 shl bit)) != 0'u64

proc bsCount*(b: BitSet128): int32 {.inline.} =
  var c: int32 = 0
  for w in 0..<WordsPerSet:
    var x = b[w]
    while x != 0'u64:
      x = x and (x - 1'u64)
      inc c
  return c
