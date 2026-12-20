package main

import "sort"

const (
	SprayDensityMax  = float32(1.4)
	BubbleDensityMin = float32(4.6)
	BuoyancyCoeff    = float32(1.35)
	BubbleDragCoeff  = float32(3.8)
	SprayAirDrag     = float32(0.45)
)

// morton2D interleaves 16-bit grid cell coordinates for cache-coherent sorting
func morton2D(x, y uint32) uint32 {
	x = (x | (x << 8)) & 0x00FF00FF
	x = (x | (x << 4)) & 0x0F0F0F0F
	x = (x | (x << 2)) & 0x33333333
	x = (x | (x << 1)) & 0x55555555

	y = (y | (y << 8)) & 0x00FF00FF
	y = (y | (y << 4)) & 0x0F0F0F0F
	y = (y | (y << 2)) & 0x33333333
	y = (y | (y << 1)) & 0x55555555
	return x | (y << 1)
}

func sampleFluidVelocityAndDensity(w *FluidWorld, px, py float32) (vx, vy, dens float32) {
	invCell := 1.0 / CellSize
	cx := int32(px * invCell)
	cy := int32(py * invCell)
	h := SmoothH
	h2 := h * h

	wSum := float32(0)
	vxSum := float32(0)
	vySum := float32(0)
	dSum := float32(0)

	for oy := int32(-2); oy <= 2; oy++ {
		ny := cy + oy
		if ny < 0 || ny >= GridH {
			continue
		}
		for ox := int32(-2); ox <= 2; ox++ {
			nx := cx + ox
			if nx < 0 || nx >= GridW {
				continue
			}
			j := w.CellHead[ny*GridW+nx]
			for j >= 0 {
				pj := &w.Particles[j]
				dx := px - pj.X
				dy := py - pj.Y
				r2 := dx*dx + dy*dy
				if r2 < h2 {
					r := sqrtF32(r2)
					wt := ihmsenWeight(r, h)
					wSum += wt
					vxSum += pj.Vx * wt
					vySum += pj.Vy * wt
					dSum += wt * wt
				}
				j = w.PartNext[j]
			}
		}
	}

	if wSum > 1e-5 {
		vx = vxSum / wSum
		vy = vySum / wSum
	}
	dens = dSum
	return vx, vy, dens
}

type wwSlice []WhitewaterParticle

func (s wwSlice) Len() int      { return len(s) }
func (s wwSlice) Swap(i, j int) { s[i], s[j] = s[j], s[i] }
func (s wwSlice) Less(i, j int) bool {
	if s[i].Kind == WWInactive && s[j].Kind != WWInactive {
		return false
	}
	if s[i].Kind != WWInactive && s[j].Kind == WWInactive {
		return true
	}
	return s[i].CellCode < s[j].CellCode
}

var gSortScratch [MaxWW]WhitewaterParticle

// AdvectWhitewater updates Spray (ballistic), Foam (surface-advected), and Bubble (buoyant + drag) states.
func (p *WhitewaterPool) AdvectWhitewater(w *FluidWorld, compactAndSort bool) {
	p.SprayCount = 0
	p.FoamCount = 0
	p.BubbleCount = 0
	var active int32

	invCell := 1.0 / CellSize

	for i := 0; i < MaxWW; i++ {
		wp := &p.Items[i]
		if wp.Kind == WWInactive {
			continue
		}

		fvx, fvy, fdens := sampleFluidVelocityAndDensity(w, wp.X, wp.Y)

		if fdens < SprayDensityMax {
			wp.Kind = WWSpray
			p.SprayCount++
			// Ballistic trajectory with gravity and quadratic-linear air drag
			wp.Vx *= 1.0 - SprayAirDrag*Dt
			wp.Vy += GravityY*Dt - SprayAirDrag*wp.Vy*Dt
			wp.X += wp.Vx * Dt
			wp.Y += wp.Vy * Dt
		} else if fdens < BubbleDensityMin {
			wp.Kind = WWFoam
			p.FoamCount++
			// Foam rides the free surface and decays
			wp.Vx = fvx
			wp.Vy = fvy
			wp.X += wp.Vx * Dt
			wp.Y += wp.Vy * Dt
			wp.Lifetime -= Dt
		} else {
			wp.Kind = WWBubble
			p.BubbleCount++
			// Underwater bubble: buoyancy upward (-k_b * g) + fluid velocity drag coupling
			wp.Vx += BubbleDragCoeff * (fvx - wp.Vx) * Dt
			wp.Vy += (-BuoyancyCoeff*GravityY + BubbleDragCoeff*(fvy-wp.Vy)) * Dt
			wp.X += wp.Vx * Dt
			wp.Y += wp.Vy * Dt
			wp.Lifetime -= 0.35 * Dt
		}

		// Domain bounds & seabed check
		if wp.X < 0.05 {
			wp.X = 0.05
			wp.Vx = -0.25 * wp.Vx
		} else if wp.X > DomainW-0.05 {
			wp.X = DomainW - 0.05
			wp.Vx = -0.25 * wp.Vx
		}
		bed := seabedElevation(wp.X) + 0.02
		if wp.Y < bed {
			wp.Y = bed
			if wp.Vy < 0 {
				wp.Vy = 0
			}
		} else if wp.Y > DomainH-0.05 {
			wp.Y = DomainH - 0.05
			wp.Vy = 0
		}

		if wp.Lifetime <= 0 {
			wp.Kind = WWInactive
			wp.CellCode = 0xFFFFFFFF
			continue
		}

		cx := uint32(clampF32(wp.X*invCell, 0, float32(GridW-1)))
		cy := uint32(clampF32(wp.Y*invCell, 0, float32(GridH-1)))
		wp.CellCode = morton2D(cx, cy)
		active++
	}

	p.ActiveCount = active
	if compactAndSort && active > 1 {
		copy(gSortScratch[:], p.Items[:])
		sort.Sort(wwSlice(gSortScratch[:]))
		copy(p.Items[:], gSortScratch[:])
		p.NextSlot = active % MaxWW
	}
}
