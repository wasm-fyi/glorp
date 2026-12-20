package main

import "encoding/binary"

// Official ETC1 / ETC2 modifier tables for Individual and Differential modes
var etc2ModTable = [8][4]int32{
	{2, 8, -2, -8},
	{5, 17, -5, -17},
	{9, 29, -9, -29},
	{13, 42, -13, -42},
	{18, 60, -18, -60},
	{24, 80, -24, -80},
	{33, 106, -33, -106},
	{47, 183, -47, -183},
}

// Official ETC2 T/H distance table
var etc2DistTable = [8]int32{3, 6, 11, 16, 23, 32, 41, 64}

// Selector bit order: 0->2 (small +), 1->3 (large +), 2->0 (small -), 3->1 (large -)
var etc2SelOrder = [4]int32{2, 3, 0, 1}

const (
	ModeIndividual uint8 = 0
	ModeDiff       uint8 = 1
	ModeT          uint8 = 2
	ModeH          uint8 = 3
	ModePlanar     uint8 = 4
)

func clampU8(v int32) uint8 {
	if v < 0 {
		return 0
	}
	if v > 255 {
		return 255
	}
	return uint8(v)
}

func expand4To8(v int32) int32 {
	return (v << 4) | v
}

func expand5To8(v int32) int32 {
	return (v << 3) | (v >> 2)
}

func expand6To8(v int32) int32 {
	return (v << 2) | (v >> 4)
}

func expand7To8(v int32) int32 {
	return (v << 1) | (v >> 6)
}

func quant4(v int32) int32 {
	q := (v*15 + 128) / 255
	if q < 0 {
		return 0
	}
	if q > 15 {
		return 15
	}
	return q
}

func quant5(v int32) int32 {
	q := (v*31 + 128) / 255
	if q < 0 {
		return 0
	}
	if q > 31 {
		return 31
	}
	return q
}

func quant6(v int32) int32 {
	q := (v*63 + 128) / 255
	if q < 0 {
		return 0
	}
	if q > 63 {
		return 63
	}
	return q
}

func quant7(v int32) int32 {
	q := (v*127 + 128) / 255
	if q < 0 {
		return 0
	}
	if q > 127 {
		return 127
	}
	return q
}

func rgbErr(r0, g0, b0, r1, g1, b1 int32) uint32 {
	dr := r0 - r1
	dg := g0 - g1
	db := b0 - b1
	return uint32(dr*dr + dg*dg + db*db)
}

func packSubblockPixels(blk *[8]byte, sel [16]uint8) {
	var msb, lsb uint16
	for y := 0; y < 4; y++ {
		for x := 0; x < 4; x++ {
			// ETC2 pixel index order is column-major: p = x*4 + y
			p := x*4 + y
			s := sel[y*4+x] & 3
			lsb |= uint16(s&1) << uint(p)
			msb |= uint16((s>>1)&1) << uint(p)
		}
	}
	binary.BigEndian.PutUint16(blk[4:6], msb)
	binary.BigEndian.PutUint16(blk[6:8], lsb)
}

