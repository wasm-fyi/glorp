# Timestamp Oracle (TSO) issuing strictly monotonic logical timestamps

type
  TimestampOracle* = object
    currentTs*: uint64
    epoch*: uint32
    issuedCount*: uint64

proc initTso*(tso: var TimestampOracle) =
  tso.currentTs = 10'u64
  tso.epoch = 1'u32
  tso.issuedCount = 0'u64

proc nextTs*(tso: var TimestampOracle): uint64 =
  tso.currentTs += 2'u64
  tso.issuedCount += 1'u64
  result = tso.currentTs

proc advanceEpoch*(tso: var TimestampOracle, delta: uint32 = 1'u32) =
  tso.epoch += delta
