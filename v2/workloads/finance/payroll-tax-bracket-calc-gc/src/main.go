package main

import (
	"encoding/binary"
	"slices"
)

const (
	numEmployees = 64
	numPeriods   = 26
	numStates    = 6
)

var (
	roster [numEmployees]Employee
	aggs   [numStates]JurisdictionAgg
	tablesInitialized bool
)

func fnv1a64Bytes(h uint64, b []byte) uint64 {
	for _, x := range b {
		h ^= uint64(x)
		h *= 1099511628211
	}
	return h
}

func splitmix64(state *uint64) uint64 {
	*state += 0x9e3779b97f4a7c15
	z := *state
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb
	return z ^ (z >> 31)
}

func initRoster() {
	rng := uint64(0x7A90_11C4_2025_0001)
	states := [numStates]StateCode{StateCA, StateNY, StateMA, StateIL, StateTX, StateNJ}
	statuses := [3]FilingStatus{StatusSingle, StatusMFJ, StatusHoH}

	for i := 0; i < numEmployees; i++ {
		r := splitmix64(&rng)
		// Annual salaries spanning $48k to $420k -> biweekly $1,846 to $16,154
		annSalary := int64(4_800_000) + int64((r%37_200))*1000
		biweekly := annSalary / numPeriods
		age := uint8(24 + (i%38))
		k401Bps := int64(400 + ((r>>16)%12)*100) // 4% to 15%
		sec125 := int64(12_500 + ((i%4)*8_500))  // $125 to $380/period
		hsaPer := int64(11_000 + ((i%3)*7_500))  // $110 to $260/period

		roster[i] = Employee{
			ID:                uint32(1000 + i),
			Status:            statuses[i%3],
			State:             states[i%numStates],
			Age:               age,
			FamilyHSA:         (i % 2) == 1,
			BaseBiweeklyCents: biweekly,
			K401RateBps:       k401Bps,
			Sec125Cents:       sec125,
			HsaPerPeriodCents: hsaPer,
		}
	}
}

func verifyTaxInvariants() bool {
	// 1. OASDI cap enforcement for high earner ($300k/yr across 26 periods)
	emp := Employee{
		ID:                9999,
		Status:            StatusSingle,
		State:             StateTX,
		Age:               40,
		BaseBiweeklyCents: 1_153_846, // ~$300k/yr
		K401RateBps:       1000,
		Sec125Cents:       15_000,
	}
	for p := 0; p < numPeriods; p++ {
		processPayPeriod(&emp, 0, numPeriods)
	}
	maxExpectedOasdi := (OasdiWageCapCents*OasdiRateBps + 5000) / 10000
	if emp.YtdOasdiCents < maxExpectedOasdi-20 || emp.YtdOasdiCents > maxExpectedOasdi+20 {
		return false
	}
	// 2. 401k cap enforcement (<50 => $23,500)
	if emp.Ytd401kCents != Limit401kRegularCents {
		return false
	}
	// 3. Additional Medicare surtax triggered above $200k
	baseMed := (emp.YtdFicaTaxableCents*MedicareRateBps + 5000) / 10000
	if emp.YtdMedicareCents <= baseMed {
		return false
	}
	return true
}

//go:wasmexport benchmark
func benchmark() uint64 {
	if !tablesInitialized {
		initBracketTables()
		tablesInitialized = true
	}
	if !verifyTaxInvariants() {
		return 0xDEAD0001
	}

	initRoster()

	h := uint64(14695981039346656037)
	var buf [8]byte

	for period := 0; period < numPeriods; period++ {
		for i := 0; i < numEmployees; i++ {
			var bonus int64
			// Q2 & Q4 performance bonuses for select tiers
			if period == 6 && (i%4 == 0) {
				bonus = roster[i].BaseBiweeklyCents / 2
			} else if period == 25 && (i%3 == 0) {
				bonus = roster[i].BaseBiweeklyCents
			}
			stub := processPayPeriod(&roster[i], bonus, numPeriods)

			binary.LittleEndian.PutUint64(buf[:], uint64(stub.FedWithholding))
			h = fnv1a64Bytes(h, buf[:])
			binary.LittleEndian.PutUint64(buf[:], uint64(stub.StateWithholding))
			h = fnv1a64Bytes(h, buf[:])
			binary.LittleEndian.PutUint64(buf[:], uint64(stub.EmployeeOasdi+stub.EmployeeMedicare))
			h = fnv1a64Bytes(h, buf[:])
			binary.LittleEndian.PutUint64(buf[:], uint64(stub.NetPayCents))
			h = fnv1a64Bytes(h, buf[:])
		}
	}

	// Aggregate by jurisdiction & sort descending by state tax collected
	for s := 0; s < numStates; s++ {
		aggs[s] = JurisdictionAgg{State: StateCode(s)}
	}
	for i := 0; i < numEmployees; i++ {
		e := &roster[i]
		idx := int(e.State)
		aggs[idx].Headcount++
		aggs[idx].GrossTotal += e.YtdGrossCents
		aggs[idx].StateTaxTotal += e.YtdStateWithheld
		aggs[idx].FedTaxTotal += e.YtdFedWithheld
		aggs[idx].FicaTotal += e.YtdOasdiCents + e.YtdMedicareCents + e.YtdEmployerFica
	}
	slices.SortFunc(aggs[:], func(a, b JurisdictionAgg) int {
		if a.StateTaxTotal > b.StateTaxTotal {
			return -1
		}
		if a.StateTaxTotal < b.StateTaxTotal {
			return 1
		}
		if a.State < b.State {
			return -1
		}
		if a.State > b.State {
			return 1
		}
		return 0
	})

	for s := 0; s < numStates; s++ {
		binary.LittleEndian.PutUint64(buf[:], uint64(aggs[s].State))
		h = fnv1a64Bytes(h, buf[:])
		binary.LittleEndian.PutUint64(buf[:], uint64(aggs[s].StateTaxTotal))
		h = fnv1a64Bytes(h, buf[:])
		binary.LittleEndian.PutUint64(buf[:], uint64(aggs[s].FedTaxTotal))
		h = fnv1a64Bytes(h, buf[:])
		binary.LittleEndian.PutUint64(buf[:], uint64(aggs[s].FicaTotal))
		h = fnv1a64Bytes(h, buf[:])
	}

	return h
}

func main() {}