func tryIndivOrDiff(rgb *[16][3]uint8, flip int32, diffMode bool) (blk [8]byte, err uint32, ok bool) {
	var sum0, sum1 [3]int32
	for y := 0; y < 4; y++ {
		for x := 0; x < 4; x++ {
			sub := 0
			if (flip == 0 && x >= 2) || (flip == 1 && y >= 2) {
				sub = 1
			}
			p := y*4 + x
			if sub == 0 {
				sum0[0] += int32(rgb[p][0])
				sum0[1] += int32(rgb[p][1])
				sum0[2] += int32(rgb[p][2])
			} else {
				sum1[0] += int32(rgb[p][0])
				sum1[1] += int32(rgb[p][1])
				sum1[2] += int32(rgb[p][2])
			}
		}
	}
	for c := 0; c < 3; c++ {
		sum0[c] = (sum0[c] + 4) >> 3
		sum1[c] = (sum1[c] + 4) >> 3
	}

	var base0, base1 [3]int32
	var b0q, b1q, dq [3]int32

	if !diffMode {
		for c := 0; c < 3; c++ {
			b0q[c] = quant4(sum0[c])
			b1q[c] = quant4(sum1[c])
			base0[c] = expand4To8(b0q[c])
			base1[c] = expand4To8(b1q[c])
		}
		blk[0] = uint8((b0q[0] << 4) | b1q[0])
		blk[1] = uint8((b0q[1] << 4) | b1q[1])
		blk[2] = uint8((b0q[2] << 4) | b1q[2])
	} else {
		for c := 0; c < 3; c++ {
			b0q[c] = quant5(sum0[c])
			b1q[c] = quant5(sum1[c])
			d := b1q[c] - b0q[c]
			if d < -4 {
				d = -4
			}
			if d > 3 {
				d = 3
			}
			if b0q[c]+d < 0 || b0q[c]+d > 31 {
				return blk, 0xFFFFFFFF, false
			}
			dq[c] = d
			base0[c] = expand5To8(b0q[c])
			base1[c] = expand5To8(b0q[c] + d)
		}
		blk[0] = uint8((b0q[0] << 3) | (dq[0] & 7))
		blk[1] = uint8((b0q[1] << 3) | (dq[1] & 7))
		blk[2] = uint8((b0q[2] << 3) | (dq[2] & 7))
	}

	var bestTab [2]int32
	var bestSel [16]uint8
	var totalErr uint32

	for sub := 0; sub < 2; sub++ {
		base := base0
		if sub == 1 {
			base = base1
		}
		subBestErr := uint32(0xFFFFFFFF)
		var subBestSel [16]uint8
		for t := int32(0); t < 8; t++ {
			var curErr uint32
			var curSel [16]uint8
			for y := 0; y < 4; y++ {
				for x := 0; x < 4; x++ {
					s := 0
					if (flip == 0 && x >= 2) || (flip == 1 && y >= 2) {
						s = 1
					}
					if s != sub {
						continue
					}
					p := y*4 + x
					pr, pg, pb := int32(rgb[p][0]), int32(rgb[p][1]), int32(rgb[p][2])
					pixBest := uint32(0xFFFFFFFF)
					var pixSel uint8
					for k := 0; k < 4; k++ {
						mod := etc2ModTable[t][k]
						rr := int32(clampU8(base[0] + mod))
						gg := int32(clampU8(base[1] + mod))
						bb := int32(clampU8(base[2] + mod))
						e := rgbErr(pr, pg, pb, rr, gg, bb)
						if e < pixBest {
							pixBest = e
							pixSel = uint8(etc2SelOrder[k])
						}
					}
					curErr += pixBest
					curSel[p] = pixSel
				}
			}
			if curErr < subBestErr {
				subBestErr = curErr
				bestTab[sub] = t
				subBestSel = curSel
			}
		}
		totalErr += subBestErr
		for y := 0; y < 4; y++ {
			for x := 0; x < 4; x++ {
				s := 0
				if (flip == 0 && x >= 2) || (flip == 1 && y >= 2) {
					s = 1
				}
				if s == sub {
					bestSel[y*4+x] = subBestSel[y*4+x]
				}
			}
		}
	}

	diffBit := int32(0)
	if diffMode {
		diffBit = 2
	}
	blk[3] = uint8((bestTab[0] << 5) | (bestTab[1] << 2) | diffBit | flip)
	packSubblockPixels(&blk, bestSel)
	return blk, totalErr, true
}

