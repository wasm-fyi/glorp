package main

import (
	"encoding/binary"
	"hash/fnv"
	"math"
	"sort"
)

var (
	meshes [3]Mesh
	target ToonTarget
	objs   [4]DrawObject
)

//go:export benchmark
func benchmark() uint64 {
	buildTorusMesh(&meshes[0], 1.15, 0.42, 24, 14)
	buildSphereMesh(&meshes[1], 0.85, 14, 20)
	buildOctaCapsuleMesh(&meshes[2], 0.55, 1.4, 12)

	proj := mat4Perspective(0.88, float32(Width)/float32(Height), 0.5, 40.0)
	hasher := fnv.New64a()
	var buf [8]byte

	totalHull := 0
	totalSobel := 0
	totalToon := 0

	for frame := 0; frame < 3; frame++ {
		angle := float32(frame) * 0.65
		eye := Vec3{
			float32(4.4 * math.Cos(float64(angle))),
			2.1 + 0.4*float32(frame),
			float32(4.4 * math.Sin(float64(angle))),
		}
		view := mat4LookAt(eye, Vec3{0, 0.1, 0}, Vec3{0, 1, 0})
		lightWorld := v3Norm(Vec3{0.6, 0.85, 0.55})
		lightView := v3Norm(mat4MulDir(view, lightWorld))

		objs[0] = DrawObject{
			MeshIdx:      0,
			Model:        mat4TRS(Vec3{-1.0, 0.2, 0.2}, 0.4+angle*0.5, 0.55, 0.9),
			BaseColor:    Vec3{0.94, 0.36, 0.24},
			SpecColor:    Vec3{1.0, 0.95, 0.88},
			RimColor:     Vec3{1.0, 0.82, 0.55},
			OutlineThick: 0.065,
		}
		objs[1] = DrawObject{
			MeshIdx:      1,
			Model:        mat4TRS(Vec3{1.25, 0.45, -0.35}, -angle*0.3, 0.1, 1.0),
			BaseColor:    Vec3{0.22, 0.72, 0.92},
			SpecColor:    Vec3{0.95, 0.98, 1.0},
			RimColor:     Vec3{0.65, 0.92, 1.0},
			OutlineThick: 0.055,
		}
		objs[2] = DrawObject{
			MeshIdx:      2,
			Model:        mat4TRS(Vec3{0.05, -0.35, 1.35}, 0.2+angle, 0.25, 0.85),
			BaseColor:    Vec3{0.95, 0.78, 0.22},
			SpecColor:    Vec3{1.0, 0.98, 0.85},
			RimColor:     Vec3{1.0, 0.92, 0.6},
			OutlineThick: 0.05,
		}
		objs[3] = DrawObject{
			MeshIdx:      1,
			Model:        mat4TRS(Vec3{-0.15, -1.05, -1.25}, 0.0, 0.0, 0.7),
			BaseColor:    Vec3{0.42, 0.84, 0.48},
			SpecColor:    Vec3{0.92, 1.0, 0.92},
			RimColor:     Vec3{0.7, 1.0, 0.72},
			OutlineThick: 0.05,
		}

		for i := range objs {
			pos := Vec4{objs[i].Model[12], objs[i].Model[13], objs[i].Model[14], 1.0}
			vp := mat4MulVec4(view, pos)
			objs[i].ViewDepth = -vp.Z
		}
		sort.Slice(objs[:], func(i, j int) bool {
			return objs[i].ViewDepth < objs[j].ViewDepth
		})

		target.Clear()
		// Pass 1: Inverted-hull extruded silhouettes
		for i := range objs {
			target.RenderInvertedHull(&meshes[objs[i].MeshIdx], objs[i], view, proj)
		}
		// Pass 2: Quantized toon ramp + stepped specular + rim
		for i := range objs {
			target.RenderToonPass(&meshes[objs[i].MeshIdx], objs[i], view, proj, lightView)
		}
		// Pass 3: Sobel depth-normal crease edge detection
		target.SobelEdgePostpass()

		totalHull += target.HullPixels
		totalSobel += target.SobelEdges
		totalToon += target.ToonPixels

		for i := 0; i < NumPix; i++ {
			binary.LittleEndian.PutUint32(buf[:4], target.Color[i])
			hasher.Write(buf[:4])
		}
		binary.LittleEndian.PutUint64(buf[:8], uint64(target.HullPixels)^uint64(target.SobelEdges<<24))
		hasher.Write(buf[:8])
	}

	if totalHull < 100 || totalSobel < 100 || totalToon < 2000 {
		return 0xDEAD0001
	}

	return hasher.Sum64()
}

func main() {}
