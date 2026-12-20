const
  MapDim* = 256'i32
  MapCells* = MapDim * MapDim
  MapRes* = 0.05'f32
  InvMapRes* = 20.0'f32
  NumLevels* = 5'i32        # Level 0: 256x256 .. Level 4: 16x16
  MaxScanPts* = 180'i32
  MaxAngles* = 65'i32
  MaxHeapNodes* = 65536'i32

type
  GridPyramid* = object
    occ*: array[MapCells, uint8]
    edtF*: array[MapCells, float32]
    tmpF*: array[MapCells, float32]
    # Max-pooled likelihood grids: L0=256x256, L1=128x128, L2=64x64, L3=32x32, L4=16x16
    l0*: array[256 * 256, uint8]
    l1*: array[128 * 128, uint8]
    l2*: array[64 * 64, uint8]
    l3*: array[32 * 32, uint8]
    l4*: array[16 * 16, uint8]

  Scan2D* = object
    lx*: array[MaxScanPts, float32]
    ly*: array[MaxScanPts, float32]
    count*: int32

  BnbNode* = object
    score*: int32
    level*: int16
    thetaIdx*: int16
    cx*: int16
    cy*: int16

  Pose2D* = object
    x*: float32
    y*: float32
    theta*: float32
    score*: int32
    nodesPopped*: uint32
    leafEvaluated*: uint32

  CsmWorkspace* = object
    pyr*: GridPyramid
    scan*: Scan2D
    rotDx*: array[MaxAngles * MaxScanPts, int32]
    rotDy*: array[MaxAngles * MaxScanPts, int32]
    angles*: array[MaxAngles, float32]
    heap*: array[MaxHeapNodes, BnbNode]
    heapLen*: int32
