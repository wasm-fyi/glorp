package main

import (
	"math"
	"sort"
)

const (
	MaxPriorities = 4
	MaxEndpoints  = 64

	OverprovisioningFactor = 1.4
	PanicThresholdPct      = 50.0
	EwmaTauUs              = 5_000_000.0 // 5s decay constant
)

type HealthState uint8

const (
	HealthHealthy HealthState = iota
	HealthDegraded
	HealthUnhealthy
)

type Endpoint struct {
	ID           uint32
	Priority     uint8
	Locality     uint8
	Weight       uint32
	Health       HealthState
	ActiveReqs   uint32
	BaseRttUs    float64
	EwmaUs       float64
	LastUpdateUs uint64
	TotalReqs    uint64
	ErrorCount   uint32
}

type PriorityStats struct {
	HealthyWeight  uint32
	DegradedWeight uint32
	TotalWeight    uint32
	TrafficPct     float64
	Endpoints      [MaxEndpoints]int
	Count          int
}

type MeshCluster struct {
	Endpoints  [MaxEndpoints]Endpoint
	NumEp      int
	Priorities [MaxPriorities]PriorityStats
	PanicMode  bool
	RngState   uint64
}

func (c *MeshCluster) Reset(seed uint64) {
	c.NumEp = 0
	c.PanicMode = false
	c.RngState = seed
	for p := 0; p < MaxPriorities; p++ {
		c.Priorities[p].HealthyWeight = 0
		c.Priorities[p].DegradedWeight = 0
		c.Priorities[p].TotalWeight = 0
		c.Priorities[p].TrafficPct = 0
		c.Priorities[p].Count = 0
	}
}

func (c *MeshCluster) NextRand() uint64 {
	c.RngState += 0x9e3779b97f4a7c15
	z := c.RngState
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb
	return z ^ (z >> 31)
}

func (c *MeshCluster) AddEndpoint(id uint32, prio, loc uint8, weight uint32, baseRttUs float64, h HealthState) {
	if c.NumEp >= MaxEndpoints {
		return
	}
	c.Endpoints[c.NumEp] = Endpoint{
		ID:           id,
		Priority:     prio,
		Locality:     loc,
		Weight:       weight,
		Health:       h,
		ActiveReqs:   0,
		BaseRttUs:    baseRttUs,
		EwmaUs:       baseRttUs,
		LastUpdateUs: 0,
		TotalReqs:    0,
		ErrorCount:   0,
	}
	c.NumEp++
}

// RecomputeLocalityPriorities implements Envoy EDS priority spillover and panic threshold.
func (c *MeshCluster) RecomputeLocalityPriorities() {
	for p := 0; p < MaxPriorities; p++ {
		c.Priorities[p].HealthyWeight = 0
		c.Priorities[p].DegradedWeight = 0
		c.Priorities[p].TotalWeight = 0
		c.Priorities[p].TrafficPct = 0
		c.Priorities[p].Count = 0
	}

	var globalHealthy uint32
	var globalTotal uint32

	for i := 0; i < c.NumEp; i++ {
		ep := &c.Endpoints[i]
		p := int(ep.Priority)
		if p >= MaxPriorities {
			p = MaxPriorities - 1
		}
		ps := &c.Priorities[p]
		ps.Endpoints[ps.Count] = i
		ps.Count++
		ps.TotalWeight += ep.Weight
		globalTotal += ep.Weight
		switch ep.Health {
		case HealthHealthy:
			ps.HealthyWeight += ep.Weight
			globalHealthy += ep.Weight
		case HealthDegraded:
			ps.DegradedWeight += ep.Weight
			// Degraded hosts contribute half effective health weight
			globalHealthy += ep.Weight / 2
		}
	}

	if globalTotal == 0 {
		c.PanicMode = true
		return
	}

	globalHealthyPct := (float64(globalHealthy) * 100.0) / float64(globalTotal)
	c.PanicMode = globalHealthyPct < PanicThresholdPct

	if c.PanicMode {
		// In panic mode, distribute across priorities proportionally to total weight
		for p := 0; p < MaxPriorities; p++ {
			c.Priorities[p].TrafficPct = (float64(c.Priorities[p].TotalWeight) * 100.0) / float64(globalTotal)
		}
		return
	}

	// Normal mode: Envoy locality spillover with overprovisioning factor 1.4
	remainingPct := 100.0
	for p := 0; p < MaxPriorities; p++ {
		ps := &c.Priorities[p]
		if ps.TotalWeight == 0 || remainingPct <= 0.0 {
			ps.TrafficPct = 0.0
			continue
		}
		effHealthy := float64(ps.HealthyWeight) + 0.5*float64(ps.DegradedWeight)
		availPct := (effHealthy * 100.0 / float64(ps.TotalWeight)) * OverprovisioningFactor
		if availPct > 100.0 {
			availPct = 100.0
		}
		take := math.Min(remainingPct, availPct)
		ps.TrafficPct = take
		remainingPct -= take
	}

	// If any traffic remains due to all priorities being partially degraded, normalize across non-empty priorities
	if remainingPct > 1e-6 {
		assigned := 100.0 - remainingPct
		if assigned > 1e-6 {
			scale := 100.0 / assigned
			for p := 0; p < MaxPriorities; p++ {
				c.Priorities[p].TrafficPct *= scale
			}
		}
	}
}

