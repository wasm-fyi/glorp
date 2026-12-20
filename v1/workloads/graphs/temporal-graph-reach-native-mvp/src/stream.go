package main

import "sort"

var (
	gContacts    [MaxContacts]ContactEdge
	gNumNodes    int
	gNumContacts int
)

func splitmix64(state *uint64) uint64 {
	*state += 0x9e3779b97f4a7c15
	z := *state
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb
	return z ^ (z >> 31)
}

type contactsByStart []ContactEdge

func (s contactsByStart) Len() int { return len(s) }
func (s contactsByStart) Less(i, j int) bool {
	if s[i].T != s[j].T {
		return s[i].T < s[j].T
	}
	ei := s[i].T + s[i].Dt
	ej := s[j].T + s[j].Dt
	if ei != ej {
		return ei < ej
	}
	if s[i].U != s[j].U {
		return s[i].U < s[j].U
	}
	return s[i].V < s[j].V
}
func (s contactsByStart) Swap(i, j int) { s[i], s[j] = s[j], s[i] }

type contactsByArrivalDesc []ContactEdge

func (s contactsByArrivalDesc) Len() int { return len(s) }
func (s contactsByArrivalDesc) Less(i, j int) bool {
	ai := s[i].T + s[i].Dt
	aj := s[j].T + s[j].Dt
	if ai != aj {
		return ai > aj
	}
	if s[i].T != s[j].T {
		return s[i].T > s[j].T
	}
	if s[i].U != s[j].U {
		return s[i].U < s[j].U
	}
	return s[i].V < s[j].V
}
func (s contactsByArrivalDesc) Swap(i, j int) { s[i], s[j] = s[j], s[i] }

// Generate deterministic bursty temporal contact network (communities + transit bursts)
func generateTemporalNetwork(numNodes, numContacts int, tHorizon int32, seed uint64) {
	if numNodes > MaxNodes {
		numNodes = MaxNodes
	}
	if numContacts > MaxContacts {
		numContacts = MaxContacts
	}
	gNumNodes = numNodes
	gNumContacts = numContacts
	rng := seed

	numGroups := 16
	groupSize := numNodes / numGroups
	if groupSize < 4 {
		groupSize = 4
	}

	for i := 0; i < numContacts; i++ {
		r1 := splitmix64(&rng)
		r2 := splitmix64(&rng)

		var u, v uint16
		if (r1 % 100) < 72 {
			// Intra-community temporal burst
			grp := int((r1 >> 8) % uint64(numGroups))
			base := grp * groupSize
			uOff := int((r1 >> 16) % uint64(groupSize))
			vOff := int((r2 >> 8) % uint64(groupSize))
			if vOff == uOff {
				vOff = (uOff + 1) % groupSize
			}
			u = uint16((base + uOff) % numNodes)
			v = uint16((base + vOff) % numNodes)
		} else {
			// Cross-community bridge contact
			u = uint16((r1 >> 16) % uint64(numNodes))
			v = uint16((r2 >> 16) % uint64(numNodes))
			if u == v {
				v = uint16((int(u) + 1) % numNodes)
			}
		}

		// Temporal wave correlation: nodes with nearby IDs tend to activate in overlapping waves
		waveCenter := int32((int(u)*int(tHorizon))/numNodes) % tHorizon
		jitter := int32(r2%280) - 140
		tStart := waveCenter + jitter
		if tStart < 0 {
			tStart = -tStart
		}
		if tStart >= tHorizon {
			tStart = tHorizon - 1
		}
		dt := int32(1 + (r2>>24)%18)

		gContacts[i] = ContactEdge{
			U:  u,
			V:  v,
			T:  tStart,
			Dt: dt,
		}
	}
}

func sortContactsChronological() {
	sort.Sort(contactsByStart(gContacts[:gNumContacts]))
}

func sortContactsReverseArrival() {
	sort.Sort(contactsByArrivalDesc(gContacts[:gNumContacts]))
}
