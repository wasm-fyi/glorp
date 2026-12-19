type
  LineSpan* = object
    off*: int32
    len*: int32
    hash*: uint64
    id*: int32

  EditKind* = enum
    ekKeep
    ekDelete
    ekInsert

  EditOp* = object
    kind*: EditKind
    aIdx*: int32
    bIdx*: int32

  Document* = object
    buf*: seq[uint8]
    lines*: seq[LineSpan]

  DiffStats* = object
    anchorsFound*: int32
    lisLen*: int32
    keeps*: int32
    deletes*: int32
    inserts*: int32
    hunks*: int32
