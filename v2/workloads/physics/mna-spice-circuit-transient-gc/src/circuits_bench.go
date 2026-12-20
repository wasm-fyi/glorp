package main

// Scene 1: Full-wave diode bridge rectifier with LC-RC smoothing filter.
// AC 12V peak 500 Hz -> 4 silicon Shockley diodes -> L-C Pi filter -> 200 ohm load.
func runBridgeRectifier(c *Circuit, s *MNASolver, seed uint64) uint64 {
	c.reset(5)
	// Node 1: AC+, Node 2: AC-, Node 3: Rectified+, Node 4: Rectified-, Node 5: Filtered Vout
	c.addVSource(1, 2, waveSine, 0.0, 12.0, 500.0)
	// Weak ground reference at AC- and Rectified- (via 1 ohm shunt)
	c.addResistor(4, 0, 0.05)

	// 4 Bridge Diodes
	c.addDiode(1, 3, 1e-12, 0.032) // D1: AC+ -> Rect+
	c.addDiode(2, 3, 1e-12, 0.032) // D2: AC- -> Rect+
	c.addDiode(4, 1, 1e-12, 0.032) // D3: Rect- -> AC+
	c.addDiode(4, 2, 1e-12, 0.032) // D4: Rect- -> AC-

	// Pi-filter: 47uF cap at node 3, 2.5mH inductor to node 5, 100uF cap + 180 ohm load
	c.addCapacitor(3, 0, 47e-6, 0.0)
	c.addInductor(3, 5, 2.5e-3)
	c.addCapacitor(5, 0, 100e-6, 0.0)
	c.addResistor(5, 0, 180.0)

	h, ok := runTransient(c, s, 0.008, 25e-6, seed)
	if !ok {
		return 0xDEAD1001
	}
	vout := nodeVolt(&s.sol, 5)
	if vout < 7.5 || vout > 11.5 {
		return 0xDEAD1002
	}
	return h
}

// Scene 2: Diode-biased Common-Source / Push-Pull MOSFET Audio Stage driven by 2-tone wave.
func runMosfetAudioAmp(c *Circuit, s *MNASolver, seed uint64) uint64 {
	c.reset(8)
	// Nodes: 1=Vcc(12V), 2=Vin, 3=GateBias, 4=DrainOut, 5=SourceDeg, 6=VoutAC, 7=BiasMid, 8=Load
	c.addVSource(1, 0, waveDC, 12.0, 0.0, 0.0)
	vsIn := c.addVSource(2, 0, wave2Tone, 0.0, 0.35, 1000.0)
	c.vsources[vsIn].amp2 = 0.20
	c.vsources[vsIn].freq2 = 3500.0

	// Diode-stabilized bias divider at node 3 (diode + resistor temperature-compensated divider -> Vg ~ 3.85V)
	c.addResistor(1, 3, 12000.0)
	c.addDiode(3, 7, 2e-12, 0.026)
	c.addResistor(7, 0, 4700.0)

	// Input AC coupling cap + bypass cap
	c.addCapacitor(2, 3, 4.7e-6, 0.0)
	c.addResistor(1, 4, 820.0)   // Drain load
	c.addResistor(5, 0, 330.0)   // Source degeneration
	c.addCapacitor(5, 0, 22e-6, 0.0) // Source bypass

	// N-MOSFET amplifier device
	c.addMosfet(4, 3, 5, false, 1.1, 0.045, 0.02)

	// Output coupling + buffer load
	c.addCapacitor(4, 6, 4.7e-6, 0.0)
	c.addResistor(6, 0, 4700.0)
	c.addResistor(6, 8, 100.0)
	c.addCapacitor(8, 0, 10e-9, 0.0)
	c.addResistor(8, 0, 4700.0)

	h, ok := runTransient(c, s, 0.0025, 10e-6, seed)
	if !ok {
		return 0xDEAD2001
	}
	vDrain := nodeVolt(&s.sol, 4)
	if vDrain < 2.0 || vDrain > 11.5 {
		return 0xDEAD2002
	}
	return h
}

// Scene 3: 3-stage Complementary CMOS Ring Oscillator + parasitic load capacitors.
func runCmosRingOscillator(c *Circuit, s *MNASolver, seed uint64) uint64 {
	c.reset(5)
	// Node 1=Vdd(5V), Node 2=Out1, Node 3=Out2, Node 4=Out3, Node 5=KickPulse
	c.addVSource(1, 0, waveDC, 5.0, 0.0, 0.0)
	// Brief startup kick pulse coupled via small resistor to break symmetric metastable state
	kp := c.addVSource(5, 0, wavePulse, 0.0, 3.0, 0.0)
	c.vsources[kp].delay = 1e-8
	c.vsources[kp].rise = 2e-8
	c.vsources[kp].width = 8e-8
	c.vsources[kp].period = 1.0
	c.addResistor(5, 2, 15000.0)

	// Stage 1: input=Out3(4), output=Out1(2)
	c.addMosfet(2, 4, 1, true, 0.9, 0.008, 0.03)
	c.addMosfet(2, 4, 0, false, 0.9, 0.010, 0.03)
	c.addCapacitor(2, 0, 15e-12, 0.1)

	// Stage 2: input=Out1(2), output=Out2(3)
	c.addMosfet(3, 2, 1, true, 0.9, 0.008, 0.03)
	c.addMosfet(3, 2, 0, false, 0.9, 0.010, 0.03)
	c.addCapacitor(3, 0, 15e-12, 4.8)

	// Stage 3: input=Out2(3), output=Out3(4)
	c.addMosfet(4, 3, 1, true, 0.9, 0.008, 0.03)
	c.addMosfet(4, 3, 0, false, 0.9, 0.010, 0.03)
	c.addCapacitor(4, 0, 15e-12, 0.2)

	h, ok := runTransient(c, s, 6e-6, 2e-8, seed)
	if !ok {
		return 0xDEAD3001
	}
	v2 := nodeVolt(&s.sol, 2)
	if v2 < -0.5 || v2 > 5.5 {
		return 0xDEAD3002
	}
	return h
}
