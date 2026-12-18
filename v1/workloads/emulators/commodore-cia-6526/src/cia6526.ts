// MOS 6526 Complex Interface Adapter (CIA) hardware state machine

export const REG_PRA: u32 = 0x00;
export const REG_PRB: u32 = 0x01;
export const REG_DDRA: u32 = 0x02;
export const REG_DDRB: u32 = 0x03;
export const REG_TALO: u32 = 0x04;
export const REG_TAHI: u32 = 0x05;
export const REG_TBLO: u32 = 0x06;
export const REG_TBHI: u32 = 0x07;
export const REG_TOD_10TH: u32 = 0x08;
export const REG_TOD_SEC: u32 = 0x09;
export const REG_TOD_MIN: u32 = 0x0a;
export const REG_TOD_HR: u32 = 0x0b;
export const REG_SDR: u32 = 0x0c;
export const REG_ICR: u32 = 0x0d;
export const REG_CRA: u32 = 0x0e;
export const REG_CRB: u32 = 0x0f;

export const IRQ_TA: u8 = 0x01;
export const IRQ_TB: u8 = 0x02;
export const IRQ_ALRM: u8 = 0x04;
export const IRQ_SDR: u8 = 0x08;
export const IRQ_FLAG: u8 = 0x10;

// Ports
let pra: u8 = 0;
let prb: u8 = 0;
let ddra: u8 = 0;
let ddrb: u8 = 0;
let extA: u8 = 0xff;
let extB: u8 = 0xff;

// Timer A
let taCounter: u16 = 0xffff;
let taLatch: u16 = 0xffff;
let taOutToggle: bool = false;
let taUnderflowThisCycle: bool = false;

// Timer B
let tbCounter: u16 = 0xffff;
let tbLatch: u16 = 0xffff;
let tbOutToggle: bool = false;

// Control registers
let cra: u8 = 0;
let crb: u8 = 0;

// Interrupts
let icrData: u8 = 0;
let icrMask: u8 = 0;

// TOD clock, latch, and alarm (BCD)
let tod10th: u8 = 0;
let todSec: u8 = 0;
let todMin: u8 = 0;
let todHr: u8 = 0x01;
let todLatch10th: u8 = 0;
let todLatchSec: u8 = 0;
let todLatchMin: u8 = 0;
let todLatchHr: u8 = 0x01;
let todLatched: bool = false;
let todHalted: bool = false;
let todSubTick: u32 = 0;

let alarm10th: u8 = 0;
let alarmSec: u8 = 0;
let alarmMin: u8 = 0;
let alarmHr: u8 = 0;

// Synchronous Serial Data Register (SDR)
let sdr: u8 = 0;
let sdrShiftReg: u8 = 0;
let sdrBitsLeft: u8 = 0;
let sdrPending: bool = false;
let sdrClockPhase: bool = false;
let spLine: u8 = 1;
let cntLine: bool = true;
let prevCntLine: bool = true;
export let serialLog: u32 = 0;

@inline
function incBcd(val: u8, maxVal: u8): u8 {
  let lo: u8 = (val & 0x0f) + 1;
  let hi: u8 = val & 0xf0;
  if (lo > 9) {
    lo = 0;
    hi += 0x10;
  }
  const next: u8 = hi | lo;
  return next > maxVal ? 0 : next;
}

export function resetCia(): void {
  pra = 0;
  prb = 0;
  ddra = 0;
  ddrb = 0;
  extA = 0xff;
  extB = 0xff;

  taCounter = 0xffff;
  taLatch = 0xffff;
  taOutToggle = false;
  taUnderflowThisCycle = false;

  tbCounter = 0xffff;
  tbLatch = 0xffff;
  tbOutToggle = false;

  cra = 0;
  crb = 0;
  icrData = 0;
  icrMask = 0;

  tod10th = 0;
  todSec = 0;
  todMin = 0;
  todHr = 0x01;
  todLatch10th = 0;
  todLatchSec = 0;
  todLatchMin = 0;
  todLatchHr = 0x01;
  todLatched = false;
  todHalted = false;
  todSubTick = 0;

  alarm10th = 0;
  alarmSec = 0;
  alarmMin = 0;
  alarmHr = 0;

  sdr = 0;
  sdrShiftReg = 0;
  sdrBitsLeft = 0;
  sdrPending = false;
  sdrClockPhase = false;
  spLine = 1;
  cntLine = true;
  prevCntLine = true;
  serialLog = 0;
}

export function irqAsserted(): bool {
  return (icrData & icrMask & 0x1f) != 0;
}

export function triggerFlagPin(): void {
  icrData |= IRQ_FLAG;
}

