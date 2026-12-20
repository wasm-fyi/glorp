package main

import "math"

const gravity = 9.81

type ArmParams struct {
	m1, m2 float64
	l1, l2 float64
	lc1, lc2 float64
	i1, i2 float64
	b1, b2 float64
}

type ArmState struct {
	q1, q2   float64
	qd1, qd2 float64
}

type SmcConfig struct {
	lam1, lam2 float64 // Sliding surface slopes: s = edot + lam * e
	k1, k2     float64 // Switching gains bounding uncertainty
	phi1, phi2 float64 // Boundary-layer thickness for tanh saturation
	uMax       float64
	useSign    bool    // If true, discontinuous sign(s) (used in verification contrast)
}

func nominalArm() ArmParams {
	return ArmParams{
		m1: 3.2, m2: 2.0,
		l1: 0.45, l2: 0.40,
		lc1: 0.225, lc2: 0.20,
		i1: 0.06, i2: 0.03,
		b1: 0.35, b2: 0.22,
	}
}

func clampF64(x, lo, hi float64) float64 {
	if x < lo {
		return lo
	}
	if x > hi {
		return hi
	}
	return x
}

func armDynamicsMatrices(p ArmParams, q1, q2, qd1, qd2 float64) (m11, m12, m22, c11, c12, c21, g1, g2 float64) {
	c2 := math.Cos(q2)
	s2 := math.Sin(q2)
	h := p.m2 * p.l1 * p.lc2

	m11 = p.m1*p.lc1*p.lc1 + p.i1 + p.m2*(p.l1*p.l1+p.lc2*p.lc2+2.0*p.l1*p.lc2*c2) + p.i2
	m12 = p.m2*(p.lc2*p.lc2+p.l1*p.lc2*c2) + p.i2
	m22 = p.m2*p.lc2*p.lc2 + p.i2

	c11 = -h * s2 * qd2
	c12 = -h * s2 * (qd1 + qd2)
	c21 = h * s2 * qd1

	g1 = (p.m1*p.lc1 + p.m2*p.l1)*gravity*math.Cos(q1) + p.m2*p.lc2*gravity*math.Cos(q1+q2)
	g2 = p.m2 * p.lc2 * gravity * math.Cos(q1+q2)
	return
}

func computeSmcControl(
	nom ArmParams,
	cfg SmcConfig,
	st ArmState,
	qd1Ref, qd2Ref, qd1DotRef, qd2DotRef, qd1DDotRef, qd2DDotRef float64,
) (u1, u2, s1, s2 float64) {
	e1 := st.q1 - qd1Ref
	e2 := st.q2 - qd2Ref
	ed1 := st.qd1 - qd1DotRef
	ed2 := st.qd2 - qd2DotRef

	// Sliding surface hyperplane s = edot + Lambda * e
	s1 = ed1 + cfg.lam1*e1
	s2 = ed2 + cfg.lam2*e2

	// Reference velocity & acceleration on the sliding manifold
	qrDot1 := qd1DotRef - cfg.lam1*e1
	qrDot2 := qd2DotRef - cfg.lam2*e2
	qrDDot1 := qd1DDotRef - cfg.lam1*ed1
	qrDDot2 := qd2DDotRef - cfg.lam2*ed2

	m11, m12, m22, c11, c12, c21, g1, g2 := armDynamicsMatrices(nom, st.q1, st.q2, st.qd1, st.qd2)

	uEq1 := m11*qrDDot1 + m12*qrDDot2 + c11*qrDot1 + c12*qrDot2 + nom.b1*st.qd1 + g1
	uEq2 := m12*qrDDot1 + m22*qrDDot2 + c21*qrDot1 + nom.b2*st.qd2 + g2

	var sw1, sw2 float64
	if cfg.useSign {
		if s1 > 0 {
			sw1 = -cfg.k1
		} else if s1 < 0 {
			sw1 = cfg.k1
		}
		if s2 > 0 {
			sw2 = -cfg.k2
		} else if s2 < 0 {
			sw2 = cfg.k2
		}
	} else {
		// Smooth tanh boundary-layer saturation eliminates high-frequency chatter
		sw1 = -cfg.k1 * math.Tanh(s1/cfg.phi1)
		sw2 = -cfg.k2 * math.Tanh(s2/cfg.phi2)
	}

	u1 = clampF64(uEq1+sw1, -cfg.uMax, cfg.uMax)
	u2 = clampF64(uEq2+sw2, -cfg.uMax, cfg.uMax)
	return
}

func evalArmAccel(p ArmParams, st ArmState, u1, u2, dist1, dist2 float64) (qdd1, qdd2 float64) {
	m11, m12, m22, c11, c12, c21, g1, g2 := armDynamicsMatrices(p, st.q1, st.q2, st.qd1, st.qd2)
	tau1 := u1 + dist1 - (c11*st.qd1 + c12*st.qd2 + p.b1*st.qd1 + g1)
	tau2 := u2 + dist2 - (c21*st.qd1 + p.b2*st.qd2 + g2)

	det := m11*m22 - m12*m12
	invDet := 1.0 / det
	qdd1 = (m22*tau1 - m12*tau2) * invDet
	qdd2 = (-m12*tau1 + m11*tau2) * invDet
	return
}

func evalDeriv(p ArmParams, s ArmState, u1, u2, dist1, dist2 float64) (dq1, dq2, dqd1, dqd2 float64) {
	a1, a2 := evalArmAccel(p, s, u1, u2, dist1, dist2)
	return s.qd1, s.qd2, a1, a2
}

func rk4ArmStep(p ArmParams, st ArmState, u1, u2, dist1, dist2, dt float64) ArmState {
	k1q1, k1q2, k1v1, k1v2 := evalDeriv(p, st, u1, u2, dist1, dist2)
	k2q1, k2q2, k2v1, k2v2 := evalDeriv(p, ArmState{
		st.q1 + 0.5*dt*k1q1, st.q2 + 0.5*dt*k1q2,
		st.qd1 + 0.5*dt*k1v1, st.qd2 + 0.5*dt*k1v2,
	}, u1, u2, dist1, dist2)
	k3q1, k3q2, k3v1, k3v2 := evalDeriv(p, ArmState{
		st.q1 + 0.5*dt*k2q1, st.q2 + 0.5*dt*k2q2,
		st.qd1 + 0.5*dt*k2v1, st.qd2 + 0.5*dt*k2v2,
	}, u1, u2, dist1, dist2)
	k4q1, k4q2, k4v1, k4v2 := evalDeriv(p, ArmState{
		st.q1 + dt*k3q1, st.q2 + dt*k3q2,
		st.qd1 + dt*k3v1, st.qd2 + dt*k3v2,
	}, u1, u2, dist1, dist2)

	dt6 := dt / 6.0
	return ArmState{
		q1:  st.q1 + dt6*(k1q1+2.0*k2q1+2.0*k3q1+k4q1),
		q2:  st.q2 + dt6*(k1q2+2.0*k2q2+2.0*k3q2+k4q2),
		qd1: st.qd1 + dt6*(k1v1+2.0*k2v1+2.0*k3v1+k4v1),
		qd2: st.qd2 + dt6*(k1v2+2.0*k2v2+2.0*k3v2+k4v2),
	}
}