func (ep *Endpoint) decayedEwmaCost(nowUs uint64) float64 {
	ewma := ep.EwmaUs
	if nowUs > ep.LastUpdateUs {
		dt := float64(nowUs - ep.LastUpdateUs)
		decay := math.Exp(-dt / EwmaTauUs)
		ewma = ewma*decay + ep.BaseRttUs*(1.0-decay)*0.25
	}
	penalty := float64(ep.ActiveReqs + 1)
	if ep.Health == HealthDegraded {
		penalty *= 2.5
	} else if ep.Health == HealthUnhealthy {
		penalty *= 8.0
	}
	w := float64(ep.Weight)
	if w < 1.0 {
		w = 1.0
	}
	return (ewma + 50.0) * penalty / w
}

func (ep *Endpoint) ObserveLatency(nowUs uint64, rttUs float64, isErr bool) {
	if nowUs > ep.LastUpdateUs {
		dt := float64(nowUs - ep.LastUpdateUs)
		alpha := 1.0 - math.Exp(-dt/EwmaTauUs)
		if alpha < 0.05 {
			alpha = 0.05
		}
		// Peak-EWMA: react instantaneously to upward latency spikes
		if rttUs > ep.EwmaUs {
			ep.EwmaUs = ep.EwmaUs*0.5 + rttUs*0.5
		} else {
			ep.EwmaUs = ep.EwmaUs*(1.0-alpha) + rttUs*alpha
		}
		ep.LastUpdateUs = nowUs
	} else {
		ep.EwmaUs = ep.EwmaUs*0.75 + rttUs*0.25
	}
	if isErr {
		ep.ErrorCount++
		ep.EwmaUs *= 1.35
	}
}

func (c *MeshCluster) selectPriority() int {
	r := float64(c.NextRand()&0xFFFFFF) / float64(0x1000000) * 100.0
	acc := 0.0
	lastValid := 0
	for p := 0; p < MaxPriorities; p++ {
		if c.Priorities[p].Count > 0 {
			lastValid = p
		}
		acc += c.Priorities[p].TrafficPct
		if r <= acc && c.Priorities[p].Count > 0 {
			return p
		}
	}
	return lastValid
}

// PickEndpointP2C selects an endpoint via Power-of-Two-Choices over Peak-EWMA cost.
func (c *MeshCluster) PickEndpointP2C(nowUs uint64) int {
	p := c.selectPriority()
	ps := &c.Priorities[p]

	var eligible [MaxEndpoints]int
	nElig := 0
	for i := 0; i < ps.Count; i++ {
		idx := ps.Endpoints[i]
		if c.PanicMode || c.Endpoints[idx].Health != HealthUnhealthy {
			eligible[nElig] = idx
			nElig++
		}
	}
	if nElig == 0 {
		// Fallback to any endpoint in priority
		for i := 0; i < ps.Count; i++ {
			eligible[nElig] = ps.Endpoints[i]
			nElig++
		}
	}
	if nElig == 1 {
		return eligible[0]
	}

	i1 := int(c.NextRand() % uint64(nElig))
	i2 := int(c.NextRand() % uint64(nElig-1))
	if i2 >= i1 {
		i2++
	}
	epA := eligible[i1]
	epB := eligible[i2]

	costA := c.Endpoints[epA].decayedEwmaCost(nowUs)
	costB := c.Endpoints[epB].decayedEwmaCost(nowUs)
	if costA <= costB {
		return epA
	}
	return epB
}

func (c *MeshCluster) SortedEndpointSummary(out []uint64) int {
	var ids [MaxEndpoints]int
	for i := 0; i < c.NumEp; i++ {
		ids[i] = i
	}
	slice := ids[:c.NumEp]
	sort.Slice(slice, func(i, j int) bool {
		return c.Endpoints[slice[i]].TotalReqs > c.Endpoints[slice[j]].TotalReqs
	})
	n := len(slice)
	if n > len(out) {
		n = len(out)
	}
	for i := 0; i < n; i++ {
		ep := &c.Endpoints[slice[i]]
		out[i] = (uint64(ep.ID) << 32) ^ ep.TotalReqs ^ uint64(ep.ErrorCount)*2654435761 ^ uint64(ep.EwmaUs*100.0)
	}
	return n
}
