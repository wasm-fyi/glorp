import {
  resetCia,
  readReg,
  writeReg,
  stepPhi2,
  stepTodPulse,
  irqAsserted,
  triggerFlagPin,
  setCntPin,
  serialLog,
  REG_PRA,
  REG_PRB,
  REG_DDRA,
  REG_DDRB,
  REG_TALO,
  REG_TAHI,
  REG_TBLO,
  REG_TBHI,
  REG_TOD_10TH,
  REG_TOD_SEC,
  REG_TOD_MIN,
  REG_TOD_HR,
  REG_SDR,
  REG_ICR,
  REG_CRA,
  REG_CRB,
  IRQ_TA,
  IRQ_TB,
  IRQ_ALRM,
  IRQ_SDR,
} from "./cia6526";

const TX_BYTES_PTR = memory.data<u8>([0xa5, 0x3c, 0x99, 0x55, 0xf0, 0x0f, 0x81, 0x7e]);
const TX_BYTES_LEN: u32 = 8;

@inline
function fnvMix(h: u64, val: u64): u64 {
  h ^= val;
  return h * 1099511628211;
}

export function benchmark(): u64 {
  resetCia();
  let hash: u64 = 14695981039346656037;

  // Scenario 1: Timer A -> Timer B 32-bit cascade with PB6/PB7 toggle outputs
  writeReg(REG_DDRA, 0xff);
  writeReg(REG_DDRB, 0xff);
  writeReg(REG_PRA, 0x5a);
  writeReg(REG_PRB, 0x00);

  writeReg(REG_TALO, 17);
  writeReg(REG_TAHI, 0);
  writeReg(REG_TBLO, 5);
  writeReg(REG_TBHI, 0);
  writeReg(REG_ICR, 0x80 | IRQ_TA | IRQ_TB | IRQ_ALRM | IRQ_SDR);
  writeReg(REG_CRB, 0x40 | 0x06 | 0x11);
  writeReg(REG_CRA, 0x06 | 0x11);

  for (let tick: u32 = 0; tick < 240; tick++) {
    setCntPin((tick & 1) == 0);
    stepPhi2(7);
    if ((tick & 3) == 0) {
      hash = fnvMix(hash, <u64>readReg(REG_PRB));
      hash = fnvMix(hash, <u64>readReg(REG_TALO));
      hash = fnvMix(hash, <u64>readReg(REG_TBLO));
      hash = fnvMix(hash, irqAsserted() ? 1 : 0);
    }
    if (irqAsserted()) {
      hash = fnvMix(hash, <u64>readReg(REG_ICR));
    }
  }

  // Scenario 2: One-shot timer + synchronous serial shift register (SDR) output
  writeReg(REG_CRA, 0x00);
  writeReg(REG_TALO, 4);
  writeReg(REG_TAHI, 0);
  writeReg(REG_CRA, 0x41 | 0x10);
  for (let i: u32 = 0; i < TX_BYTES_LEN; i++) {
    writeReg(REG_SDR, load<u8>(TX_BYTES_PTR + i));
    stepPhi2(96);
    hash = fnvMix(hash, <u64>serialLog);
    hash = fnvMix(hash, <u64>readReg(REG_ICR));
  }

  // One-shot pulse check
  writeReg(REG_CRA, 0x08 | 0x11);
  stepPhi2(10);
  hash = fnvMix(hash, <u64>readReg(REG_CRA));
  hash = fnvMix(hash, <u64>readReg(REG_ICR));

  // Scenario 3: BCD Time-Of-Day (TOD) clock rollover across 11:59:59.9 AM -> 12:00:00.0 PM + Alarm
  writeReg(REG_CRB, 0x80);
  writeReg(REG_TOD_HR, 0x92);
  writeReg(REG_TOD_MIN, 0x00);
  writeReg(REG_TOD_SEC, 0x02);
  writeReg(REG_TOD_10TH, 0x03);

  writeReg(REG_CRB, 0x00);
  writeReg(REG_CRA, 0x00);
  writeReg(REG_TOD_HR, 0x11);
  writeReg(REG_TOD_MIN, 0x59);
  writeReg(REG_TOD_SEC, 0x58);
  writeReg(REG_TOD_10TH, 0x05);

  for (let p: u32 = 0; p < 300; p++) {
    stepTodPulse();
    if (p == 120) {
      const latchedHr = readReg(REG_TOD_HR);
      stepTodPulse();
      stepTodPulse();
      const latchedSec = readReg(REG_TOD_SEC);
      const latched10 = readReg(REG_TOD_10TH);
      hash = fnvMix(hash, (<u64>latchedHr << 16) | (<u64>latchedSec << 8) | <u64>latched10);
    }
    if (irqAsserted()) {
      hash = fnvMix(hash, <u64>readReg(REG_ICR));
    }
  }

  triggerFlagPin();
  hash = fnvMix(hash, <u64>readReg(REG_TOD_HR));
  hash = fnvMix(hash, <u64>readReg(REG_TOD_MIN));
  hash = fnvMix(hash, <u64>readReg(REG_TOD_SEC));
  hash = fnvMix(hash, <u64>readReg(REG_TOD_10TH));
  hash = fnvMix(hash, <u64>readReg(REG_ICR));

  return hash;
}
