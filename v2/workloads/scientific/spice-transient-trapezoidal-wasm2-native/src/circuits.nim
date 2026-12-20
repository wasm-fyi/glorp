# Suite of nonlinear transient circuits exercising MNA trapezoidal/Gear-2 stamps,
# Shockley diodes, Ebers-Moll BJT, RLC resonance, and ringing suppression.

import models
import transient
import types

# Circuit 1: Full-wave 4-diode bridge rectifier with Pi-section RLC filter
# Nodes:
#   1: AC source (+)
#   2: AC source (-) / transformer secondary return
#   3: bridge DC output (+)
#   4: after choke series resistance
#   5: load output (+)
proc simBridgeRectifier*(c: var Circuit): TransientMetrics =
  resetCircuit(c, 5)
  # 60 Hz 18 V peak sinusoidal transformer secondary with 1.5 ohm source impedance
  addVSourceSin(c, 1, 2, 0.0, 18.0, 60.0, 0.0)
  addResistor(c, 2, 0, 100.0e3) # ground reference bleed
  # 4-diode bridge: (1->3), (2->3), (0->1), (0->2)
  addDiode(c, 1, 3, isat = 2.0e-12, nEmit = 1.6, cjo = 25.0e-12, tt = 15.0e-9)
  addDiode(c, 2, 3, isat = 2.0e-12, nEmit = 1.6, cjo = 25.0e-12, tt = 15.0e-9)
  addDiode(c, 0, 1, isat = 2.0e-12, nEmit = 1.6, cjo = 25.0e-12, tt = 15.0e-9)
  addDiode(c, 0, 2, isat = 2.0e-12, nEmit = 1.6, cjo = 25.0e-12, tt = 15.0e-9)
  # Pi-section RLC filter: C1=470uF, L=45mH + R_esr=2.2 ohm, C2=330uF, R_load=120 ohm
  addCapacitor(c, 3, 0, 470.0e-6)
  addResistor(c, 3, 4, 2.2)
  addInductor(c, 4, 5, 45.0e-3)
  addCapacitor(c, 5, 0, 330.0e-6)
  addResistor(c, 5, 0, 120.0)

  # Simulate 5 AC cycles (84 ms) to reach steady-state ripple
  return runTransient(c, tStop = 0.084, hInit = 20.0e-6, hMin = 1.0e-6, hMax = 150.0e-6, outNode = 5, forceGear2 = false)

# Circuit 2: Buck DC-DC switching converter with freewheeling diode & RLC snubber
# Exercises sharp switching breakpoints and trapezoidal ringing suppression.
proc simBuckConverter*(c: var Circuit, forceGear2: bool): TransientMetrics =
  resetCircuit(c, 6)
  # 50 kHz PWM pulse: 0V -> 24V, 40% duty cycle, 120ns edges
  addVSourcePulse(c, 1, 0, v1 = 0.0, v2 = 24.0, delay = 1.0e-6, tr = 120.0e-9, tf = 120.0e-9, pw = 8.0e-6, period = 20.0e-6)
  # Switch on-resistance + parasitic stray inductance
  addResistor(c, 1, 2, 0.35)
  addInductor(c, 2, 3, 0.8e-6)
  # Freewheeling diode from ground to switching node 3 + RC snubber (node 3 -> 4 -> 0)
  addDiode(c, 0, 3, isat = 5.0e-11, nEmit = 1.35, cjo = 40.0e-12, tt = 8.0e-9)
  addResistor(c, 3, 4, 22.0)
  addCapacitor(c, 4, 0, 2.2e-9)
  # Main buck LC filter: L=180uH + R_dcr=0.4 ohm, C_out=47uF + R_esr=0.15 ohm, R_load=12 ohm
  addInductor(c, 3, 5, 180.0e-6)
  addResistor(c, 5, 6, 0.4)
  addCapacitor(c, 6, 0, 47.0e-6)
  addResistor(c, 6, 0, 12.0)

  # Simulate 30 switching cycles (600 us)
  return runTransient(c, tStop = 600.0e-6, hInit = 60.0e-9, hMin = 5.0e-9, hMax = 0.8e-6, outNode = 6, forceGear2 = forceGear2)

