package main

import "math"

func rngStep(s *uint64) uint64 {
	*s += 0x9E3779B97F4A7C15
	z := *s
	z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9
	z = (z ^ (z >> 27)) * 0x94D049BB133111EB
	return z ^ (z >> 31)
}

func rngUniform(s *uint64) float64 {
	return float64(rngStep(s)>>11) * (1.0 / 9007199254740992.0)
}

// BuildInstanceSmallCheck creates a 14-customer 3-cluster sanity-check instance.
func BuildInstanceSmallCheck(inst *CVRPInstance) {
	inst.NumCust = 14
	inst.Capacity = 45
	inst.Customers[0] = Customer{X: 50.0, Y: 50.0, Demand: 0, Cluster: 0}

	centers := [3][2]float64{{20.0, 22.0}, {82.0, 26.0}, {48.0, 86.0}}
	rng := uint64(0x1020304050607080)
	for i := int32(1); i <= inst.NumCust; i++ {
		cl := int(i-1) % 3
		ang := rngUniform(&rng) * 2.0 * math.Pi
		rad := 4.0 + rngUniform(&rng)*9.0
		inst.Customers[i] = Customer{
			X:       centers[cl][0] + rad*math.Cos(ang),
			Y:       centers[cl][1] + rad*math.Sin(ang),
			Demand:  6 + int32(rngStep(&rng)%10),
			Cluster: int32(cl),
		}
	}
	inst.PrecomputeDistances()
}

// BuildInstanceClustered48 generates an Augerat/Solomon-style clustered urban CVRP (48 customers).
func BuildInstanceClustered48(inst *CVRPInstance) {
	inst.NumCust = 48
	inst.Capacity = 100
	inst.Customers[0] = Customer{X: 50.0, Y: 50.0, Demand: 0, Cluster: 0}

	centers := [6][2]float64{
		{18.0, 20.0}, {82.0, 18.0}, {86.0, 56.0},
		{74.0, 86.0}, {26.0, 84.0}, {14.0, 52.0},
	}
	rng := uint64(0xA1B2C3D4E5F60718)
	for i := int32(1); i <= inst.NumCust; i++ {
		cl := int(i-1) % 6
		ang := rngUniform(&rng) * 2.0 * math.Pi
		rad := 2.0 + rngUniform(&rng)*12.0
		inst.Customers[i] = Customer{
			X:       centers[cl][0] + rad*math.Cos(ang),
			Y:       centers[cl][1] + rad*math.Sin(ang),
			Demand:  7 + int32(rngStep(&rng)%19),
			Cluster: int32(cl),
		}
	}
	inst.PrecomputeDistances()
}

// BuildInstanceRandom60 generates a uniform suburban CVRP (60 customers, varied parcel weights).
func BuildInstanceRandom60(inst *CVRPInstance) {
	inst.NumCust = 60
	inst.Capacity = 120
	inst.Customers[0] = Customer{X: 45.0, Y: 55.0, Demand: 0, Cluster: 0}

	rng := uint64(0x55AA33CC11EE7799)
	for i := int32(1); i <= inst.NumCust; i++ {
		inst.Customers[i] = Customer{
			X:       5.0 + rngUniform(&rng)*90.0,
			Y:       5.0 + rngUniform(&rng)*90.0,
			Demand:  5 + int32(rngStep(&rng)%26),
			Cluster: 0,
		}
	}
	inst.PrecomputeDistances()
}

// BuildInstanceMixedRC72 generates a mixed hub-spoke + scattered regional fleet CVRP (72 customers).
func BuildInstanceMixedRC72(inst *CVRPInstance) {
	inst.NumCust = 72
	inst.Capacity = 140
	inst.Customers[0] = Customer{X: 35.0, Y: 40.0, Demand: 0, Cluster: 0}

	hubs := [4][2]float64{{15.0, 15.0}, {85.0, 20.0}, {80.0, 85.0}, {20.0, 80.0}}
	rng := uint64(0x9876543210FEDCBA)
	for i := int32(1); i <= inst.NumCust; i++ {
		if i <= 40 {
			cl := int(i-1) % 4
			ang := rngUniform(&rng) * 2.0 * math.Pi
			rad := 3.0 + rngUniform(&rng)*13.0
			inst.Customers[i] = Customer{
				X:       hubs[cl][0] + rad*math.Cos(ang),
				Y:       hubs[cl][1] + rad*math.Sin(ang),
				Demand:  8 + int32(rngStep(&rng)%22),
				Cluster: int32(cl),
			}
		} else {
			inst.Customers[i] = Customer{
				X:       8.0 + rngUniform(&rng)*84.0,
				Y:       8.0 + rngUniform(&rng)*84.0,
				Demand:  6 + int32(rngStep(&rng)%24),
				Cluster: 4,
			}
		}
	}
	inst.PrecomputeDistances()
}
