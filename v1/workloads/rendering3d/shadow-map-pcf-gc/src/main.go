package main

import (
	"encoding/binary"
	"hash/fnv"
	"math"
)

var (
	gMesh   SceneMesh
	gHasher = fnv.New64a()
)

func hashU64(v uint64) {
	var buf [8]byte
	binary.LittleEndian.PutUint64(buf[:], v)
	gHasher.Write(buf[:])
}

func verifyShadowKats(lightVP Mat4) bool {
	// KAT 1: Floor point directly under the central pedestal (0, -1, 0) must be occluded
	shOcc := sampleShadowPCF(lightVP, Vec3{0.0, -0.99, 0.0}, 0.8)
	if shOcc > 0.15 {
		return false
	}
	// KAT 2: Open sunlit corner floor (3.8, -1, -3.8) must be fully unshadowed
	shLit := sampleShadowPCF(lightVP, Vec3{3.8, -0.99, -3.8}, 0.8)
	if shLit < 0.99 {
		return false
	}
	hashU64(uint64(shLit*1000.0) ^ (uint64(shOcc*1000.0) << 16))
	return true
}

//go:wasmexport benchmark
func benchmark() uint64 {
	gHasher.Reset()
	buildShadowScene(&gMesh)

	lightPositions := [2]Vec3{
		{4.6, 6.4, -3.8},
		{-4.2, 6.0, -4.1},
	}
	camPositions := [2]Vec3{
		{0.4, 2.8, -6.2},
		{-3.2, 3.1, -5.4},
	}
	target := Vec3{0.0, -0.1, 0.3}
	up := Vec3{0.0, 1.0, 0.0}

	lightProj := mat4Ortho(-5.6, 5.6, -5.6, 5.6, 0.5, 22.0)
	camProj := mat4Perspective(float32(48.0*math.Pi/180.0), float32(FbW)/float32(FbH), 0.5, 30.0)

	for f := 0; f < 2; f++ {
		lpos := lightPositions[f]
		cpos := camPositions[f]
		lightVP := mat4Mul(lightProj, mat4LookAt(lpos, target, up))
		camVP := mat4Mul(camProj, mat4LookAt(cpos, target, up))
		lightDir := v3Norm(v3Sub(lpos, target))

		var stats RenderStats
		renderShadowPass(&gMesh, lightVP, &stats)

		if f == 0 && !verifyShadowKats(lightVP) {
			return 0xDEAD0006
		}

		renderMainPassPCF(&gMesh, cpos, camVP, lightVP, lightDir, &stats)

		hashU64(uint64(stats.ShadowPixels))
		hashU64(uint64(stats.MainPixels))
		hashU64(stats.PcfLitSum)
		gHasher.Write(gColorBuf[:])

		for i := 0; i < len(gShadowMap); i += 16 {
			hashU64(uint64(gShadowMap[i] * 65535.0))
		}
	}

	return gHasher.Sum64()
}

func main() {}
