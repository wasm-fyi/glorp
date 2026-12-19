package main

import "math"

const (
	SeqLen     = 256
	HeadDim    = 64
	NumQHeads  = 8
	NumKVHeads = 2
	GQAGroup   = NumQHeads / NumKVHeads
	Br         = 16
	Bc         = 16
	NegInf     = float32(-1e30)
)

type AttentionConfig struct {
	SeqLen     int
	HeadDim    int
	NumQHeads  int
	NumKVHeads int
	Scale      float32
	Causal     bool
	WindowSize int // 0 = full context, >0 = sliding window
}

// SRAMTileScratch holds on-chip tile buffers for FlashAttention-2 forward.
type SRAMTileScratch struct {
	Q [Br][HeadDim]float32
	K [Bc][HeadDim]float32
	V [Bc][HeadDim]float32
	S [Br][Bc]float32
	P [Br][Bc]float32
	O [Br][HeadDim]float32
	M [Br]float32
	L [Br]float32
}

// AttentionWorkspace stores global HBM-equivalent Q, K, V, Output, and LogSumExp tensors.
type AttentionWorkspace struct {
	Q      [NumQHeads * SeqLen * HeadDim]float32
	K      [NumKVHeads * SeqLen * HeadDim]float32
	V      [NumKVHeads * SeqLen * HeadDim]float32
	O      [NumQHeads * SeqLen * HeadDim]float32
	LSE    [NumQHeads * SeqLen]float32
	Scratch SRAMTileScratch
}

func qOffset(head, seq, d int) int {
	return (head*SeqLen+seq)*HeadDim + d
}

func kvOffset(kvHead, seq, d int) int {
	return (kvHead*SeqLen+seq)*HeadDim + d
}

func lseOffset(head, seq int) int {
	return head*SeqLen + seq
}

func splitmix64(s uint64) uint64 {
	s += 0x9e3779b97f4a7c15
	s = (s ^ (s >> 30)) * 0xbf58476d1ce4e5b9
	s = (s ^ (s >> 27)) * 0x94d049bb133111eb
	return s ^ (s >> 31)
}

func uniformFloat(s uint64) float32 {
	// Map 24 bits into [-1.0, 1.0)
	u := float64(s&0xFFFFFF) / float64(0x1000000)
	return float32(2.0*u - 1.0)
}

// InitTensors synthesizes deterministic RoPE-modulated Q, K, V tensors across all heads.
func (ws *AttentionWorkspace) InitTensors(seed uint64) {
	rng := seed

	// Synthesize Q with rotary position embeddings applied per head pair (2k, 2k+1)
	for h := 0; h < NumQHeads; h++ {
		headScale := float32(0.75 + 0.05*float64(h))
		for pos := 0; pos < SeqLen; pos++ {
			base := qOffset(h, pos, 0)
			for p := 0; p < HeadDim; p += 2 {
				rng = splitmix64(rng)
				x0 := uniformFloat(rng) * headScale
				rng = splitmix64(rng)
				x1 := uniformFloat(rng) * headScale

				invFreq := math.Pow(10000.0, -float64(p)/float64(HeadDim))
				angle := float64(pos) * invFreq
				c := float32(math.Cos(angle))
				s := float32(math.Sin(angle))

				ws.Q[base+p] = x0*c - x1*s
				ws.Q[base+p+1] = x0*s + x1*c
			}
		}
	}

	// Synthesize K (RoPE-modulated) and V for KV heads
	for kvh := 0; kvh < NumKVHeads; kvh++ {
		kvScale := float32(0.80 + 0.10*float64(kvh))
		for pos := 0; pos < SeqLen; pos++ {
			base := kvOffset(kvh, pos, 0)
			for p := 0; p < HeadDim; p += 2 {
				rng = splitmix64(rng)
				k0 := uniformFloat(rng) * kvScale
				rng = splitmix64(rng)
				k1 := uniformFloat(rng) * kvScale

				invFreq := math.Pow(10000.0, -float64(p)/float64(HeadDim))
				angle := float64(pos) * invFreq
				c := float32(math.Cos(angle))
				s := float32(math.Sin(angle))

				ws.K[base+p] = k0*c - k1*s
				ws.K[base+p+1] = k0*s + k1*c

				rng = splitmix64(rng)
				ws.V[base+p] = uniformFloat(rng) * 0.9
				rng = splitmix64(rng)
				ws.V[base+p+1] = uniformFloat(rng) * 0.9
			}
		}
	}

	for i := range ws.O {
		ws.O[i] = 0
	}
	for i := range ws.LSE {
		ws.LSE[i] = 0
	}
}
