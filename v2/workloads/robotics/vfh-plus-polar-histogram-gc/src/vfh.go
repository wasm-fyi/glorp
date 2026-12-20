package main

import (
	"math"
	"sort"
)

const (
	GridSize   = 64
	CellMeters = 0.15
	NumSectors = 72
	SectorRad  = (2.0 * math.Pi) / float64(NumSectors)
)

type ValleyCandidate struct {
	sector int
	cost   float64
}

type CandidateSorter struct {
	items []ValleyCandidate
}

func (s CandidateSorter) Len() int { return len(s.items) }
func (s CandidateSorter) Less(i, j int) bool {
	if s.items[i].cost != s.items[j].cost {
		return s.items[i].cost < s.items[j].cost
	}
	return s.items[i].sector < s.items[j].sector
}
func (s CandidateSorter) Swap(i, j int) {
	s.items[i], s.items[j] = s.items[j], s.items[i]
}

type VfhPlanner struct {
	grid       [GridSize][GridSize]float64
	primary    [NumSectors]float64
	binary     [NumSectors]uint8
	masked     [NumSectors]uint8
	candidates [NumSectors * 2]ValleyCandidate

	robotRadius  float64
	safetyDist   float64
	minTurnRad   float64
	windowRadius float64
	tauHigh      float64
	tauLow       float64
	wideThresh   int
	prevSector   int
	hasPrev      bool
}

func (p *VfhPlanner) InitDefaults() {
	for r := 0; r < GridSize; r++ {
		for c := 0; c < GridSize; c++ {
			p.grid[r][c] = 0.0
		}
	}
	for s := 0; s < NumSectors; s++ {
		p.primary[s] = 0.0
		p.binary[s] = 0
		p.masked[s] = 0
	}
	p.robotRadius = 0.22
	p.safetyDist = 0.10
	p.minTurnRad = 0.42
	p.windowRadius = 2.4
	p.tauHigh = 14.0
	p.tauLow = 7.5
	p.wideThresh = 14
	p.prevSector = 0
	p.hasPrev = false
}

func (p *VfhPlanner) FillBox(x0, y0, x1, y1, certainty float64) {
	c0 := int(math.Floor(x0 / CellMeters))
	c1 := int(math.Ceil(x1 / CellMeters))
	r0 := int(math.Floor(y0 / CellMeters))
	r1 := int(math.Ceil(y1 / CellMeters))
	if c0 < 0 {
		c0 = 0
	}
	if r0 < 0 {
		r0 = 0
	}
	if c1 >= GridSize {
		c1 = GridSize - 1
	}
	if r1 >= GridSize {
		r1 = GridSize - 1
	}
	for r := r0; r <= r1; r++ {
		for c := c0; c <= c1; c++ {
			p.grid[r][c] = certainty
		}
	}
}

func wrapAngle(a float64) float64 {
	for a < 0.0 {
		a += 2.0 * math.Pi
	}
	for a >= 2.0*math.Pi {
		a -= 2.0 * math.Pi
	}
	return a
}

func angleToSector(a float64) int {
	w := wrapAngle(a)
	s := int(math.Floor(w / SectorRad))
	if s < 0 {
		s = 0
	}
	if s >= NumSectors {
		s = NumSectors - 1
	}
	return s
}

func sectorDiff(a, b int) int {
	d := a - b
	if d < 0 {
		d = -d
	}
	if d > NumSectors/2 {
		d = NumSectors - d
	}
	return d
}

