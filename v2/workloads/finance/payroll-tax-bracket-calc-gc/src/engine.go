package main

type Employee struct {
	ID               uint32
	Status           FilingStatus
	State            StateCode
	Age              uint8
	FamilyHSA        bool
	BaseBiweeklyCents int64
	K401RateBps      int64 // employee 401k deferral rate in bps of gross
	Sec125Cents      int64 // medical/dental per period
	HsaPerPeriodCents int64

	// YTD Accumulators (reset every run)
	YtdGrossCents       int64
	YtdFicaTaxableCents int64
	Ytd401kCents        int64
	YtdHsaCents         int64
	YtdFedWithheld      int64
	YtdStateWithheld    int64
	YtdOasdiCents       int64
	YtdMedicareCents    int64
	YtdEmployerFica     int64
	YtdNetPayCents      int64
}

type Paystub struct {
	GrossCents        int64
	Sec125Used        int64
	K401Used          int64
	HsaUsed           int64
	FedWithholding    int64
	StateWithholding  int64
	EmployeeOasdi     int64
	EmployeeMedicare  int64
	EmployerOasdi     int64
	EmployerMedicare  int64
	EmployerFuta      int64
	NetPayCents       int64
}

type JurisdictionAgg struct {
	State          StateCode
	Headcount      int32
	GrossTotal     int64
	StateTaxTotal  int64
	FedTaxTotal    int64
	FicaTotal      int64
}

type JurisdictionSlice []JurisdictionAgg

func (s JurisdictionSlice) Len() int { return len(s) }
func (s JurisdictionSlice) Less(i, j int) bool {
	if s[i].StateTaxTotal != s[j].StateTaxTotal {
		return s[i].StateTaxTotal > s[j].StateTaxTotal
	}
	return s[i].State < s[j].State
}
func (s JurisdictionSlice) Swap(i, j int) { s[i], s[j] = s[j], s[i] }

func stateBrackets(st StateCode) ([]Bracket, int64, bool, int64) {
	// Returns (brackets, stdDedCents, conformsToHSA, sdiRateBps)
	switch st {
	case StateCA:
		return stateCA[:], 554_000, false, 110 // CA SDI 1.1%
	case StateNY:
		return stateNY[:], 800_000, true, 0
	case StateMA:
		return stateMA[:], 440_000, true, 0
	case StateIL:
		return stateIL[:], 277_500, true, 0
	case StateNJ:
		return stateNJ[:], 100_000, false, 50 // NJ SUI/SDI ~0.5%
	default:
		return stateTX[:], 0, true, 0
	}
}

func fedBracketsFor(status FilingStatus) []Bracket {
	switch status {
	case StatusMFJ:
		return fedMFJ[:]
	case StatusHoH:
		return fedHoH[:]
	default:
		return fedSingle[:]
	}
}

