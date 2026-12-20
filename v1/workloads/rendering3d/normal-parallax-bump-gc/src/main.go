package main

import (
	"encoding/binary"
	"hash/fnv"
	"math"
)

var gScene PomScene

//go:wasmexport benchmark
func benchmark() uint64 {
	buildStoneReliefTextures(&gScene)

	camPos := Vec3{0.0, 0.1, 2.35}
	lights := [2]Vec3{
		{1.65, 1.35, 1.45},
		{-1.85, 0.55, 1.15},
	}

	// Two tilted planar stone panels showcasing steep grazing POM & relief shadows
	makePanel := func(cx, cy, cz, yaw, pitch, half float64) [4]PomVertex {
		// Local corners (-1,-1), (1,-1), (1,1), (-1,1)
		sy, cyw := math.Sincos(yaw)
		sp, cp := math.Sincos(pitch)
		rot := func(x, y, z float64) Vec3 {
			// Pitch around X, then Yaw around Y
			y1 := y*cp - z*sp
			z1 := y*sp + z*cp
			x2 := x*cyw + z1*sy
			z2 := -x*sy + z1*cyw
			return Vec3{x2, y1, z2}
		}
		T := vNorm(rot(1, 0, 0))
		B := vNorm(rot(0, 1, 0))
		N := vNorm(rot(0, 0, 1))
		corners := [4][4]float64{
			{-half, -half, 0.0, 0.0},
			{half, -half, 1.5, 0.0},
			{half, half, 1.5, 1.5},
			{-half, half, 0.0, 1.5},
		}
		var out [4]PomVertex
		for i := 0; i < 4; i++ {
			rp := rot(corners[i][0], corners[i][1], 0.0)
			out[i] = PomVertex{
				Pos:     Vec3{cx + rp.X, cy + rp.Y, cz + rp.Z},
				Normal:  N,
				Tangent: T,
				Bitang:  B,
				U:       corners[i][2],
				V:       corners[i][3],
			}
		}
		return out
	}

	q1 := makePanel(-0.55, 0.0, 0.15, 0.52, -0.18, 0.85)
	q2 := makePanel(0.58, -0.05, 0.05, -0.62, 0.22, 0.82)

	h := fnv.New64a()
	var buf [8]byte

	for f := 0; f < 2; f++ {
		for i := 0; i < FbW*FbH; i++ {
			gScene.FbRGBA[i] = 0xFF14181E
			gScene.ZBuf[i] = 1e9
		}
		renderPomQuad(&gScene, q1, camPos, lights[f])
		renderPomQuad(&gScene, q2, camPos, lights[f])

		for i := 0; i < FbW*FbH; i++ {
			binary.LittleEndian.PutUint32(buf[:4], gScene.FbRGBA[i])
			_, _ = h.Write(buf[:4])
		}
	}

	return h.Sum64()
}

func main() {}