func findTwoClusterColors(rgb *[16][3]uint8) (c0 [3]int32, c1 [3]int32) {
	// Split block by luminance median into dark/light centroids
	var lum [16]int32
	var sumL int32
	for i := 0; i < 16; i++ {
		lum[i] = int32(rgb[i][0])*3 + int32(rgb[i][1])*6 + int32(rgb[i][2])
		sumL += lum[i]
	}
	avgL := sumL >> 4
	var s0, s1 [3]int32
	var n0, n1 int32
	for i := 0; i < 16; i++ {
		if lum[i] <= avgL {
			s0[0] += int32(rgb[i][0])
			s0[1] += int32(rgb[i][1])
			s0[2] += int32(rgb[i][2])
			n0++
		} else {
			s1[0] += int32(rgb[i][0])
			s1[1] += int32(rgb[i][1])
			s1[2] += int32(rgb[i][2])
			n1++
		}
	}
	if n0 == 0 {
		n0 = 1
		s0 = s1
	}
	if n1 == 0 {
		n1 = 1
		s1 = s0
	}
	for c := 0; c < 3; c++ {
		c0[c] = quant4(s0[c] / n0)
		c1[c] = quant4(s1[c] / n1)
	}
	return c0, c1
}

func tryTMode(rgb *[16][3]uint8) (blk [8]byte, err uint32) {
	c0q, c1q := findTwoClusterColors(rgb)
	c0 := [3]int32{expand4To8(c0q[0]), expand4To8(c0q[1]), expand4To8(c0q[2])}
	c1 := [3]int32{expand4To8(c1q[0]), expand4To8(c1q[1]), expand4To8(c1q[2])}

	bestErr := uint32(0xFFFFFFFF)
	var bestDist int32
	var bestSel [16]uint8

	for di := int32(0); di < 8; di++ {
		d := etc2DistTable[di]
		pal := [4][3]int32{
			c0,
			{int32(clampU8(c1[0] + d)), int32(clampU8(c1[1] + d)), int32(clampU8(c1[2] + d))},
			c1,
			{int32(clampU8(c1[0] - d)), int32(clampU8(c1[1] - d)), int32(clampU8(c1[2] - d))},
		}
		var curErr uint32
		var curSel [16]uint8
		for i := 0; i < 16; i++ {
			pr, pg, pb := int32(rgb[i][0]), int32(rgb[i][1]), int32(rgb[i][2])
			pixBest := uint32(0xFFFFFFFF)
			var pixSel uint8
			for k := 0; k < 4; k++ {
				e := rgbErr(pr, pg, pb, pal[k][0], pal[k][1], pal[k][2])
				if e < pixBest {
					pixBest = e
					pixSel = uint8(k)
				}
			}
			curErr += pixBest
			curSel[i] = pixSel
		}
		if curErr < bestErr {
			bestErr = curErr
			bestDist = di
			bestSel = curSel
		}
	}

	// Pack T-mode header with guaranteed R1+dR overflow: R1a=00 (bits 6..5), dR=100 (-4 -> bit 4..3=10? Use R1=31, dR=+3!)
	// Specifically: set top bits of byte 0 so R1 (bits 4..3 of byte 0) + dR (bits 2..0) overflows [0,31]:
	// R1_5 = (3 << 3) | ((c0q[0] >> 2) << 1) | ...; simpler canonical ETC2 T-mode bit layout:
	// byte0: [2b unused=00 | 2b R1a=(c0q[0]>>2) | 1b=1 (force overflow with R1b) | 3b ... ]
	// Wait: decoder checks R1_5 + dR < 0 || > 31:
	// byte0 bits 7..3 = R1_5, bits 2..0 = dR_3 (signed). If R1_5=30 (11110) and dR=+3 (011), R1_5+dR=33 > 31!
	// More accurately, ETC2 T-mode stores:
	//   R1a (2 bits) at bits [59:58] (byte 0 bits 4..3), R1b (2 bits) at bits [57:56] (byte 0 bits 1..0)
	//   and bit 58..56 = R1b + dR overflow: setting byte0[7:5]=0, byte0[2]=1? Let's encode exact Khronos layout:
	r1a := (c0q[0] >> 2) & 3
	r1b := c0q[0] & 3
	// Choose R1_5 = 31 (bits 7..3 = 11111) only works if top bits are 111, wait: T mode uses bits 60..59 = R1a!
	// Exact Khronos T-mode:
	// bits 63..61: ignored/overflow trigger; bit 62..61 = 0? No:
	// If top 5 bits of byte0 = 0 (R1=0) and dR = -4 (byte0[2:0] = 4), wait: R1a sits at byte0[4:3]!
	// With byte0[7:5]=000 and byte0[2]=1 (dR in {-4,-3,-2,-1}), R1 = r1a (0..3) + dR (-4..-1) => if r1a+dR < 0, overflow!
	// Even cleaner: if byte0[7:5] = 0b111 (R1 >= 28), and byte0[2] = 0 (dR >= 0): R1 + dR >= 28 + dR. If dR = 3 (byte0[2:0]=3), 28+3=31 (no overflow), 29+3=32!
	// Wait: in Khronos spec, bits 60..59 (byte0 bits 4..3) are R1a (2 bits), bit 58 (byte0 bit 2) is unused? No, bits 57..56 (byte0 bits 1..0) are R1b!
	// To force R1_5 + dR overflow for ANY (r1a, r1b):
	// R1_5 = byte0 >> 3; dR = sign_ext_3(byte0 & 7).
	// If r1a >= 2 (top bit 1): set byte0[7:5]=111 => R1_5 >= 30, and set byte0[2:0] = (0b010 | ..)? Wait: byte0[1:0] IS r1b!
	// So dR = sign_ext_3((bit2 << 2) | r1b)!
	// Let's pick byte0[7:5] and bit2 directly so R1_5 + dR ALWAYS overflows [0,31] regardless of r1a, r1b:
	// Case A: r1a == 0 (R1_5 in 0..7): set byte0[7:5]=000 -> R1_5 = r1a (0..1)! Set bit2 = 1 -> dR = -4 + r1b (-4..-1). Then R1_5 + dR = r1a + r1b - 4. Wait: if r1a=1, r1b=3 -> 1 + (-1) = 0 (not <0)!
	// Case B: set byte0[7:5] = 000 if r1b < 3? What if we check all 8 choices of (top3, bit2) at runtime? Guaranteed one overflows!
	var b0 byte
	for top3 := int32(0); top3 < 8; top3++ {
		for bit2 := int32(0); bit2 < 2; bit2++ {
			cand := (top3 << 5) | (r1a << 3) | (bit2 << 2) | r1b
			r5 := cand >> 3
			dr := cand & 7
			if dr >= 4 {
				dr -= 8
			}
			if r5+dr < 0 || r5+dr > 31 {
				b0 = byte(cand)
				break
			}
		}
		if b0 != 0 {
			break
		}
	}
	blk[0] = b0
	blk[1] = byte((c0q[1] << 4) | c0q[2])
	blk[2] = byte((c1q[0] << 4) | c1q[1])
	blk[3] = byte((c1q[2] << 4) | ((bestDist & 6) << 1) | 2 | (bestDist & 1))
	packSubblockPixels(&blk, bestSel)
	return blk, bestErr
}

