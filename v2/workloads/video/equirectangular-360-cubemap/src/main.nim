import types
import erp_scene
import projection

var gWs: ErpWorkspace

proc fnv1a64(h, v: uint64): uint64 {.inline.} =
  result = (h xor v) * 1099511628211'u64

proc hashFace(h: uint64; fIdx: int): uint64 =
  var acc = h
  let n = FacePixels * 4
  var i = 0
  while i + 3 < n:
    let word = uint64(gWs.cubeFaces[fIdx][i + 0]) or
               (uint64(gWs.cubeFaces[fIdx][i + 1]) shl 8) or
               (uint64(gWs.cubeFaces[fIdx][i + 2]) shl 16) or
               (uint64(gWs.cubeFaces[fIdx][i + 3]) shl 24)
    acc = fnv1a64(acc, word)
    i += 4
  result = acc

proc verifyProjectionInvariants(): bool =
  buildCubeFaceLuts(gWs, lmStandardCube)
  synthesizeErpFrame(gWs, 0.0'f64)
  projectAllFaces(gWs)

  # 1. Check orthogonality and unit length of +X, +Y, +Z face centers
  let mid = (FaceSize div 2) * FaceSize + (FaceSize div 2)
  let cx = gWs.faceLut[ord(facePosX)][mid]
  let cy = gWs.faceLut[ord(facePosY)][mid]
  let cz = gWs.faceLut[ord(facePosZ)][mid]
  let dotXY = cx.dx * cy.dx + cx.dy * cy.dy + cx.dz * cy.dz
  let dotXZ = cx.dx * cz.dx + cx.dy * cz.dy + cx.dz * cz.dz
  let normY = cy.dx * cy.dx + cy.dy * cy.dy + cy.dz * cy.dz
  if (if dotXY < 0.0'f32: -dotXY else: dotXY) > 0.05'f32: return false
  if (if dotXZ < 0.0'f32: -dotXZ else: dotXZ) > 0.05'f32: return false
  if (if normY < 1.0'f32: 1.0'f32 - normY else: normY - 1.0'f32) > 0.01'f32: return false

  # 2. Zenith (+Y center) must be sky blue (B > R), Nadir (-Y center) must be terrain (G > B)
  let midOff = mid * 4
  let skyR = gWs.cubeFaces[ord(facePosY)][midOff + 0]
  let skyB = gWs.cubeFaces[ord(facePosY)][midOff + 2]
  let gndG = gWs.cubeFaces[ord(faceNegY)][midOff + 1]
  let gndB = gWs.cubeFaces[ord(faceNegY)][midOff + 2]
  if skyB <= skyR: return false
  if gndG <= gndB: return false

  # 3. Seamless horizon continuity between right edge of +Z face and left edge of +X face
  let row = FaceSize div 2
  let pZ = (row * FaceSize + (FaceSize - 1)) * 4
  let pX = (row * FaceSize + 0) * 4
  let diffR = abs(int(gWs.cubeFaces[ord(facePosZ)][pZ + 0]) - int(gWs.cubeFaces[ord(facePosX)][pX + 0]))
  let diffG = abs(int(gWs.cubeFaces[ord(facePosZ)][pZ + 1]) - int(gWs.cubeFaces[ord(facePosX)][pX + 1]))
  let diffB = abs(int(gWs.cubeFaces[ord(facePosZ)][pZ + 2]) - int(gWs.cubeFaces[ord(facePosX)][pX + 2]))
  if diffR + diffG + diffB > 36: return false

  result = true

proc benchmark*(): uint64 {.exportc, cdecl.} =
  if not verifyProjectionInvariants():
    return 0xDEAD0001'u64

  var digest = 14695981039346656037'u64

  const layouts: array[2, LayoutMode] = [lmStandardCube, lmEquiAngular]
  const yaws: array[2, float64] = [0.0'f64, 0.78539816339'f64]

  for lIdx in 0 ..< layouts.len:
    buildCubeFaceLuts(gWs, layouts[lIdx])
    for yIdx in 0 ..< yaws.len:
      synthesizeErpFrame(gWs, yaws[yIdx])
      projectAllFaces(gWs)
      for fIdx in 0 ..< NumFaces:
        digest = hashFace(digest, fIdx)

  result = digest
