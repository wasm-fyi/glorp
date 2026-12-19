# Cicada In-Memory Optimistic MVCC Types (Inlined Latest Version + Rapid GC Pool)

const
  NUM_TUPLES* = 128
  NUM_WORKERS* = 8
  VER_POOL_CAP* = 4096
  GC_QUEUE_CAP* = 512
  MAX_RW_SET* = 8

  VS_EMPTY* = 0'u32
  VS_PENDING* = 1'u32
  VS_COMMITTED* = 2'u32
  VS_ABORTED* = 3'u32

type
  TuplePayload* = object
    balance*: int64
    txCount*: int64
    tag*: uint64
    checksum*: uint64

  VersionNode* = object
    wts*: uint64
    rts*: uint64
    status*: uint32
    deleted*: uint32
    nextIdx*: int32      # Index into gVerPool, -1 = end of chain
    ownerWorker*: int32
    payload*: TuplePayload

  TupleHead* = object
    # Cicada optimization: latest version is inlined directly inside TupleHead!
    latest*: VersionNode
    # Timestamp-monotone contention tracking
    abortCount*: uint32
    writeLockWorker*: int32 # -1 if unlocked, else worker holding PENDING latest

  ReadEntry* = object
    tupleId*: int32
    observedWts*: uint64
    wasInline*: bool

  WriteEntry* = object
    tupleId*: int32
    newPayload*: TuplePayload
    prevInlineSaved*: bool
    savedPrevWts*: uint64

  GcItem* = object
    nodeIdx*: int32
    retireTs*: uint64

  TxPhase* = enum
    tpIdle
    tpReadWrite
    tpValidate
    tpBackoff

  TxWorkItem* = object
    kind*: uint8         # 0 = transfer (2-key RW), 1 = multi-read audit (4-key RO), 2 = hot-hub fanout (3-key RW)
    k0*: int32
    k1*: int32
    k2*: int32
    k3*: int32
    amount*: int64

  WorkerCtx* = object
    id*: int32
    phase*: TxPhase
    activeTs*: uint64
    localSeq*: uint64
    backoffTicks*: uint32
    abortStreak*: uint32
    commits*: uint64
    aborts*: uint64
    inlineHits*: uint64
    chainWalks*: uint64
    gcReclaimed*: uint64
    # Current transaction RW sets
    item*: TxWorkItem
    readLen*: int32
    reads*: array[MAX_RW_SET, ReadEntry]
    writeLen*: int32
    writes*: array[MAX_RW_SET, WriteEntry]
    # Per-worker retired version rapid-GC ring buffer
    gcHead*: int32
    gcTail*: int32
    gcCount*: int32
    gcQueue*: array[GC_QUEUE_CAP, GcItem]
    # Per-worker free list head for VersionNodes
    freeHead*: int32
    rngState*: uint64