// Stage 1-3: Build primary enlarged polar histogram, apply hysteresis binary thresholding,
// and mask kinematically unreachable sectors using minimum turning circles.
func (p *VfhPlanner) UpdateHistograms(rx, ry, theta float64) float64 {
	for s := 0; s < NumSectors; s++ {
		p.primary[s] = 0.0
	}

	rEnlarged := p.robotRadius + p.safetyDist
	dMax := p.windowRadius
	bCoeff := 1.0
	aCoeff := dMax * dMax

	cMin := int(math.Floor((rx - dMax) / CellMeters))
	cMax := int(math.Ceil((rx + dMax) / CellMeters))
	rMin := int(math.Floor((ry - dMax) / CellMeters))
	rMax := int(math.Ceil((ry + dMax) / CellMeters))
	if cMin < 0 {
		cMin = 0
	}
	if rMin < 0 {
		rMin = 0
	}
	if cMax >= GridSize {
		cMax = GridSize - 1
	}
	if rMax >= GridSize {
		rMax = GridSize - 1
	}

	// Left & right turning-circle centers for kinematic masking
	sinT := math.Sin(theta)
	cosT := math.Cos(theta)
	clx := rx - p.minTurnRad*sinT
	cly := ry + p.minTurnRad*cosT
	crx := rx + p.minTurnRad*sinT
	cry := ry - p.minTurnRad*cosT

	// Limiting angles relative to current heading: block back-facing turns if obstacles intrude
	phiLeft := wrapAngle(theta + math.Pi)
	phiRight := wrapAngle(theta + math.Pi)
	minLeftRel := math.Pi
	minRightRel := math.Pi
	leftBlocked := false
	rightBlocked := false
	minClearance := 1e9

	for r := rMin; r <= rMax; r++ {
		cy := (float64(r) + 0.5) * CellMeters
		dy := cy - ry
		for c := cMin; c <= cMax; c++ {
			cert := p.grid[r][c]
			if cert <= 0.01 {
				continue
			}
			cx := (float64(c) + 0.5) * CellMeters
			dx := cx - rx
			dist := math.Hypot(dx, dy)
			if dist < minClearance {
				minClearance = dist
			}
			if dist > dMax || dist < 1e-4 {
				continue
			}

			beta := wrapAngle(math.Atan2(dy, dx))
			ratio := rEnlarged / dist
			if ratio > 0.999 {
				ratio = 0.999
			}
			gamma := math.Asin(ratio)
			mag := cert * cert * (aCoeff - bCoeff*dist*dist)
			if mag <= 0.0 {
				continue
			}

			sCenter := angleToSector(beta)
			span := int(math.Ceil(gamma / SectorRad))
			for off := -span; off <= span; off++ {
				sec := (sCenter + off + NumSectors*4) % NumSectors
				p.primary[sec] += mag
			}

			// Check turning-circle intrusion for Stage 3 masking
			rel := math.Atan2(dy, dx) - theta
			for rel > math.Pi {
				rel -= 2.0 * math.Pi
			}
			for rel < -math.Pi {
				rel += 2.0 * math.Pi
			}
			if rel > 0.0 {
				dl := math.Hypot(cx-clx, cy-cly)
				if dl < p.minTurnRad+rEnlarged && rel < minLeftRel {
					minLeftRel = rel
					phiLeft = beta
					leftBlocked = true
				}
			} else {
				dr := math.Hypot(cx-crx, cy-cry)
				if dr < p.minTurnRad+rEnlarged && (-rel) < minRightRel {
					minRightRel = -rel
					phiRight = beta
					rightBlocked = true
				}
			}
		}
	}

	// Stage 2: Binary histogram with hysteresis
	for s := 0; s < NumSectors; s++ {
		if p.primary[s] > p.tauHigh {
			p.binary[s] = 1
		} else if p.primary[s] < p.tauLow {
			p.binary[s] = 0
		}
		p.masked[s] = p.binary[s]
	}

	// Stage 3: Mask sectors blocked by turning-radius constraints
	if leftBlocked || rightBlocked {
		sBack := angleToSector(theta + math.Pi)
		sLeft := angleToSector(phiLeft)
		sRight := angleToSector(phiRight)
		for s := 0; s < NumSectors; s++ {
			if p.masked[s] != 0 {
				continue
			}
			if leftBlocked && inSectorArc(s, sLeft, sBack) {
				p.masked[s] = 1
			}
			if rightBlocked && inSectorArc(s, sBack, sRight) {
				p.masked[s] = 1
			}
		}
	}

	return minClearance
}

func inSectorArc(s, start, end int) bool {
	if start <= end {
		return s >= start && s <= end
	}
	return s >= start || s <= end
}

// Stage 4: Valley extraction & multi-objective candidate steering selection
func (p *VfhPlanner) SelectSteering(theta, targetAngle float64) (int, float64, int) {
	kTarget := angleToSector(targetAngle)
	kTheta := angleToSector(theta)
	kPrev := kTheta
	if p.hasPrev {
		kPrev = p.prevSector
	}

	// Find an occupied sector to start valley scan cleanly around the circle
	occStart := -1
	for s := 0; s < NumSectors; s++ {
		if p.masked[s] != 0 {
			occStart = s
			break
		}
	}

	nCand := 0
	if occStart == -1 {
		// Entire 360-degree horizon is clear: head straight toward target
		p.candidates[0] = ValleyCandidate{sector: kTarget, cost: 0.0}
		nCand = 1
	} else {
		i := 0
		for i < NumSectors {
			idx := (occStart + i) % NumSectors
			if p.masked[idx] != 0 {
				i++
				continue
			}
			vStart := i
			for i < NumSectors && p.masked[(occStart+i)%NumSectors] == 0 {
				i++
			}
			width := i - vStart
			cRight := (occStart + vStart) % NumSectors
			cLeft := (occStart + i - 1) % NumSectors

			if width > p.wideThresh {
				halfW := p.wideThresh / 2
				candR := (cRight + halfW) % NumSectors
				candL := (cLeft - halfW + NumSectors) % NumSectors
				p.candidates[nCand] = ValleyCandidate{sector: candR, cost: 0.0}
				nCand++
				p.candidates[nCand] = ValleyCandidate{sector: candL, cost: 0.0}
				nCand++
				if inSectorArc(kTarget, candR, candL) {
					p.candidates[nCand] = ValleyCandidate{sector: kTarget, cost: 0.0}
					nCand++
				}
			} else {
				candMid := (cRight + width/2) % NumSectors
				p.candidates[nCand] = ValleyCandidate{sector: candMid, cost: 0.0}
				nCand++
			}
		}
	}

	// Fallback if every sector is masked: inspect least-dense primary sector
	if nCand == 0 {
		bestSec := 0
		bestVal := p.primary[0]
		for s := 1; s < NumSectors; s++ {
			if p.primary[s] < bestVal {
				bestVal = p.primary[s]
				bestSec = s
			}
		}
		p.candidates[0] = ValleyCandidate{sector: bestSec, cost: 0.0}
		nCand = 1
	}

	const mu1 = 5.0 // target alignment
	const mu2 = 2.0 // current wheel heading continuity
	const mu3 = 2.0 // previous command hysteresis
	for c := 0; c < nCand; c++ {
		sec := p.candidates[c].sector
		p.candidates[c].cost = mu1*float64(sectorDiff(sec, kTarget)) +
			mu2*float64(sectorDiff(sec, kTheta)) +
			mu3*float64(sectorDiff(sec, kPrev))
	}

	sort.Sort(CandidateSorter{items: p.candidates[:nCand]})
	chosen := p.candidates[0].sector
	p.prevSector = chosen
	p.hasPrev = true

	steerAngle := (float64(chosen) + 0.5) * SectorRad
	return chosen, steerAngle, nCand
}
