const
  ErpW* = 256
  ErpH* = 128
  ErpPixels* = ErpW * ErpH
  FaceSize* = 48
  FacePixels* = FaceSize * FaceSize
  NumFaces* = 6

type
  FaceId* = enum
    facePosX = 0
    faceNegX = 1
    facePosY = 2
    faceNegY = 3
    facePosZ = 4
    faceNegZ = 5

  LayoutMode* = enum
    lmStandardCube = 0
    lmEquiAngular = 1

  FaceLutEntry* = object
    srcX*: float32
    srcY*: float32
    dx*: float32
    dy*: float32
    dz*: float32

  ErpWorkspace* = object
    erpRgba*: array[ErpPixels * 4, uint8]
    cubeFaces*: array[NumFaces, array[FacePixels * 4, uint8]]
    faceLut*: array[NumFaces, array[FacePixels, FaceLutEntry]]