# Circuit 3: 5-stage diode-clamped lumped RLC transmission line ladder
# Exercises wave propagation, reflections, and nonlinear overshoot clamping.
proc simRLCLadder*(c: var Circuit): TransientMetrics =
  # Nodes: 1 (src), 2..12 (5 cascaded R-L-C stages), 13 (clamp rail +3.3V)
  resetCircuit(c, 13)
  addVSourcePulse(c, 1, 0, v1 = 0.0, v2 = 5.0, delay = 20.0e-9, tr = 15.0e-9, tf = 15.0e-9, pw = 250.0e-9, period = 1.0e-6)
  addVSourceDC(c, 13, 0, 3.3)
  addResistor(c, 1, 2, 18.0)

  for k in 0 ..< 5:
    let nIn = int32(2 + 2 * k)
    let nMid = int32(3 + 2 * k)
    let nOut = int32(4 + 2 * k)
    addResistor(c, nIn, nMid, 4.5)
    addInductor(c, nMid, nOut, 65.0e-9)
    addCapacitor(c, nOut, 0, 180.0e-12)

  # Midpoint (node 6) and far-end (node 12) ESD clamp diodes to +3.3V rail (node 13) and GND
  addDiode(c, 6, 13, isat = 1.0e-13, nEmit = 1.1, cjo = 4.0e-12, tt = 1.0e-9)
  addDiode(c, 0, 6, isat = 1.0e-13, nEmit = 1.1, cjo = 4.0e-12, tt = 1.0e-9)
  addDiode(c, 12, 13, isat = 1.0e-13, nEmit = 1.1, cjo = 4.0e-12, tt = 1.0e-9)
  addDiode(c, 0, 12, isat = 1.0e-13, nEmit = 1.1, cjo = 4.0e-12, tt = 1.0e-9)
  # High-Z mismatched load (470 ohm) to provoke strong reflections & clamping
  addResistor(c, 12, 0, 470.0)

  return runTransient(c, tStop = 3.0e-6, hInit = 2.0e-9, hMin = 0.2e-9, hMax = 10.0e-9, outNode = 12, forceGear2 = false)

# Circuit 4: Common-emitter NPN BJT amplifier with RC coupling & antiparallel diode clipper
# Nodes: 1=VCC(12V), 2=Vin, 3=Base, 4=Collector, 5=Emitter, 6=Vout
proc simBJTClipperAmp*(c: var Circuit): TransientMetrics =
  resetCircuit(c, 6)
  addVSourceDC(c, 1, 0, 12.0)
  addVSourceSin(c, 2, 0, 0.0, 0.18, 2.5e3, 0.0) # 2.5 kHz, 180 mVpp overdrive
  # Input coupling RC
  addCapacitor(c, 2, 3, 4.7e-6)
  # Voltage divider bias for base
  addResistor(c, 1, 3, 47.0e3)
  addResistor(c, 3, 0, 10.0e3)
  # Collector load & emitter degeneration with bypass cap
  addResistor(c, 1, 4, 2.2e3)
  addResistor(c, 5, 0, 470.0)
  addCapacitor(c, 5, 0, 22.0e-6)
  # NPN BJT (C=4, B=3, E=5)
  addBJT(c, nc = 4, nb = 3, ne = 5, isat = 2.0e-15, bf = 130.0, br = 3.0, vaf = 90.0)
  # Output coupling cap + load resistor + soft antiparallel diode clipper
  addCapacitor(c, 4, 6, 2.2e-6)
  addResistor(c, 6, 0, 4.7e3)
  addDiode(c, 6, 0, isat = 1.0e-14, nEmit = 1.15, cjo = 6.0e-12, tt = 2.0e-9)
  addDiode(c, 0, 6, isat = 1.0e-14, nEmit = 1.15, cjo = 6.0e-12, tt = 2.0e-9)

  return runTransient(c, tStop = 4.0e-3, hInit = 2.0e-6, hMin = 0.2e-6, hMax = 12.0e-6, outNode = 6, forceGear2 = false)
