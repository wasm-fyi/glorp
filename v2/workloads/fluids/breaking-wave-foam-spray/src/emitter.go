package main

const (
	MaxWW        = 1536
	KTrappedAir  = float32(18.0)
	KWaveCrest   = float32(14.0)
	VMinKinetic  = float32(1.4)
	VMaxKinetic  = float32(5.2)
	TMinTrapped  = float32(0.35)
	TMaxTrapped  = float32(3.8)
	TMinCrest    = float32(0.55)
	TMaxCrest    = float32(3.4)
	MaxFoamLife  = float32(0.45)
)

type WWType uint8

const (
	WWInactive WWType = 0
	WWSpray    WWType = 1
	WWFoam     WWType = 2
	WWBubble   WWType = 3
)

type WhitewaterParticle struct {
	X, Y      float32
	Vx, Vy    float32
	Lifetime  float32
	MaxLife   float32
	Kind      WWType
	CellCode  uint32
}

type WhitewaterPool struct {
	Items         [MaxWW]WhitewaterParticle
	ActiveCount   int32
	NextSlot      int32
	RngState      uint64
	TotalEmitted  uint32
	SprayCount    uint32
	FoamCount     uint32
	BubbleCount   uint32
	CrestTriggers uint32
	AirTriggers   uint32
}

func (p *WhitewaterPool) Reset(seed uint64) {
	var zero WhitewaterParticle
	for i := range p.Items {
		p.Items[i] = zero
	}
	p.ActiveCount = 0
	p.NextSlot = 0
	p.RngState = seed
	p.TotalEmitted = 0
	p.SprayCount = 0
	p.FoamCount = 0
	p.BubbleCount = 0
	p.CrestTriggers = 0
	p.AirTriggers = 0
}

func (p *WhitewaterPool) nextRandF32() float32 {
	p.RngState += 0x9e3779b97f4a7c15
	z := p.RngState
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb
	z ^= z >> 31
	return float32(uint32(z)&0x00FFFFFF) / float32(0x01000000)
}

func (p *WhitewaterPool) spawnParticle(x, y, vx, vy, life float32, kind WWType) {
	slot := p.NextSlot
	for tries := 0; tries < MaxWW; tries++ {
		idx := (slot + int32(tries)) % MaxWW
		if p.Items[idx].Kind == WWInactive {
			p.Items[idx] = WhitewaterParticle{
				X: x, Y: y,
				Vx: vx, Vy: vy,
				Lifetime: life,
				MaxLife:  life,
				Kind:     kind,
			}
			p.NextSlot = (idx + 1) % MaxWW
			p.TotalEmitted++
			return
		}
	}
	// Pool full: overwrite circularly
	p.Items[slot] = WhitewaterParticle{
		X: x, Y: y,
		Vx: vx, Vy: vy,
		Lifetime: life,
		MaxLife:  life,
		Kind:     kind,
	}
	p.NextSlot = (slot + 1) % MaxWW
	p.TotalEmitted++
}

// EmitDiffuseWhitewater runs Ihmsen Eq. (1)-(6): trapped-air + wave-crest potentials gated by kinetic energy.
func (p *WhitewaterPool) EmitDiffuseWhitewater(w *FluidWorld) {
	invCell := 1.0 / CellSize
	h := SmoothH
	h2 := h * h

	for i := 0; i < NumFluid; i++ {
		pi := &w.Particles[i]
		v2 := pi.Vx*pi.Vx + pi.Vy*pi.Vy
		vNorm := sqrtF32(v2)
		phiK := clampF32((v2-VMinKinetic*VMinKinetic)/(VMaxKinetic*VMaxKinetic-VMinKinetic*VMinKinetic), 0, 1)
		if phiK <= 0.01 {
			continue
		}

		// Trapped air potential: weighted relative velocity magnitude opposing separation vector
		cx := int32(pi.X * invCell)
		cy := int32(pi.Y * invCell)
		vDiff := float32(0)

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
					if int(j) != i {
						pj := &w.Particles[j]
						dx := pi.X - pj.X
						dy := pi.Y - pj.Y
						r2 := dx*dx + dy*dy
						if r2 < h2 && r2 > 1e-8 {
							r := sqrtF32(r2)
							dvx := pi.Vx - pj.Vx
							dvy := pi.Vy - pj.Vy
							dvLen := sqrtF32(dvx*dvx + dvy*dvy)
							if dvLen > 1e-5 {
								// 1 - v_ij_hat . x_ij_hat
								dot := (dvx*dx + dvy*dy) / (dvLen * r)
								vDiff += dvLen * (1.0 - dot) * ihmsenWeight(r, h)
							}
						}
					}
					j = w.PartNext[j]
				}
			}
		}

		phiTa := clampF32((vDiff-TMinTrapped)/(TMaxTrapped-TMinTrapped), 0, 1)

		// Wave crest potential: active only if moving toward surface normal
		phiWc := float32(0)
		if vNorm > 1e-4 {
			vDotN := (pi.Vx*pi.Nx + pi.Vy*pi.Ny) / vNorm
			if vDotN >= 0.45 {
				phiWc = clampF32((pi.Curv-TMinCrest)/(TMaxCrest-TMinCrest), 0, 1)
			}
		}

		if phiTa > 0.05 {
			p.AirTriggers++
		}
		if phiWc > 0.05 {
			p.CrestTriggers++
		}

		ndFloat := phiK * (KTrappedAir*phiTa + KWaveCrest*phiWc) * Dt * 4.5
		nSpawn := int32(ndFloat)
		frac := ndFloat - float32(nSpawn)
		if p.nextRandF32() < frac {
			nSpawn++
		}
		if nSpawn > 4 {
			nSpawn = 4
		}

		for s := int32(0); s < nSpawn; s++ {
			jitterR := (p.nextRandF32() - 0.5) * 0.11
			jitterY := (p.nextRandF32() - 0.5) * 0.11
			jitterVx := (p.nextRandF32() - 0.5) * 0.65
			jitterVy := (p.nextRandF32() - 0.5) * 0.55

			sx := clampF32(pi.X+jitterR, 0.06, DomainW-0.06)
			sy := clampF32(pi.Y+jitterY, seabedElevation(sx)+0.02, DomainH-0.06)
			svx := pi.Vx + jitterVx
			svy := pi.Vy + jitterVy
			life := MaxFoamLife * (0.65 + 0.70*p.nextRandF32())

			initKind := WWFoam
			if phiWc > phiTa {
				initKind = WWSpray
			} else if pi.Dens > RestDens*0.85 {
				initKind = WWBubble
			}
			p.spawnParticle(sx, sy, svx, svy, life, initKind)
		}
	}
}
