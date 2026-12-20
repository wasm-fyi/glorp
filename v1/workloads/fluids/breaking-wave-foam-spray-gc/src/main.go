package main

import "encoding/binary"

var (
	gWorld FluidWorld
	gPool  WhitewaterPool
)

func fnv1a64(h, v uint64) uint64 {
	h ^= v
	h *= 1099511628211
	return h
}

func quantizeF32(v float32) uint32 {
	if v == 0 {
		v = 0
	}
	clamped := clampF32(v, -128.0, 128.0)
	return uint32(int32(clamped * 4096.0))
}

//go:wasmexport benchmark
func benchmark() uint64 {
	gWorld.InitWave()
	gPool.Reset(0x243f6a8885a308d3)

	h := uint64(14695981039346656037)
	var buf [8]byte

	const NumSteps = 44
	for step := 0; step < NumSteps; step++ {
		gWorld.StepFluid()
		gPool.EmitDiffuseWhitewater(&gWorld)
		gPool.AdvectWhitewater(&gWorld, (step&7) == 7)

		if (step & 3) == 3 {
			packed := (uint64(gPool.ActiveCount) << 32) |
				(uint64(gPool.SprayCount) << 20) |
				(uint64(gPool.FoamCount) << 10) |
				uint64(gPool.BubbleCount)
			binary.LittleEndian.PutUint64(buf[:], packed)
			h = fnv1a64(h, binary.BigEndian.Uint64(buf[:]))
		}
	}

	// Verify whitewater physics genuinely executed and produced spray, foam, and bubbles
	if gPool.TotalEmitted < 20 || gPool.AirTriggers == 0 || gPool.CrestTriggers == 0 {
		return 0xDEAD1001
	}

	h = fnv1a64(h, uint64(gPool.TotalEmitted))
	h = fnv1a64(h, uint64(gPool.AirTriggers))
	h = fnv1a64(h, uint64(gPool.CrestTriggers))

	for i := 0; i < NumFluid; i++ {
		pi := &gWorld.Particles[i]
		h = fnv1a64(h, uint64(quantizeF32(pi.X))|(uint64(quantizeF32(pi.Y))<<32))
		h = fnv1a64(h, uint64(quantizeF32(pi.Vx))|(uint64(quantizeF32(pi.Vy))<<32))
	}

	for i := 0; i < MaxWW; i++ {
		wp := &gPool.Items[i]
		if wp.Kind == WWInactive {
			continue
		}
		h = fnv1a64(h, uint64(wp.Kind)|(uint64(wp.CellCode)<<8))
		h = fnv1a64(h, uint64(quantizeF32(wp.X))|(uint64(quantizeF32(wp.Y))<<32))
	}

	return h
}

func main() {}
