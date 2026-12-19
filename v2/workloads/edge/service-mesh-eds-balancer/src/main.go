package main

import "math"

var gCluster MeshCluster
var gSummaryBuf [MaxEndpoints]uint64

func fnv64U64(h, v uint64) uint64 {
	for i := 0; i < 8; i++ {
		h ^= (v >> uint(i*8)) & 0xFF
		h *= 1099511628211
	}
	return h
}

func buildTopology(c *MeshCluster) {
	c.Reset(0xCAFE_BEEF_1234_5678)

	// Priority 0: Local zone (us-east-1a), 8 endpoints (one noisy neighbor with high base RTT)
	for i := 0; i < 8; i++ {
		baseRtt := 1200.0 + float64(i*80)
		if i == 5 {
			baseRtt = 18500.0 // slow degraded-ish tail node
		}
		c.AddEndpoint(uint32(100+i), 0, 0, uint32(100+(i%3)*25), baseRtt, HealthHealthy)
	}
	// Priority 1: Regional zone (us-east-1b), 6 endpoints
	for i := 0; i < 6; i++ {
		c.AddEndpoint(uint32(200+i), 1, 1, 100, 4200.0+float64(i*150), HealthHealthy)
	}
	// Priority 2: Cross-region (us-west-2a), 4 endpoints
	for i := 0; i < 4; i++ {
		c.AddEndpoint(uint32(300+i), 2, 2, 80, 28000.0+float64(i*500), HealthHealthy)
	}
	// Priority 3: Failover static pool, 2 endpoints
	for i := 0; i < 2; i++ {
		c.AddEndpoint(uint32(400+i), 3, 3, 50, 65000.0, HealthHealthy)
	}
}

func simulatePhase(c *MeshCluster, startUs uint64, reqs int, stepUs uint64) uint64 {
	var inFlight [16]int
	var inFlightIdx int
	for i := 0; i < len(inFlight); i++ {
		inFlight[i] = -1
	}

	nowUs := startUs
	for r := 0; r < reqs; r++ {
		nowUs += stepUs

		// Complete previous in-flight request in ring buffer
		slot := inFlightIdx & 15
		if prev := inFlight[slot]; prev >= 0 {
			ep := &c.Endpoints[prev]
			if ep.ActiveReqs > 0 {
				ep.ActiveReqs--
			}
			jitter := float64(c.NextRand()%400) - 100.0
			rtt := ep.BaseRttUs + jitter
			isErr := false
			if ep.Health == HealthDegraded && (c.NextRand()&7) == 0 {
				rtt *= 2.8
				isErr = true
			} else if ep.Health == HealthUnhealthy {
				rtt *= 4.0
				isErr = true
			}
			if rtt < 100.0 {
				rtt = 100.0
			}
			ep.ObserveLatency(nowUs, rtt, isErr)
		}

		picked := c.PickEndpointP2C(nowUs)
		c.Endpoints[picked].ActiveReqs++
		c.Endpoints[picked].TotalReqs++
		inFlight[slot] = picked
		inFlightIdx++
	}

	// Drain remaining in-flight requests
	for i := 0; i < len(inFlight); i++ {
		if prev := inFlight[i]; prev >= 0 {
			if c.Endpoints[prev].ActiveReqs > 0 {
				c.Endpoints[prev].ActiveReqs--
			}
			c.Endpoints[prev].ObserveLatency(nowUs+1000, c.Endpoints[prev].BaseRttUs, false)
		}
	}
	return nowUs
}

func runBalancer() uint64 {
	c := &gCluster
	buildTopology(c)
	h := uint64(14695981039346656037)

	// Phase 1: Healthy steady state -> P0 must receive 100% traffic
	c.RecomputeLocalityPriorities()
	if c.PanicMode || math.Abs(c.Priorities[0].TrafficPct-100.0) > 1e-6 {
		return 0xDEAD0001
	}
	t := simulatePhase(c, 0, 1200, 2500)
	// P2C must avoid noisy slow node #5 relative to fast node #0
	if c.Endpoints[5].TotalReqs >= c.Endpoints[0].TotalReqs {
		return 0xDEAD0002
	}
	h = fnv64U64(h, math.Float64bits(c.Priorities[0].TrafficPct))

	// Phase 2: Partial degradation in P0 (4 of 8 unhealthy -> spillover to P1)
	for i := 0; i < 4; i++ {
		c.Endpoints[i].Health = HealthUnhealthy
	}
	c.RecomputeLocalityPriorities()
	if c.PanicMode || c.Priorities[1].TrafficPct <= 1.0 {
		return 0xDEAD0003
	}
	t = simulatePhase(c, t, 1200, 2500)
	h = fnv64U64(h, math.Float64bits(c.Priorities[0].TrafficPct))
	h = fnv64U64(h, math.Float64bits(c.Priorities[1].TrafficPct))

	// Phase 3: Severe multi-zone outage -> triggers Envoy Panic Mode (<50% global healthy)
	for i := 0; i < 7; i++ {
		c.Endpoints[i].Health = HealthUnhealthy
	}
	for i := 8; i < 14; i++ {
		c.Endpoints[i].Health = HealthUnhealthy
	}
	c.RecomputeLocalityPriorities()
	if !c.PanicMode {
		return 0xDEAD0004
	}
	t = simulatePhase(c, t, 800, 3000)
	h = fnv64U64(h, 0x50414E4943)

	// Phase 4: Recovery -> all endpoints healthy, spillover stops
	for i := 0; i < c.NumEp; i++ {
		c.Endpoints[i].Health = HealthHealthy
	}
	c.RecomputeLocalityPriorities()
	if c.PanicMode || math.Abs(c.Priorities[0].TrafficPct-100.0) > 1e-6 {
		return 0xDEAD0005
	}
	_ = simulatePhase(c, t, 1000, 2500)

	nSum := c.SortedEndpointSummary(gSummaryBuf[:])
	for i := 0; i < nSum; i++ {
		h = fnv64U64(h, gSummaryBuf[i])
	}
	return h
}

//export benchmark
func benchmark() uint64 {
	return runBalancer()
}

func main() {}
