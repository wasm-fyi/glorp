import types, event_heap

proc sendPacket(sim: var PlumtreeSim, kind: EventKind, src, dst, msgId, hop: int32,
                digest: uint64, nowTick: uint64) =
  if not sim.nodes[src].alive or not sim.nodes[dst].alive:
    return
  if bsHas(sim.linkDown[src], dst):
    return
  let rtt = uint64(sim.rtt[src][dst])
  let deliver = nowTick + (if rtt > 0'u64: rtt else: 1'u64)
  var ev: SimEvent
  ev.tick = deliver
  ev.kind = kind
  ev.src = int16(src)
  ev.dst = int16(dst)
  ev.msgId = int16(msgId)
  ev.hop = int16(hop)
  ev.payloadDigest = digest
  heapPush(sim, ev)

proc moveToLazy(sim: var PlumtreeSim, nodeIdx, peerIdx: int32) {.inline.} =
  bsClr(sim.nodes[nodeIdx].eagerPeers, peerIdx)
  if bsHas(sim.nodes[nodeIdx].peers, peerIdx):
    bsSet(sim.nodes[nodeIdx].lazyPeers, peerIdx)

proc moveToEager(sim: var PlumtreeSim, nodeIdx, peerIdx: int32) {.inline.} =
  bsClr(sim.nodes[nodeIdx].lazyPeers, peerIdx)
  if bsHas(sim.nodes[nodeIdx].peers, peerIdx):
    bsSet(sim.nodes[nodeIdx].eagerPeers, peerIdx)