func processPayPeriod(emp *Employee, bonusCents int64, periodsPerYear int64) Paystub {
	gross := emp.BaseBiweeklyCents + bonusCents
	if gross <= 0 {
		return Paystub{}
	}

	// 1. Pre-tax deduction waterfall with annual IRS caps
	sec125 := emp.Sec125Cents
	if sec125 > gross {
		sec125 = gross
	}

	max401k := Limit401kRegularCents
	if emp.Age >= 50 {
		max401k += Limit401kCatchupCents
	}
	rem401kCap := max401k - emp.Ytd401kCents
	if rem401kCap < 0 {
		rem401kCap = 0
	}
	desired401k := (gross*emp.K401RateBps + 5000) / 10000
	k401 := desired401k
	if k401 > rem401kCap {
		k401 = rem401kCap
	}
	if k401 > gross-sec125 {
		k401 = gross - sec125
	}

	hsaLimit := LimitHsaSelfCents
	if emp.FamilyHSA {
		hsaLimit = LimitHsaFamilyCents
	}
	remHsaCap := hsaLimit - emp.YtdHsaCents
	if remHsaCap < 0 {
		remHsaCap = 0
	}
	hsa := emp.HsaPerPeriodCents
	if hsa > remHsaCap {
		hsa = remHsaCap
	}
	if hsa > gross-sec125-k401 {
		hsa = gross - sec125 - k401
	}

	// 2. Taxable wage bases
	// FICA wages exclude Sec125 and HSA (but include 401k!)
	ficaWages := gross - sec125 - hsa
	// Federal wages exclude Sec125, 401k, and HSA
	fedWages := gross - sec125 - k401 - hsa

	// 3. Federal progressive withholding (annualized percentage method)
	annFedWages := fedWages*periodsPerYear - federalStdDeduction(emp.Status)
	annFedTax := evalProgressiveAnnual(annFedWages, fedBracketsFor(emp.Status))
	fedWithhold := (annFedTax + periodsPerYear/2) / periodsPerYear

	// 4. State progressive withholding (note CA/NJ add back HSA!)
	stTable, stStdDed, conformsHSA, sdiRateBps := stateBrackets(emp.State)
	stateWages := fedWages
	if !conformsHSA {
		stateWages += hsa
	}
	annStateWages := stateWages*periodsPerYear - stStdDed
	annStateTax := evalProgressiveAnnual(annStateWages, stTable)
	stateWithhold := (annStateTax + periodsPerYear/2) / periodsPerYear
	if sdiRateBps > 0 {
		stateWithhold += (ficaWages*sdiRateBps + 5000) / 10000
	}
	if emp.State == StateCA && annStateWages > 100_000_000 {
		// CA Mental Health Services Tax 1% above $1M annualized
		stateWithhold += ((annStateWages-100_000_000)*100 + 5000) / (10000 * periodsPerYear)
	}

	// 5. FICA with exact YTD wage-base cap clipping
	prevFica := emp.YtdFicaTaxableCents
	newFica := prevFica + ficaWages

	// OASDI (6.2% up to OasdiWageCapCents)
	var oasdiWages int64
	if prevFica < OasdiWageCapCents {
		if newFica <= OasdiWageCapCents {
			oasdiWages = ficaWages
		} else {
			oasdiWages = OasdiWageCapCents - prevFica
		}
	}
	empOasdi := (oasdiWages*OasdiRateBps + 5000) / 10000
	erOasdi := empOasdi

	// Medicare (1.45% uncapped) + Additional Medicare (0.9% over $200k employee only)
	empMed := (ficaWages*MedicareRateBps + 5000) / 10000
	erMed := empMed
	if newFica > AddlMedicareFloor {
		var addlWages int64
		if prevFica >= AddlMedicareFloor {
			addlWages = ficaWages
		} else {
			addlWages = newFica - AddlMedicareFloor
		}
		empMed += (addlWages*AddlMedicareRateBps + 5000) / 10000
	}

	// FUTA (0.6% on first $7,000 of FICA wages)
	var futaWages int64
	if prevFica < FutaWageCapCents {
		if newFica <= FutaWageCapCents {
			futaWages = ficaWages
		} else {
			futaWages = FutaWageCapCents - prevFica
		}
	}
	erFuta := (futaWages*FutaRateBps + 5000) / 10000

	totalDeductions := sec125 + k401 + hsa + fedWithhold + stateWithhold + empOasdi + empMed
	netPay := gross - totalDeductions

	// Update employee YTD accumulators
	emp.YtdGrossCents += gross
	emp.YtdFicaTaxableCents += ficaWages
	emp.Ytd401kCents += k401
	emp.YtdHsaCents += hsa
	emp.YtdFedWithheld += fedWithhold
	emp.YtdStateWithheld += stateWithhold
	emp.YtdOasdiCents += empOasdi
	emp.YtdMedicareCents += empMed
	emp.YtdEmployerFica += erOasdi + erMed + erFuta
	emp.YtdNetPayCents += netPay

	return Paystub{
		GrossCents:       gross,
		Sec125Used:       sec125,
		K401Used:         k401,
		HsaUsed:          hsa,
		FedWithholding:   fedWithhold,
		StateWithholding: stateWithhold,
		EmployeeOasdi:    empOasdi,
		EmployeeMedicare: empMed,
		EmployerOasdi:    erOasdi,
		EmployerMedicare: erMed,
		EmployerFuta:     erFuta,
		NetPayCents:      netPay,
	}
}