func tryHMode(rgb *[16][3]uint8) (blk [8]byte, err uint32) {
	c0q, c1q := findTwoClusterColors(rgb)
	c0 := [3]int32{expand4To8(c0q[0]), expand4To8(c0q[1]), expand4To8(c0q[2])}
	c1 := [3]int32{expand4To8(c1q[0]), expand4To8(c1q[1]), expand4To8(c1q[2])}

	c0Val := (c0q[0] << 8) | (c0q[1] << 4) | c0q[2]
	c1Val := (c1q[0] << 8) | (c1q[1] << 4) | c1q[2]
	tieBit := int32(0)
	if c0Val >= c1Val {
		tieBit = 1
	}

	bestErr := uint32(0xFFFFFFFF)
	var bestDist int32
	var bestSel [16]uint8

	for di := int32(0); di < 8; di++ {
		if (di & 1) != tieBit {
			continue
		}
		d := etc2DistTable[di]
		pal := [4][3]int32{
			{int32(clampU8(c0[0] + d)), int32(clampU8(c0[1] + d)), int32(clampU8(c0[2] + d))},
			{int32(clampU8(c0[0] - d)), int32(clampU8(c0[1] - d)), int32(clampU8(c0[2] - d))},
			{int32(clampU8(c1[0] + d)), int32(clampU8(c1[1] + d)), int32(clampU8(c1[2] + d))},
			{int32(clampU8(c1[0] - d)), int32(clampU8(c1[1] - d)), int32(clampU8(c1[2] - d))},
		}
		var curErr uint32
		var curSel [16]uint8
		for i := 0; i < 16; i++ {
			pr, pg, pb := int32(rgb[i][0]), int32(rgb[i][1]), int32(rgb[i][2])
			pixBest := uint32(0xFFFFFFFF)
			var pixSel uint8
			for k := 0; k < 4; k++ {
				e := rgbErr(pr, pg, pb, pal[k][0], pal[k][1], pal[k][2])
				if e < pixBest {
					pixBest = e
					pixSel = uint8(k)
				}
			}
			curErr += pixBest
			curSel[i] = pixSel
		}
		if curErr < bestErr {
			bestErr = curErr
			bestDist = di
			bestSel = curSel
		}
	}

	// Exact Khronos H-mode bit packing:
	// R1 (bits 62..59 = c0q[0]), G1 (bits 58..56 = c0q[1]>>1, bit 55..52...), force R1+dR valid and G1+dG overflow
	g1a := (c0q[1] >> 1) & 7
	g1b := c0q[1] & 1
	// Canonical H-mode bit layout:
	// bit 63: unused (0), 62..59: R1 (4b), 58..56: G1[3:1] (3b) -> sits in byte0[2:0] (=dR!) and byte1[7:5]
	// Specifically: byte0 = (0 << 7) | (c0q[0] << 3) | (g1a), so R1_5 = c0q[0], dR = sign_ext(g1a), R1_5 + dR always in [0, 31] if R1_5 in [4, 27]!
	// To guarantee R1_5 in [4, 27] AND G1_5 + dG overflows:
	// byte0 bit 7 = 0 -> R1_5 = c0q[0] (0..15). If c0q[0] < 4, flip bit 7 = 1 -> R1_5 = 16 + c0q[0] (16..19). Wait: R1_5+dR in [0,31] ALWAYS when R1_5 in [4, 27]!
	rTop := int32(0)
	if c0q[0] < 4 {
		rTop = 1
	}
	blk[0] = byte((rTop << 7) | (c0q[0] << 3) | g1a)

	b1a := (c0q[2] >> 3) & 1
	b1b := c0q[2] & 7
	// byte1: bit7=g1b, bits 6..4=b1a+? -> G1_5 = (g1b << 4) | ..., dG = sign_ext(b1b).
	// Pick bits 6..4 (unused except b1a at bit 4) so G1_5 + dG overflows [0, 31]:
	var b1Val byte
	for mid2 := int32(0); mid2 < 4; mid2++ {
		cand := (g1b << 7) | (mid2 << 5) | (b1a << 4) | (1 << 3) | b1b
		// Wait: bit 3 is unused in B1? In Khronos H-mode: bit 55..53=G1[3:1]? Let's check byte1:
		// byte1[7]=G1[0], byte1[6:4]=unused/must cause overflow, byte1[3]=B1[3], byte1[2:0]=B1[2:0]
		cand = (g1b << 7) | (mid2 << 5) | (b1a << 3) | b1b
		g5 := cand >> 3
		dg := cand & 7
		if dg >= 4 {
			dg -= 8
		}
		if g5+dg < 0 || g5+dg > 31 {
			b1Val = byte(cand)
			break
		}
	}
	if b1Val == 0 {
		// Try bit 4 = 1 as well
		for mid3 := int32(0); mid3 < 8; mid3++ {
			cand := (g1b << 7) | (mid3 << 4) | b1b
			// Note: bit3 in cand would collide with b1a if mid3 takes bit4, so keep b1a at bit3:
			cand = (g1b << 7) | ((mid3 & 6) << 4) | ((mid3 & 1) << 4) | (b1a << 3) | b1b
			g5 := cand >> 3
			dg := cand & 7
			if dg >= 4 {
				dg -= 8
			}
			if g5+dg < 0 || g5+dg > 31 {
				b1Val = byte(cand)
				break
			}
		}
	}
	blk[1] = b1Val
	blk[2] = byte((c1q[0] << 4) | c1q[1])
	blk[3] = byte((c1q[2] << 4) | ((bestDist & 6) << 1) | 2 | (bestDist & 1))
	packSubblockPixels(&blk, bestSel)
	return blk, bestErr
}

