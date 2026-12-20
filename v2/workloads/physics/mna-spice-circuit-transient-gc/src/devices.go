package main

import "math"

// pnjLim implements SPICE3 Nagel junction voltage limiting to prevent exponential overflow during Newton iterations.
func pnjLim(vnew, vold, nVt, vcrit float64) float64 {
	if vnew > vcrit && math.Abs(vnew-vold) > 2.0*nVt {
		if vold > 0.0 {
			arg := 1.0 + (vnew-vold)/nVt
			if arg > 0.0 {
				vnew = vold + nVt*math.Log(arg)
			} else {
				vnew = vcrit
			}
		} else {
			vnew = nVt * math.Log(vnew/nVt)
		}
	}
	if vnew < -50.0 {
		vnew = -50.0
	}
	return vnew
}

// fetLim limits MOSFET gate-source/drain-source step changes for smooth Newton convergence.
func fetLim(vnew, vold, vto float64) float64 {
	vtsthi := math.Abs(2.0*(vold-vto)) + 2.0
	vtstlo := vtsthi*0.5 + 2.0
	vtox := vto + 3.5
	if vnew >= vold {
		if vold >= vto {
			if vold >= vtox {
				if vnew > vold+2.0 {
					vnew = vold + 2.0
				}
			} else if vnew > vtox {
				vnew = vtox
			}
		} else {
			if vnew > vold+vtsthi {
				vnew = vold + vtsthi
			}
		}
	} else {
		if vold >= vto {
			if vnew < vto-0.5 {
				vnew = vto - 0.5
			}
		} else {
			if vnew < vold-vtstlo {
				vnew = vold - vtstlo
			}
		}
	}
	return vnew
}

// diodeEval computes Shockley diode current and small-signal conductance at junction voltage vd.
func diodeEval(d *Diode, vd float64) (id, gd float64) {
	if vd > -3.0*d.nVt {
		arg := vd / d.nVt
		if arg > 42.0 {
			// Linearized tangent extension above 42*nVt
			e42 := math.Exp(42.0)
			g42 := (d.is / d.nVt) * e42
			i42 := d.is * (e42 - 1.0)
			id = i42 + g42*(vd-42.0*d.nVt) + d.gmin*vd
			gd = g42 + d.gmin
			return
		}
		ev := math.Exp(arg)
		id = d.is*(ev-1.0) + d.gmin*vd
		gd = (d.is/d.nVt)*ev + d.gmin
		return
	}
	arg := 3.0 * d.nVt / (vd * math.E)
	arg3 := arg * arg * arg
	id = -d.is*(1.0+arg3) + d.gmin*vd
	gd = d.is*3.0*arg3/vd + d.gmin
	if gd < d.gmin {
		gd = d.gmin
	}
	return
}

// mosfetEval computes Level-1 Shichman-Hodges MOSFET drain current and transconductances (gm, gds),
// returning effective (effD, effS) after source/drain swap in reverse bias so one unified stamp handles both modes.
func mosfetEval(m *Mosfet, vD, vG, vS float64) (effD, effS int, vgsOut, vdsOut, ids, gm, gds float64) {
	effD = m.nD
	effS = m.nS
	vgsRaw := vG - vS
	vdsRaw := vD - vS

	if !m.isPMOS {
		if vdsRaw < 0.0 {
			effD, effS = m.nS, m.nD
			vgsRaw = vG - vD
			vdsRaw = vS - vD
		}
		vgsOut = vgsRaw
		vdsOut = vdsRaw
		vov := vgsRaw - m.vth
		if vov <= 0.0 {
			ids = 1e-11 * vdsRaw
			gm = 0.0
			gds = 1e-11
		} else if vdsRaw < vov {
			mod := 1.0 + m.lambda*vdsRaw
			ids = m.kp * (vov*vdsRaw - 0.5*vdsRaw*vdsRaw) * mod
			gm = m.kp * vdsRaw * mod
			gds = m.kp*((vov-vdsRaw)*mod+m.lambda*(vov*vdsRaw-0.5*vdsRaw*vdsRaw)) + 1e-11
		} else {
			mod := 1.0 + m.lambda*vdsRaw
			ids = 0.5 * m.kp * vov * vov * mod
			gm = m.kp * vov * mod
			gds = 0.5*m.kp*vov*vov*m.lambda + 1e-11
		}
		return
	}

	// PMOS: normal conduction has V_S >= V_D (vdsRaw <= 0)
	if vdsRaw > 0.0 {
		effD, effS = m.nS, m.nD
		vgsRaw = vG - vD
		vdsRaw = vS - vD
	}
	vgsOut = vgsRaw
	vdsOut = vdsRaw
	vsg := -vgsRaw
	vsd := -vdsRaw
	vov := vsg - m.vth
	if vov <= 0.0 {
		ids = -1e-11 * vsd
		gm = 0.0
		gds = 1e-11
	} else if vsd < vov {
		mod := 1.0 + m.lambda*vsd
		ids = -m.kp * (vov*vsd - 0.5*vsd*vsd) * mod
		gm = m.kp * vsd * mod
		gds = m.kp*((vov-vsd)*mod+m.lambda*(vov*vsd-0.5*vsd*vsd)) + 1e-11
	} else {
		mod := 1.0 + m.lambda*vsd
		ids = -0.5 * m.kp * vov * vov * mod
		gm = m.kp * vov * mod
		gds = 0.5*m.kp*vov*vov*m.lambda + 1e-11
	}
	return
}

func evalVSource(vs *VSource, t float64) float64 {
	switch vs.waveKind {
	case waveSine:
		return vs.dc + vs.amp*math.Sin(2.0*math.Pi*vs.freq*t)
	case wave2Tone:
		return vs.dc + vs.amp*math.Sin(2.0*math.Pi*vs.freq*t) + vs.amp2*math.Sin(2.0*math.Pi*vs.freq2*t)
	case wavePulse:
		if t < vs.delay {
			return vs.dc
		}
		tp := math.Mod(t-vs.delay, vs.period)
		if tp < vs.rise {
			return vs.dc + vs.amp*(tp/vs.rise)
		} else if tp < vs.rise+vs.width {
			return vs.dc + vs.amp
		} else if tp < vs.rise+vs.width+vs.rise {
			return vs.dc + vs.amp*(1.0-(tp-vs.rise-vs.width)/vs.rise)
		}
		return vs.dc
	default:
		return vs.dc
	}
}
