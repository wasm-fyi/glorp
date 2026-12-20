package main

type DayCountConv uint8

const (
	ConvAct360 DayCountConv = iota
	ConvAct365F
	Conv30360US
	ConvActActISDA
)

var monthDaysLUT = [12]int{31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31}

type CivilDate struct {
	Year  int
	Month int
	Day   int
}

func isLeapYear(y int) bool {
	return (y%4 == 0 && y%100 != 0) || (y%400 == 0)
}

func daysInMonth(y, m int) int {
	if m == 2 && isLeapYear(y) {
		return 29
	}
	return monthDaysLUT[m-1]
}

// DaysFromCivil converts a Gregorian civil date to days since 1970-01-01.
func DaysFromCivil(d CivilDate) int {
	y := d.Year
	m := d.Month
	if m <= 2 {
		y--
	}
	era := y / 400
	if y < 0 {
		era = (y - 399) / 400
	}
	yoe := y - era*400
	mAdj := m + 9
	if m > 2 {
		mAdj = m - 3
	}
	doy := (153*mAdj+2)/5 + d.Day - 1
	doe := yoe*365 + yoe/4 - yoe/100 + doy
	return era*146097 + doe - 719468
}

func AddMonths(d CivilDate, months int) CivilDate {
	totalMonths := (d.Year*12 + (d.Month - 1)) + months
	ny := totalMonths / 12
	nm := (totalMonths % 12) + 1
	dim := daysInMonth(ny, nm)
	nd := d.Day
	if nd > dim {
		nd = dim
	}
	return CivilDate{Year: ny, Month: nm, Day: nd}
}

func AddDays(d CivilDate, days int) CivilDate {
	z := DaysFromCivil(d) + days + 719468
	era := z / 146097
	if z < 0 {
		era = (z - 146096) / 146097
	}
	doe := z - era*146097
	yoe := (doe - doe/1460 + doe/36524 - doe/146096) / 365
	y := yoe + era*400
	doy := doe - (365*yoe + yoe/4 - yoe/100)
	mp := (5*doy + 2) / 153
	day := doy - (153*mp+2)/5 + 1
	month := mp + 3
	if mp >= 10 {
		month = mp - 9
	}
	if month <= 2 {
		y++
	}
	return CivilDate{Year: y, Month: month, Day: day}
}

// YearFraction computes the accrual year fraction between d1 and d2 under `conv`.
func YearFraction(d1, d2 CivilDate, conv DayCountConv) float64 {
	j1 := DaysFromCivil(d1)
	j2 := DaysFromCivil(d2)
	if j2 <= j1 {
		return 0.0
	}

	switch conv {
	case ConvAct360:
		return float64(j2-j1) / 360.0
	case ConvAct365F:
		return float64(j2-j1) / 365.0
	case Conv30360US:
		y1, m1, day1 := d1.Year, d1.Month, d1.Day
		y2, m2, day2 := d2.Year, d2.Month, d2.Day
		if day1 == 31 {
			day1 = 30
		}
		if day2 == 31 && day1 == 30 {
			day2 = 30
		}
		num := 360*(y2-y1) + 30*(m2-m1) + (day2 - day1)
		return float64(num) / 360.0
	case ConvActActISDA:
		if d1.Year == d2.Year {
			den := 365.0
			if isLeapYear(d1.Year) {
				den = 366.0
			}
			return float64(j2-j1) / den
		}
		endY1 := DaysFromCivil(CivilDate{Year: d1.Year + 1, Month: 1, Day: 1})
		den1 := 365.0
		if isLeapYear(d1.Year) {
			den1 = 366.0
		}
		startY2 := DaysFromCivil(CivilDate{Year: d2.Year, Month: 1, Day: 1})
		den2 := 365.0
		if isLeapYear(d2.Year) {
			den2 = 366.0
		}
		fullYears := float64(d2.Year - d1.Year - 1)
		return float64(endY1-j1)/den1 + fullYears + float64(j2-startY2)/den2
	}
	return float64(j2-j1) / 365.0
}
