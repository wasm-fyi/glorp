const
  DIM* = 128
  CODE_BYTES* = 16       # 128 bits = 16 bytes
  NUM_VECS* = 1536
  NUM_CLUSTERS* = 24
  NUM_QUERIES* = 48
  NPROBE* = 4
  TOP_K* = 10

type
  RabitqEntry* = object
    vecId*: uint32
    clusterId*: uint16
    popcnt*: uint16
    norm*: float32
    normSq*: float32
    rescale*: float32    # ||r'|| / <r_bar, x_bar>
    code*: array[CODE_BYTES, uint8]
    q4Code*: array[DIM div 2, uint8] # 4-bit refinement nibbles

  Neighbor* = object
    id*: uint32
    dist*: float32

  RabitqSummary* = object
    totalScanned*: uint64
    recallHits*: uint64
    clusterDigest*: uint64
    queryDigest*: uint64