export function setCntPin(high: bool): void {
  cntLine = high;
}

export function readReg(reg: u32): u8 {
  const r = reg & 0x0f;
  if (r == REG_PRA) {
    return (pra & ddra) | (extA & ~ddra);
  }
  if (r == REG_PRB) {
    let val: u8 = (prb & ddrb) | (extB & ~ddrb);
    if ((cra & 0x02) != 0) {
      const bit6: u8 = taOutToggle ? 0x40 : 0x00;
      val = (val & ~0x40) | bit6;
    }
    if ((crb & 0x02) != 0) {
      const bit7: u8 = tbOutToggle ? 0x80 : 0x00;
      val = (val & ~0x80) | bit7;
    }
    return val;
  }
  if (r == REG_DDRA) return ddra;
  if (r == REG_DDRB) return ddrb;
  if (r == REG_TALO) return <u8>(taCounter & 0xff);
  if (r == REG_TAHI) return <u8>((taCounter >> 8) & 0xff);
  if (r == REG_TBLO) return <u8>(tbCounter & 0xff);
  if (r == REG_TBHI) return <u8>((tbCounter >> 8) & 0xff);

  if (r == REG_TOD_10TH) {
    const out = todLatched ? todLatch10th : tod10th;
    todLatched = false;
    return out;
  }
  if (r == REG_TOD_SEC) {
    return todLatched ? todLatchSec : todSec;
  }
  if (r == REG_TOD_MIN) {
    return todLatched ? todLatchMin : todMin;
  }
  if (r == REG_TOD_HR) {
    if (!todLatched) {
      todLatch10th = tod10th;
      todLatchSec = todSec;
      todLatchMin = todMin;
      todLatchHr = todHr;
      todLatched = true;
    }
    return todLatchHr;
  }
  if (r == REG_SDR) return sdr;
  if (r == REG_ICR) {
    let ret: u8 = icrData & 0x1f;
    if ((ret & icrMask) != 0) {
      ret |= 0x80;
    }
    icrData = 0;
    return ret;
  }
  if (r == REG_CRA) return cra & 0xef;
  return crb & 0xef;
}

@inline
function checkTodAlarm(): void {
  if (
    tod10th == alarm10th &&
    todSec == alarmSec &&
    todMin == alarmMin &&
    todHr == alarmHr
  ) {
    icrData |= IRQ_ALRM;
  }
}

export function writeReg(reg: u32, val: u8): void {
  const r = reg & 0x0f;
  if (r == REG_PRA) {
    pra = val;
    return;
  }
  if (r == REG_PRB) {
    prb = val;
    return;
  }
  if (r == REG_DDRA) {
    ddra = val;
    return;
  }
  if (r == REG_DDRB) {
    ddrb = val;
    return;
  }
  if (r == REG_TALO) {
    taLatch = (taLatch & 0xff00) | <u16>val;
    return;
  }
  if (r == REG_TAHI) {
    taLatch = (taLatch & 0x00ff) | ((<u16>val) << 8);
    if ((cra & 0x01) == 0) {
      taCounter = taLatch;
    }
    return;
  }
  if (r == REG_TBLO) {
    tbLatch = (tbLatch & 0xff00) | <u16>val;
    return;
  }
  if (r == REG_TBHI) {
    tbLatch = (tbLatch & 0x00ff) | ((<u16>val) << 8);
    if ((crb & 0x01) == 0) {
      tbCounter = tbLatch;
    }
    return;
  }

  if (r == REG_TOD_10TH) {
    if ((crb & 0x80) != 0) {
      alarm10th = val & 0x0f;
    } else {
      tod10th = val & 0x0f;
      todHalted = false;
      checkTodAlarm();
    }
    return;
  }
  if (r == REG_TOD_SEC) {
    if ((crb & 0x80) != 0) {
      alarmSec = val & 0x7f;
    } else {
      todSec = val & 0x7f;
    }
    return;
  }
  if (r == REG_TOD_MIN) {
    if ((crb & 0x80) != 0) {
      alarmMin = val & 0x7f;
    } else {
      todMin = val & 0x7f;
    }
    return;
  }
  if (r == REG_TOD_HR) {
    if ((crb & 0x80) != 0) {
      alarmHr = val & 0x9f;
    } else {
      todHr = val & 0x9f;
      todHalted = true;
    }
    return;
  }

  if (r == REG_SDR) {
    sdr = val;
    if ((cra & 0x40) != 0) {
      if (sdrBitsLeft == 0) {
        sdrShiftReg = val;
        sdrBitsLeft = 8;
        sdrClockPhase = false;
      } else {
        sdrPending = true;
      }
    }
    return;
  }

  if (r == REG_ICR) {
    if ((val & 0x80) != 0) {
      icrMask |= val & 0x1f;
    } else {
      icrMask &= ~(val & 0x1f);
    }
    return;
  }

  if (r == REG_CRA) {
    const wasRunning = (cra & 0x01) != 0;
    const nowRunning = (val & 0x01) != 0;
    if (!wasRunning && nowRunning && (val & 0x04) != 0) {
      taOutToggle = true;
    }
    cra = val & 0xef;
    if ((val & 0x10) != 0) {
      taCounter = taLatch;
    }
    return;
  }

  const wasRunningB = (crb & 0x01) != 0;
  const nowRunningB = (val & 0x01) != 0;
  if (!wasRunningB && nowRunningB && (val & 0x04) != 0) {
    tbOutToggle = true;
  }
  crb = val & 0xef;
  if ((val & 0x10) != 0) {
    tbCounter = tbLatch;
  }
}