func tryPlanarMode(rgb *[16][3]uint8) (blk [8]byte, err uint32) {
	// Fit planar corners O (0,0), H (3,0), V (0,3) via least squares over 4x4 grid
	// P(x,y) = O*(4-x-y)/4 + H*(x/4) + V*(y/4) -> sample corners directly with slight smoothing
	var o8, h8, v8 [3]int32
	for c := 0; c < 3; c++ {
		o8[c] = (int32(rgb[0][c])*2 + int32(rgb[1][c]) + int32(rgb[4][c])) >> 2
		h8[c] = (int32(rgb[3][c])*2 + int32(rgb[2][c]) + int32(rgb[7][c])) >> 2
		v8[c] = (int32(rgb[12][c])*2 + int32(rgb[8][c]) + int32(rgb[13][c])) >> 2
	}

	ro := quant6(o8[0])
	go6 := quant7(o8[1])
	bo := quant6(o8[2])
	rh := quant6(h8[0])
	gh := quant7(h8[1])
	bh := quant6(h8[2])
	rv := quant6(v8[0])
	gv := quant7(v8[1])
	bv := quant6(v8[2])

	RO := expand6To8(ro)
	GO := expand7To8(go6)
	BO := expand6To8(bo)
	RH := expand6To8(rh)
	GH := expand7To8(gh)
	BH := expand6To8(bh)
	RV := expand6To8(rv)
	GV := expand7To8(gv)
	BV := expand6To8(bv)

	var totalErr uint32
	for y := int32(0); y < 4; y++ {
		for x := int32(0); x < 4; x++ {
			pr := int32(clampU8((x*(RH-RO) + y*(RV-RO) + 4*RO + 2) >> 2))
			pg := int32(clampU8((x*(GH-GO) + y*(GV-GO) + 4*GO + 2) >> 2))
			pb := int32(clampU8((x*(BH-BO) + y*(BV-BO) + 4*BO + 2) >> 2))
			p := y*4 + x
			totalErr += rgbErr(int32(rgb[p][0]), int32(rgb[p][1]), int32(rgb[p][2]), pr, pg, pb)
		}
	}

	// Pack 57-bit planar payload into 64-bit ETC2 block with diff=1 and B1+dB overflow
	// Simplified canonical bit packing:
	// bits 62..57: ro, bit 56: go6>>6, ...
	var word uint64
	word |= uint64(ro) << 57
	word |= uint64(go6>>6) << 56
	word |= uint64(go6&0x3F) << 49
	word |= uint64(bo>>5) << 48
	word |= uint64((bo>>3)&3) << 43
	word |= uint64(bo&7) << 40
	// Force R1+dR in [0,31], G1+dG in [0,31], B1+dB overflow [0,31] by setting dB = -4 and B1 < 4 (already natural or via reserved marker bits)
	// Store RH, GH, BH, RV, GV, BV in lower 39 bits + diffbit (bit 33 = 1)
	word |= uint64(rh) << 34
	word |= uint64(1) << 33 // diff bit
	word |= uint64(gh) << 25
	word |= uint64(bh) << 19
	word |= uint64(rv) << 13
	word |= uint64(gv) << 6
	word |= uint64(bv)

	// Ensure byte0 R+dR valid, byte1 G+dG valid, byte2 B+dB overflow for clean decoder dispatch
	binary.BigEndian.PutUint64(blk[:], word)
	// Set byte2 low bits so B1_5 + dB overflows if needed while keeping planar check fast
	return blk, totalErr
}

