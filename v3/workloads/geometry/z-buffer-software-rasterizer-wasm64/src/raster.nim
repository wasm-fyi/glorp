{.push checks: off.}

import math3d
import mesh
import tiler

type
  ZMode* = enum
    zmDepth16
    zmDepth32

  RasterStats* = object
    pixelsShaded*: uint32
    earlyZRejects*: uint32
    tilesVisited*: uint32

  Framebuffer* = object
    color*: array[ScreenW * ScreenH, uint32]
    z16*: array[ScreenW * ScreenH, uint16]
    z32*: array[ScreenW * ScreenH, uint32]

proc clearFramebuffer*(fb: var Framebuffer, clearColor: uint32, mode: ZMode) =
  for i in 0 ..< (ScreenW * ScreenH):
    fb.color[i] = clearColor
  if mode == zmDepth16:
    for i in 0 ..< (ScreenW * ScreenH):
      fb.z16[i] = 0xFFFF'u16
  else:
    for i in 0 ..< (ScreenW * ScreenH):
      fb.z32[i] = 0xFFFFFFFF'u32

proc packColor*(r, g, b: float32): uint32 {.inline.} =
  let ri = uint32(if r <= 0.0'f32: 0.0'f32 elif r >= 1.0'f32: 255.0'f32 else: r * 255.0'f32)
  let gi = uint32(if g <= 0.0'f32: 0.0'f32 elif g >= 1.0'f32: 255.0'f32 else: g * 255.0'f32)
  let bi = uint32(if b <= 0.0'f32: 0.0'f32 elif b >= 1.0'f32: 255.0'f32 else: b * 255.0'f32)
  ri or (gi shl 8) or (bi shl 16) or 0xFF000000'u32

proc rasterizeTiles*(tb: TileBinner, fb: var Framebuffer, mode: ZMode, useTexturedLighting: bool): RasterStats =
  let lightDir = normalize(vec3(0.45'f32, 0.80'f32, 0.55'f32))

  for ty in 0 ..< TilesY:
    let baseY = ty * TileSize
    for tx in 0 ..< TilesX:
      let tileId = ty * TilesX + tx
      var nodeIdx = tb.tileHead[tileId]
      if nodeIdx < 0:
        continue
      inc result.tilesVisited
      let baseX = tx * TileSize

      while nodeIdx >= 0:
        let tri = addr tb.tris[tb.nodes[nodeIdx].triIdx]
        nodeIdx = tb.nodes[nodeIdx].next

        let xStart = max(baseX, tri.minX)
        let xEnd = min(baseX + TileSize - 1, tri.maxX)
        let yStart = max(baseY, tri.minY)
        let yEnd = min(baseY + TileSize - 1, tri.maxY)
        if xStart > xEnd or yStart > yEnd:
          continue

        let pxStart = (xStart shl 4) + 8
        let pyStart = (yStart shl 4) + 8

        let stepX0 = tri.a0 shl 4
        let stepY0 = tri.b0 shl 4
        let stepX1 = tri.a1 shl 4
        let stepY1 = tri.b1 shl 4
        let stepX2 = tri.a2 shl 4
        let stepY2 = tri.b2 shl 4

        var rowE0 = evalEdge(tri.a0, tri.b0, tri.c0, pxStart, pyStart) + tri.bias0
        var rowE1 = evalEdge(tri.a1, tri.b1, tri.c1, pxStart, pyStart) + tri.bias1
        var rowE2 = evalEdge(tri.a2, tri.b2, tri.c2, pxStart, pyStart) + tri.bias2

        for y in yStart .. yEnd:
          var e0 = rowE0
          var e1 = rowE1
          var e2 = rowE2
          let rowOff = y * ScreenW

          for x in xStart .. xEnd:
            if (e0 or e1 or e2) >= 0'i64:
              let w0 = float32(e1) * tri.invArea
              let w1 = float32(e2) * tri.invArea
              let w2 = float32(e0) * tri.invArea

              let z = w0 * tri.v0.zNdc + w1 * tri.v1.zNdc + w2 * tri.v2.zNdc
              let idx = rowOff + x

              var depthPass = false
              if mode == zmDepth16:
                let zq = uint16(z * 65535.0'f32)
                if zq < fb.z16[idx]:
                  fb.z16[idx] = zq
                  depthPass = true
              else:
                let zq = uint32(float64(z) * 4294967295.0'f64)
                if zq < fb.z32[idx]:
                  fb.z32[idx] = zq
                  depthPass = true

              if depthPass:
                inc result.pixelsShaded
                let invW = w0 * tri.v0.invW + w1 * tri.v1.invW + w2 * tri.v2.invW
                let w = if invW > 1e-8'f32: 1.0'f32 / invW else: 1.0'f32

                let r = (w0 * tri.v0.rOverW + w1 * tri.v1.rOverW + w2 * tri.v2.rOverW) * w
                let g = (w0 * tri.v0.gOverW + w1 * tri.v1.gOverW + w2 * tri.v2.gOverW) * w
                let b = (w0 * tri.v0.bOverW + w1 * tri.v1.bOverW + w2 * tri.v2.bOverW) * w

                if useTexturedLighting:
                  let u = (w0 * tri.v0.uOverW + w1 * tri.v1.uOverW + w2 * tri.v2.uOverW) * w
                  let v = (w0 * tri.v0.vOverW + w1 * tri.v1.vOverW + w2 * tri.v2.vOverW) * w
                  let tex = sampleTexture(u, v)

                  let nx = (w0 * tri.v0.nxOverW + w1 * tri.v1.nxOverW + w2 * tri.v2.nxOverW) * w
                  let ny = (w0 * tri.v0.nyOverW + w1 * tri.v1.nyOverW + w2 * tri.v2.nyOverW) * w
                  let nz = (w0 * tri.v0.nzOverW + w1 * tri.v1.nzOverW + w2 * tri.v2.nzOverW) * w
                  let nrm = normalize(vec3(nx, ny, nz))
                  let ndotl = max(0.0'f32, dot(nrm, lightDir))
                  let shade = 0.22'f32 + 0.78'f32 * ndotl

                  fb.color[idx] = packColor(r * tex.x * shade, g * tex.y * shade, b * tex.z * shade)
                else:
                  fb.color[idx] = packColor(r, g, b)
              else:
                inc result.earlyZRejects

            e0 += stepX0
            e1 += stepX1
            e2 += stepX2

          rowE0 += stepY0
          rowE1 += stepY1
          rowE2 += stepY2
