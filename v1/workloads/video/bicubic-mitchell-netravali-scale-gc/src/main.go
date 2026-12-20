package main

import (
	"encoding/binary"
	"hash/fnv"
	"math"
)

func synthesizeTestFrame(ws *ScalerWorkspace, w, h, variant int) {
	for y := 0; y < h; y++ {
		ny := float64(y) / float64(h)
		for x := 0; x < w; x++ {
			nx := float64(x) / float64(w)
			idx := (y*w + x) * 4

			// High-frequency zone plate + crisp chroma bars + diagonal edges
			dx := nx - 0.5
			dy := ny - 0.5
			r2 := dx*dx + dy*dy
			zone := 127.5 + 110.0*math.Sin(48.0*r2+float64(variant)*0.7)

			checker := 0.0
			if ((x/8)+(y/8))&1 == 0 {
				checker = 36.0
			}
			edge := 0.0
			if x*3+y*2 > w*2 {
				edge = 42.0
			}

			r := clampByte(float32(zone*0.65 + nx*80.0 + checker))
			g := clampByte(float32(zone*0.55 + ny*90.0 + edge))
			b := clampByte(float32(200.0 - zone*0.5 + (nx-ny)*60.0))

			ws.SrcFrame[idx+0] = r
			ws.SrcFrame[idx+1] = g
			ws.SrcFrame[idx+2] = b
			ws.SrcFrame[idx+3] = 255
		}
	}
}

func checkUnityAndConstant(ws *ScalerWorkspace) bool {
	// 1. Partition of unity for Mitchell-Netravali B=1/3, C=1/3
	buildPhaseLUT(&ws.PhaseLUT, 1.0/3.0, 1.0/3.0)
	for p := 0; p < PhaseN; p++ {
		sum := ws.PhaseLUT[p].W[0] + ws.PhaseLUT[p].W[1] + ws.PhaseLUT[p].W[2] + ws.PhaseLUT[p].W[3]
		if math.Abs(float64(sum)-1.0) > 1e-4 {
			return false
		}
	}

	// 2. Constant frame invariance under scaling
	const w, h = 48, 32
	for i := 0; i < w*h*4; i += 4 {
		ws.SrcFrame[i+0] = 173
		ws.SrcFrame[i+1] = 92
		ws.SrcFrame[i+2] = 44
		ws.SrcFrame[i+3] = 255
	}
	scaleSeparableBicubic(ws, w, h, 96, 64, 1.0/3.0, 1.0/3.0)
	for i := 0; i < 96*64*4; i += 4 {
		if ws.DstFrame[i+0] != 173 || ws.DstFrame[i+1] != 92 || ws.DstFrame[i+2] != 44 || ws.DstFrame[i+3] != 255 {
			return false
		}
	}
	return true
}

var gHasher = fnv.New64a()

//go:wasmexport benchmark
func benchmark() uint64 {
	if !checkUnityAndConstant(&gWS) {
		return 0xDEAD0001
	}

	gHasher.Reset()
	h := gHasher
	var buf [8]byte

	type scaleJob struct {
		sw, sh int
		dw, dh int
		b, c   float64
	}

	jobs := [4]scaleJob{
		{96, 64, 192, 128, 1.0 / 3.0, 1.0 / 3.0},   // 2x Mitchell-Netravali upscale
		{192, 128, 80, 54, 1.0 / 3.0, 1.0 / 3.0},   // downscale
		{128, 96, 160, 90, 1.0 / 3.0, 1.0 / 3.0},   // non-uniform aspect resample
		{128, 96, 192, 128, 0.0, 0.5},              // Catmull-Rom sharp comparison pass
	}

	for idx, job := range jobs {
		synthesizeTestFrame(&gWS, job.sw, job.sh, idx)
		scaleSeparableBicubic(&gWS, job.sw, job.sh, job.dw, job.dh, job.b, job.c)

		n := job.dw * job.dh * 4
		h.Write(gWS.DstFrame[:n])

		binary.LittleEndian.PutUint32(buf[0:4], uint32(job.dw))
		binary.LittleEndian.PutUint32(buf[4:8], uint32(job.dh))
		h.Write(buf[:])
	}

	return h.Sum64()
}

func main() {}
