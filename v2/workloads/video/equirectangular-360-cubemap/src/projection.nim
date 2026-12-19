import types

proc glorpAtan2(y, x: float64): float64 {.importc: "atan2", cdecl.}
proc glorpSqrt(x: float64): float64 {.importc: "glorp_sqrt", cdecl.}
proc glorpTan(x: float64): float64 {.importc: "tan", cdecl.}

proc sample_erp_bicubic_face_simd*(
  erpRgba: ptr uint8;
  erpW: int32;
  erpH: int32;
  faceLut: ptr FaceLutEntry;
  faceOut: ptr uint8;
  facePixels: int32
) {.importc: "sample_erp_bicubic_face_simd", cdecl.}

const
  Pi = 3.14159265358979323846'f64
  QuarterPi = 0.78539816339744830962'f64

proc faceUvToDir(face: FaceId; u, v: float64): tuple[dx, dy, dz: float64] {.inline.} =
  # Standard right-handed cubemap face basis (+X, -X, +Y, -Y, +Z, -Z)
  # v=+1 points up (+Y) for horizontal faces; flip sign so y=0 is top of face
  var x, y, z: float64
  case face
  of facePosX:
    x = 1.0; y = -v; z = -u
  of faceNegX:
    x = -1.0; y = -v; z = u
  of facePosY:
    x = u; y = 1.0; z = v
  of faceNegY:
    x = u; y = -1.0; z = -v
  of facePosZ:
    x = u; y = -v; z = 1.0
  of faceNegZ:
    x = -u; y = -v; z = -1.0

  let invLen = 1.0 / glorpSqrt(x * x + y * y + z * z)
  result = (x * invLen, y * invLen, z * invLen)

proc buildCubeFaceLuts*(ws: var ErpWorkspace; mode: LayoutMode) =
  for fIdx in 0 ..< NumFaces:
    let face = FaceId(fIdx)
    for fy in 0 ..< FaceSize:
      let rawV = (2.0 * (float64(fy) + 0.5) / float64(FaceSize)) - 1.0
      let v = if mode == lmEquiAngular: glorpTan(QuarterPi * rawV) else: rawV
      for fx in 0 ..< FaceSize:
        let rawU = (2.0 * (float64(fx) + 0.5) / float64(FaceSize)) - 1.0
        let u = if mode == lmEquiAngular: glorpTan(QuarterPi * rawU) else: rawU

        let dir = faceUvToDir(face, u, v)
        let lon = glorpAtan2(dir.dx, dir.dz) # [-pi, pi]
        let horiz = glorpSqrt(dir.dx * dir.dx + dir.dz * dir.dz)
        let lat = glorpAtan2(dir.dy, horiz) # [-pi/2, pi/2]

        let erpU = (lon / (2.0 * Pi)) + 0.5
        let erpV = 0.5 - (lat / Pi)
        let srcX = erpU * float64(ErpW) - 0.5
        let srcY = erpV * float64(ErpH) - 0.5

        let pIdx = fy * FaceSize + fx
        ws.faceLut[fIdx][pIdx].srcX = float32(srcX)
        ws.faceLut[fIdx][pIdx].srcY = float32(srcY)
        ws.faceLut[fIdx][pIdx].dx = float32(dir.dx)
        ws.faceLut[fIdx][pIdx].dy = float32(dir.dy)
        ws.faceLut[fIdx][pIdx].dz = float32(dir.dz)

proc projectAllFaces*(ws: var ErpWorkspace) =
  for fIdx in 0 ..< NumFaces:
    sample_erp_bicubic_face_simd(
      addr ws.erpRgba[0],
      int32(ErpW),
      int32(ErpH),
      addr ws.faceLut[fIdx][0],
      addr ws.cubeFaces[fIdx][0],
      int32(FacePixels)
    )