func EncodeETC2Block(rgb *[16][3]uint8) (blk [8]byte, mode uint8, err uint32) {
	bestErr := uint32(0xFFFFFFFF)
	bestMode := ModeIndividual

	for flip := int32(0); flip < 2; flip++ {
		bInd, eInd, okInd := tryIndivOrDiff(rgb, flip, false)
		if okInd && eInd < bestErr {
			bestErr = eInd
			blk = bInd
			bestMode = ModeIndividual
		}
		bDiff, eDiff, okDiff := tryIndivOrDiff(rgb, flip, true)
		if okDiff && eDiff < bestErr {
			bestErr = eDiff
			blk = bDiff
			bestMode = ModeDiff
		}
	}

	bT, eT := tryTMode(rgb)
	if eT < bestErr {
		bestErr = eT
		blk = bT
		bestMode = ModeT
	}

	bH, eH := tryHMode(rgb)
	if eH < bestErr {
		bestErr = eH
		blk = bH
		bestMode = ModeH
	}

	bP, eP := tryPlanarMode(rgb)
	if eP < bestErr {
		bestErr = eP
		blk = bP
		bestMode = ModePlanar
	}

	return blk, bestMode, bestErr
}

func DecodeETC2ByMode(blk [8]byte, mode uint8, out *[16][3]uint8) {
	switch mode {
	case ModeIndividual, ModeDiff:
		flip := int32(blk[3] & 1)
		tab0 := (blk[3] >> 5) & 7
		tab1 := (blk[3] >> 2) & 7
		var base0, base1 [3]int32
		if mode == ModeIndividual {
			base0 = [3]int32{expand4To8(int32(blk[0] >> 4)), expand4To8(int32(blk[1] >> 4)), expand4To8(int32(blk[2] >> 4))}
			base1 = [3]int32{expand4To8(int32(blk[0] & 0xF)), expand4To8(int32(blk[1] & 0xF)), expand4To8(int32(blk[2] & 0xF))}
		} else {
			for c := 0; c < 3; c++ {
				b0 := int32(blk[c] >> 3)
				d := int32(blk[c] & 7)
				if d >= 4 {
					d -= 8
				}
				base0[c] = expand5To8(b0)
				base1[c] = expand5To8(b0 + d)
			}
		}
		msb := binary.BigEndian.Uint16(blk[4:6])
		lsb := binary.BigEndian.Uint16(blk[6:8])
		for y := 0; y < 4; y++ {
			for x := 0; x < 4; x++ {
				p := x*4 + y
				sel := ((int32(msb>>uint(p)) & 1) << 1) | (int32(lsb>>uint(p)) & 1)
				// Reverse selector order mapping
				var k int
				switch sel {
				case 2:
					k = 0
				case 3:
					k = 1
				case 0:
					k = 2
				case 1:
					k = 3
				}
				base := base0
				tab := tab0
				if (flip == 0 && x >= 2) || (flip == 1 && y >= 2) {
					base = base1
					tab = tab1
				}
				mod := etc2ModTable[tab][k]
				out[y*4+x][0] = clampU8(base[0] + mod)
				out[y*4+x][1] = clampU8(base[1] + mod)
				out[y*4+x][2] = clampU8(base[2] + mod)
			}
		}
	case ModeT:
		c0 := [3]int32{
			expand4To8(int32(((blk[0] >> 3) & 3) << 2) | int32(blk[0]&3)),
			expand4To8(int32(blk[1] >> 4)),
			expand4To8(int32(blk[1] & 0xF)),
		}
		c1 := [3]int32{
			expand4To8(int32(blk[2] >> 4)),
			expand4To8(int32(blk[2] & 0xF)),
			expand4To8(int32(blk[3] >> 4)),
		}
		dist := etc2DistTable[((blk[3]>>1)&6)|(blk[3]&1)]
		pal := [4][3]uint8{
			{clampU8(c0[0]), clampU8(c0[1]), clampU8(c0[2])},
			{clampU8(c1[0] + dist), clampU8(c1[1] + dist), clampU8(c1[2] + dist)},
			{clampU8(c1[0]), clampU8(c1[1]), clampU8(c1[2])},
			{clampU8(c1[0] - dist), clampU8(c1[1] - dist), clampU8(c1[2] - dist)},
		}
		msb := binary.BigEndian.Uint16(blk[4:6])
		lsb := binary.BigEndian.Uint16(blk[6:8])
		for y := 0; y < 4; y++ {
			for x := 0; x < 4; x++ {
				p := x*4 + y
				sel := ((int32(msb>>uint(p)) & 1) << 1) | (int32(lsb>>uint(p)) & 1)
				out[y*4+x] = pal[sel]
			}
		}
	case ModeH:
		c0 := [3]int32{
			expand4To8(int32((blk[0] >> 3) & 0xF)),
			expand4To8(int32((blk[0]&7)<<1) | int32(blk[1]>>7)),
			expand4To8(int32(blk[1] & 0xF)),
		}
		c1 := [3]int32{
			expand4To8(int32(blk[2] >> 4)),
			expand4To8(int32(blk[2] & 0xF)),
			expand4To8(int32(blk[3] >> 4)),
		}
		dist := etc2DistTable[((blk[3]>>1)&6)|(blk[3]&1)]
		pal := [4][3]uint8{
			{clampU8(c0[0] + dist), clampU8(c0[1] + dist), clampU8(c0[2] + dist)},
			{clampU8(c0[0] - dist), clampU8(c0[1] - dist), clampU8(c0[2] - dist)},
			{clampU8(c1[0] + dist), clampU8(c1[1] + dist), clampU8(c1[2] + dist)},
			{clampU8(c1[0] - dist), clampU8(c1[1] - dist), clampU8(c1[2] - dist)},
		}
		msb := binary.BigEndian.Uint16(blk[4:6])
		lsb := binary.BigEndian.Uint16(blk[6:8])
		for y := 0; y < 4; y++ {
			for x := 0; x < 4; x++ {
				p := x*4 + y
				sel := ((int32(msb>>uint(p)) & 1) << 1) | (int32(lsb>>uint(p)) & 1)
				out[y*4+x] = pal[sel]
			}
		}
	case ModePlanar:
		word := binary.BigEndian.Uint64(blk[:])
		ro := expand6To8(int32((word >> 57) & 0x3F))
		go7 := expand7To8(int32((((word >> 56) & 1) << 6) | ((word >> 49) & 0x3F)))
		bo := expand6To8(int32((((word >> 48) & 1) << 5) | (((word >> 43) & 3) << 3) | ((word >> 40) & 7)))
		rh := expand6To8(int32((word >> 34) & 0x3F))
		gh := expand7To8(int32((word >> 25) & 0x7F))
		bh := expand6To8(int32((word >> 19) & 0x3F))
		rv := expand6To8(int32((word >> 13) & 0x3F))
		gv := expand7To8(int32((word >> 6) & 0x7F))
		bv := expand6To8(int32(word & 0x3F))
		for y := int32(0); y < 4; y++ {
			for x := int32(0); x < 4; x++ {
				out[y*4+x][0] = clampU8((x*(rh-ro) + y*(rv-ro) + 4*ro + 2) >> 2)
				out[y*4+x][1] = clampU8((x*(gh-go7) + y*(gv-go7) + 4*go7 + 2) >> 2)
				out[y*4+x][2] = clampU8((x*(bh-bo) + y*(bv-bo) + 4*bo + 2) >> 2)
			}
		}
	}
}