export function stepTodPulse(): void {
  if (todHalted) return;
  const limit: u32 = (cra & 0x80) != 0 ? 5 : 6;
  todSubTick += 1;
  if (todSubTick < limit) return;
  todSubTick = 0;

  tod10th = incBcd(tod10th, 0x09);
  if (tod10th == 0) {
    todSec = incBcd(todSec, 0x59);
    if (todSec == 0) {
      todMin = incBcd(todMin, 0x59);
      if (todMin == 0) {
        const pm: u8 = todHr & 0x80;
        let hr: u8 = todHr & 0x1f;
        if (hr == 0x11) {
          hr = 0x12;
          todHr = (pm ^ 0x80) | hr;
        } else if (hr == 0x12) {
          hr = 0x01;
          todHr = pm | hr;
        } else {
          hr = incBcd(hr, 0x12);
          todHr = pm | hr;
        }
      }
    }
  }
  checkTodAlarm();
}

@inline
function stepSerialShift(): void {
  if ((cra & 0x40) == 0 || sdrBitsLeft == 0) return;
  sdrClockPhase = !sdrClockPhase;
  if (!sdrClockPhase) {
    spLine = (sdrShiftReg >> 7) & 1;
    serialLog = (serialLog << 1) | <u32>spLine;
    sdrShiftReg = (sdrShiftReg << 1) & 0xff;
    sdrBitsLeft -= 1;
    if (sdrBitsLeft == 0) {
      icrData |= IRQ_SDR;
      if (sdrPending) {
        sdrShiftReg = sdr;
        sdrBitsLeft = 8;
        sdrPending = false;
      }
    }
  }
}

export function stepPhi2(cycles: u32): void {
  for (let i: u32 = 0; i < cycles; i++) {
    const cntRising = !prevCntLine && cntLine;
    prevCntLine = cntLine;

    taUnderflowThisCycle = false;
    if ((cra & 0x01) != 0) {
      const taClocked = (cra & 0x20) == 0 || cntRising;
      if (taClocked) {
        if (taCounter == 0) {
          taUnderflowThisCycle = true;
          icrData |= IRQ_TA;
          taCounter = taLatch;
          if ((cra & 0x08) != 0) cra &= ~0x01;
          if ((cra & 0x04) != 0) taOutToggle = !taOutToggle;
          stepSerialShift();
        } else {
          taCounter -= 1;
          if (taCounter == 0) {
            taUnderflowThisCycle = true;
            icrData |= IRQ_TA;
            taCounter = taLatch;
            if ((cra & 0x08) != 0) cra &= ~0x01;
            if ((cra & 0x04) != 0) taOutToggle = !taOutToggle;
            stepSerialShift();
          }
        }
      }
    }

    if ((crb & 0x01) != 0) {
      const modeB = (crb >> 5) & 0x03;
      let tbClocked = false;
      if (modeB == 0) tbClocked = true;
      else if (modeB == 1) tbClocked = cntRising;
      else if (modeB == 2) tbClocked = taUnderflowThisCycle;
      else tbClocked = taUnderflowThisCycle && cntLine;

      if (tbClocked) {
        if (tbCounter == 0) {
          icrData |= IRQ_TB;
          tbCounter = tbLatch;
          if ((crb & 0x08) != 0) crb &= ~0x01;
          if ((crb & 0x04) != 0) tbOutToggle = !tbOutToggle;
        } else {
          tbCounter -= 1;
          if (tbCounter == 0) {
            icrData |= IRQ_TB;
            tbCounter = tbLatch;
            if ((crb & 0x08) != 0) crb &= ~0x01;
            if ((crb & 0x04) != 0) tbOutToggle = !tbOutToggle;
          }
        }
      }
    }
  }
}