proc hasReceived(sim: var PlumtreeSim, nodeIdx, msgId: int32): bool {.inline.} =
  (sim.nodes[nodeIdx].receivedMask and (1'u64 shl msgId)) != 0'u64

proc cancelMissingForMsg(sim: var PlumtreeSim, nodeIdx, msgId: int32) =
  for k in 0..<MaxMissing:
    if sim.nodes[nodeIdx].missing[k].active and sim.nodes[nodeIdx].missing[k].msgId == int16(msgId):
      sim.nodes[nodeIdx].missing[k].active = false

proc scheduleMissingIHave(sim: var PlumtreeSim, nodeIdx, senderIdx, msgId, hop: int32, nowTick: uint64) =
  # Check if already waiting on this msgId
  var alreadyWaiting = false
  var freeSlot: int32 = -1
  for k in 0..<MaxMissing:
    if sim.nodes[nodeIdx].missing[k].active:
      if sim.nodes[nodeIdx].missing[k].msgId == int16(msgId):
        alreadyWaiting = true
    elif freeSlot < 0:
      freeSlot = k
  if freeSlot < 0:
    freeSlot = sim.nodes[nodeIdx].missingHead
    sim.nodes[nodeIdx].missingHead = (sim.nodes[nodeIdx].missingHead + 1) mod MaxMissing

  let expiry = nowTick + sim.ihaveTimeout
  sim.nodes[nodeIdx].missing[freeSlot] = MissingEntry(
    msgId: int16(msgId),
    sender: int16(senderIdx),
    hop: int16(hop),
    expiryTick: expiry,
    active: true
  )
  if not alreadyWaiting:
    heapPush(sim, SimEvent(
      tick: expiry,
      kind: evTimerCheck,
      src: int16(nodeIdx),
      dst: int16(nodeIdx),
      msgId: int16(msgId),
      hop: int16(hop),
      payloadDigest: 0'u64
    ))

proc handleGossip(sim: var PlumtreeSim, ev: SimEvent) =
  let u = int32(ev.dst)
  let sender = int32(ev.src)
  let m = int32(ev.msgId)
  if not sim.nodes[u].alive:
    return

  if not hasReceived(sim, u, m):
    sim.nodes[u].receivedMask = sim.nodes[u].receivedMask or (1'u64 shl m)
    sim.nodes[u].receivedHop[m] = ev.hop
    sim.nodes[u].receivedDigest[m] = ev.payloadDigest
    sim.nodes[u].receivedTick[m] = ev.tick
    inc sim.metrics.totalDelivered
    if ev.tick > sim.metrics.maxLatencyTick:
      sim.metrics.maxLatencyTick = ev.tick
    cancelMissingForMsg(sim, u, m)

    # Eager push to all eagerPeers except sender
    for p in 0..<sim.numNodes:
      if p != sender and bsHas(sim.nodes[u].eagerPeers, p):
        sendPacket(sim, evGossip, u, p, m, int32(ev.hop) + 1, ev.payloadDigest, ev.tick)
        inc sim.metrics.eagerMsgs

    # Lazy IHAVE announcement to all lazyPeers except sender
    for p in 0..<sim.numNodes:
      if p != sender and bsHas(sim.nodes[u].lazyPeers, p):
        sendPacket(sim, evIHave, u, p, m, int32(ev.hop) + 1, ev.payloadDigest, ev.tick)
        inc sim.metrics.ihaveMsgs

    # Ensure sender is eager if we received from it via GRAFT/Eager
    if sender >= 0 and sender != u and bsHas(sim.nodes[u].peers, sender):
      moveToEager(sim, u, sender)
  else:
    # Duplicate eager delivery -> PRUNE sender
    inc sim.metrics.duplicateEager
    if sender >= 0 and sender != u:
      moveToLazy(sim, u, sender)
      sendPacket(sim, evPrune, u, sender, m, 0, 0'u64, ev.tick)
      inc sim.metrics.pruneMsgs

proc handleIHave(sim: var PlumtreeSim, ev: SimEvent) =
  let u = int32(ev.dst)
  let sender = int32(ev.src)
  let m = int32(ev.msgId)
  if not sim.nodes[u].alive:
    return
  if not hasReceived(sim, u, m):
    scheduleMissingIHave(sim, u, sender, m, int32(ev.hop), ev.tick)
  else:
    # Plumtree latency/hop optimization: if lazy neighbor offers much shorter path, graft it
    if int32(ev.hop) + int32(sim.optimizeDiff) < int32(sim.nodes[u].receivedHop[m]):
      moveToEager(sim, u, sender)
      sendPacket(sim, evGraft, u, sender, m, int32(ev.hop), 0'u64, ev.tick)
      inc sim.metrics.graftMsgs

proc handleTimerCheck(sim: var PlumtreeSim, ev: SimEvent) =
  let u = int32(ev.dst)
  let m = int32(ev.msgId)
  if not sim.nodes[u].alive or hasReceived(sim, u, m):
    return

  # Pick best candidate sender from active missing entries for msgId
  var bestSlot: int32 = -1
  var bestHop: int16 = 30000'i16
  for k in 0..<MaxMissing:
    if sim.nodes[u].missing[k].active and sim.nodes[u].missing[k].msgId == int16(m):
      if sim.nodes[u].missing[k].hop < bestHop:
        bestHop = sim.nodes[u].missing[k].hop
        bestSlot = k

  if bestSlot >= 0:
    let target = int32(sim.nodes[u].missing[bestSlot].sender)
    sim.nodes[u].missing[bestSlot].active = false
    moveToEager(sim, u, target)
    sendPacket(sim, evGraft, u, target, m, int32(bestHop), 0'u64, ev.tick)
    inc sim.metrics.graftMsgs
    inc sim.metrics.treeRepairs

    # Re-arm timer in case another backup sender exists
    var hasBackup = false
    for k in 0..<MaxMissing:
      if sim.nodes[u].missing[k].active and sim.nodes[u].missing[k].msgId == int16(m):
        hasBackup = true
        break
    if hasBackup:
      heapPush(sim, SimEvent(
        tick: ev.tick + sim.ihaveTimeout,
        kind: evTimerCheck,
        src: int16(u),
        dst: int16(u),
        msgId: int16(m),
        hop: bestHop,
        payloadDigest: 0'u64
      ))

proc handleGraft(sim: var PlumtreeSim, ev: SimEvent) =
  let u = int32(ev.dst)
  let requester = int32(ev.src)
  let m = int32(ev.msgId)
  if not sim.nodes[u].alive:
    return
  moveToEager(sim, u, requester)
  if hasReceived(sim, u, m):
    sendPacket(sim, evGossip, u, requester, m, int32(sim.nodes[u].receivedHop[m]) + 1,
               sim.nodes[u].receivedDigest[m], ev.tick)
    inc sim.metrics.eagerMsgs

proc handlePrune(sim: var PlumtreeSim, ev: SimEvent) =
  let u = int32(ev.dst)
  let sender = int32(ev.src)
  if not sim.nodes[u].alive:
    return
  moveToLazy(sim, u, sender)

proc broadcastInvalidation*(sim: var PlumtreeSim, rootNode, msgId: int32,
                            startTick: uint64, digest: uint64) =
  if rootNode < 0 or rootNode >= sim.numNodes or not sim.nodes[rootNode].alive:
    return
  heapPush(sim, SimEvent(
    tick: startTick,
    kind: evGossip,
    src: -1'i16,
    dst: int16(rootNode),
    msgId: int16(msgId),
    hop: 0'i16,
    payloadDigest: digest
  ))

proc runUntilTick*(sim: var PlumtreeSim, maxTick: uint64) =
  var ev: SimEvent
  while sim.heapLen > 0:
    if sim.heap[0].tick > maxTick:
      break
    discard heapPop(sim, ev)
    case ev.kind
    of evGossip:     handleGossip(sim, ev)
    of evIHave:      handleIHave(sim, ev)
    of evGraft:      handleGraft(sim, ev)
    of evPrune:      handlePrune(sim, ev)
    of evTimerCheck: handleTimerCheck(sim, ev)

proc injectNodeChurn*(sim: var PlumtreeSim, nodeIdx: int32, down: bool) =
  if nodeIdx >= 0 and nodeIdx < sim.numNodes:
    sim.nodes[nodeIdx].alive = not down

proc injectLinkFailure*(sim: var PlumtreeSim, u, v: int32, down: bool) =
  if u >= 0 and v >= 0 and u < sim.numNodes and v < sim.numNodes:
    if down:
      bsSet(sim.linkDown[u], v)
      bsSet(sim.linkDown[v], u)
    else:
      bsClr(sim.linkDown[u], v)
      bsClr(sim.linkDown[v], u)
