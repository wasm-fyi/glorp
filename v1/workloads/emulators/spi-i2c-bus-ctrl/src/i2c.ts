// Cycle-accurate I2C Multi-Master Open-Drain Bus Simulator
// Supports START, Repeated-START, STOP, 7-bit addressing, ACK/NACK,
// multi-master wired-AND arbitration, and slave clock stretching.

const eepromPtr: usize = memory.data(256);

// Master transaction queues (up to 16 bytes per master)
const m0TxPtr: usize = memory.data(16);
const m0RxPtr: usize = memory.data(16);
const m1TxPtr: usize = memory.data(16);
const m1RxPtr: usize = memory.data(16);

// Bus wired-AND state
let busScl: u8 = 1;
let busSda: u8 = 1;
let prevBusScl: u8 = 1;
let prevBusSda: u8 = 1;

// Master state fields (indexed 0..1)
const mActivePtr: usize = memory.data(2);
const mPhasePtr: usize = memory.data(2);
const mSubPtr: usize = memory.data(2);
const mSclOutPtr: usize = memory.data(2);
const mSdaOutPtr: usize = memory.data(2);
const mAddrBytePtr: usize = memory.data(2);
const mRepAddrBytePtr: usize = memory.data(2);
const mTxLenPtr: usize = memory.data(2);
const mTxIdxPtr: usize = memory.data(2);
const mRxLenPtr: usize = memory.data(2);
const mRxIdxPtr: usize = memory.data(2);
const mBitIdxPtr: usize = memory.data(2);
const mShiftPtr: usize = memory.data(2);
const mArbLostPtr: usize = memory.data(2);
const mNackPtr: usize = memory.data(2);
const mDonePtr: usize = memory.data(2);
const mInRepReadPtr: usize = memory.data(2);

// Slave state
let slvState: u8 = 0; // 0=idle, 1=addr, 2=rx_data, 3=tx_data
let slvBit: u8 = 0;
let slvShift: u8 = 0;
let slvAddrMatch: u8 = 0; // 0=none, 0x50=eeprom, 0x48=sensor
let slvRw: u8 = 0;
let slvSdaOut: u8 = 1;
let slvSclOut: u8 = 1;
let slvStretchLeft: u8 = 0;
let eepromWordPtr: u8 = 0;
let eepromGotWordAddr: bool = false;
let sensorVal: u8 = 0x3A;

export let i2cArbLossCount: u32 = 0;
export let i2cStretchCycles: u32 = 0;
export let i2cNackCount: u32 = 0;
export let i2cStartCount: u32 = 0;
export let i2cStopCount: u32 = 0;

// Phases:
// 0=Idle, 1=StartA(SDA->0 while SCL=1), 2=StartB(SCL->0),
// 3=TxBitLow, 4=TxBitHigh, 5=AckLow, 6=AckHigh,
// 7=RxBitLow, 8=RxBitHigh, 9=MasterAckLow, 10=MasterAckHigh,
// 11=RepStartPrep, 12=StopA(SDA=0,SCL->1), 13=StopB(SDA->1)

export function resetI2c(): void {
  for (let i: i32 = 0; i < 256; i++) store<u8>(eepromPtr + <usize>i, 0);
  for (let m: i32 = 0; m < 2; m++) {
    store<u8>(mActivePtr + <usize>m, 0);
    store<u8>(mPhasePtr + <usize>m, 0);
    store<u8>(mSclOutPtr + <usize>m, 1);
    store<u8>(mSdaOutPtr + <usize>m, 1);
    store<u8>(mArbLostPtr + <usize>m, 0);
    store<u8>(mNackPtr + <usize>m, 0);
    store<u8>(mDonePtr + <usize>m, 0);
    store<u8>(mInRepReadPtr + <usize>m, 0);
  }
  busScl = 1;
  busSda = 1;
  prevBusScl = 1;
  prevBusSda = 1;
  slvState = 0;
  slvBit = 0;
  slvShift = 0;
  slvAddrMatch = 0;
  slvRw = 0;
  slvSdaOut = 1;
  slvSclOut = 1;
  slvStretchLeft = 0;
  eepromWordPtr = 0;
  eepromGotWordAddr = false;
  sensorVal = 0x3A;
  i2cArbLossCount = 0;
  i2cStretchCycles = 0;
  i2cNackCount = 0;
  i2cStartCount = 0;
  i2cStopCount = 0;
}

export function startI2cMaster(
  m: i32,
  addr7: u8,
  isRead: bool,
  txBytes: u8,
  rxBytes: u8,
  repReadAfterTx: bool
): void {
  store<u8>(mActivePtr + <usize>m, 1);
  store<u8>(mPhasePtr + <usize>m, 1);
  store<u8>(mSubPtr + <usize>m, 0);
  store<u8>(mSclOutPtr + <usize>m, 1);
  store<u8>(mSdaOutPtr + <usize>m, 1);
  store<u8>(mAddrBytePtr + <usize>m, (addr7 << 1) | (isRead ? 1 : 0));
  store<u8>(mRepAddrBytePtr + <usize>m, repReadAfterTx ? ((addr7 << 1) | 1) : 0);
  store<u8>(mTxLenPtr + <usize>m, txBytes);
  store<u8>(mTxIdxPtr + <usize>m, 0);
  store<u8>(mRxLenPtr + <usize>m, rxBytes);
  store<u8>(mRxIdxPtr + <usize>m, 0);
  store<u8>(mBitIdxPtr + <usize>m, 0);
  store<u8>(mShiftPtr + <usize>m, (addr7 << 1) | (isRead ? 1 : 0));
  store<u8>(mArbLostPtr + <usize>m, 0);
  store<u8>(mNackPtr + <usize>m, 0);
  store<u8>(mDonePtr + <usize>m, 0);
  store<u8>(mInRepReadPtr + <usize>m, 0);
}

export function setMasterTxByte(m: i32, idx: i32, val: u8): void {
  const base = (m == 0) ? m0TxPtr : m1TxPtr;
  store<u8>(base + <usize>(idx & 15), val);
}

export function getMasterRxByte(m: i32, idx: i32): u8 {
  const base = (m == 0) ? m0RxPtr : m1RxPtr;
  return load<u8>(base + <usize>(idx & 15));
}

export function isMasterDone(m: i32): bool {
  return load<u8>(mDonePtr + <usize>m) != 0;
}

export function isMasterArbLost(m: i32): bool {
  return load<u8>(mArbLostPtr + <usize>m) != 0;
}

export function isMasterNack(m: i32): bool {
  return load<u8>(mNackPtr + <usize>m) != 0;
}

function getMasterTxByte(m: i32, idx: u8): u8 {
  const base = (m == 0) ? m0TxPtr : m1TxPtr;
  return load<u8>(base + <usize>(idx & 15));
}

function putMasterRxByte(m: i32, idx: u8, val: u8): void {
  const base = (m == 0) ? m0RxPtr : m1RxPtr;
  store<u8>(base + <usize>(idx & 15), val);
}

function slavePrepareTxByte(): u8 {
  if (slvAddrMatch == 0x50) {
    const v = load<u8>(eepromPtr + <usize>eepromWordPtr);
    eepromWordPtr = (eepromWordPtr + 1) & 0xFF;
    return v;
  } else if (slvAddrMatch == 0x48) {
    const v = sensorVal;
    sensorVal = (sensorVal + 0x13) & 0xFF;
    return v;
  }
  return 0xFF;
}

function stepSlaveEdges(): void {
  // Detect START (SDA falling while SCL == 1) and STOP (SDA rising while SCL == 1)
  if (prevBusScl == 1 && busScl == 1) {
    if (prevBusSda == 1 && busSda == 0) {
      i2cStartCount++;
      slvState = 1;
      slvBit = 0;
      slvShift = 0;
      slvAddrMatch = 0;
      slvSdaOut = 1;
      return;
    }
    if (prevBusSda == 0 && busSda == 1) {
      i2cStopCount++;
      slvState = 0;
      slvBit = 0;
      slvSdaOut = 1;
      slvSclOut = 1;
      eepromGotWordAddr = false;
      return;
    }
  }

  if (slvState == 0) return;

  // Clock stretching countdown while SCL is held low by slave
  if (slvStretchLeft > 0) {
    slvStretchLeft--;
    i2cStretchCycles++;
    if (slvStretchLeft == 0) {
      slvSclOut = 1;
      slvBit = 9; // Releasing SCL creates the ACK rising edge
    }
    return;
  }

  // Rising edge of SCL: sample SDA
  if (prevBusScl == 0 && busScl == 1) {
    if (slvState == 1 || slvState == 2) {
      if (slvBit < 8) {
        slvShift = (slvShift << 1) | busSda;
        slvBit++;
      } else {
        // ACK bit rising edge done
        slvBit = 9;
      }
    } else if (slvState == 3) {
      if (slvBit < 8) {
        slvBit++;
      } else {
        // Sample master's ACK (0) / NACK (1)
        if (busSda != 0) {
          slvState = 0;
        }
        slvBit = 9;
      }
    }
  }

  // Falling edge of SCL: drive SDA / ACK / clock stretch
  if (prevBusScl == 1 && busScl == 0) {
    if (slvState == 1) {
      if (slvBit == 8) {
        const addr7 = slvShift >> 1;
        slvRw = slvShift & 1;
        if (addr7 == 0x50 || addr7 == 0x48) {
          slvAddrMatch = addr7;
          slvSdaOut = 0; // ACK
          if (addr7 == 0x48 && slvRw == 1) {
            // Sensor triggers 4 cycles of clock stretching before ACK!
            slvSclOut = 0;
            slvStretchLeft = 4;
          }
        } else {
          slvAddrMatch = 0;
          slvSdaOut = 1; // NACK
        }
      } else if (slvBit == 9) {
        slvSdaOut = 1;
        slvBit = 0;
        if (slvAddrMatch == 0) {
          slvState = 0;
        } else if (slvRw == 0) {
          slvState = 2;
          eepromGotWordAddr = false;
        } else {
          slvState = 3;
          slvShift = slavePrepareTxByte();
          slvSdaOut = (slvShift >> 7) & 1;
        }
      }
    } else if (slvState == 2) {
      if (slvBit == 8) {
        if (slvAddrMatch == 0x50) {
          if (!eepromGotWordAddr) {
            eepromWordPtr = slvShift;
            eepromGotWordAddr = true;
          } else {
            store<u8>(eepromPtr + <usize>eepromWordPtr, slvShift);
            eepromWordPtr = (eepromWordPtr + 1) & 0xFF;
          }
        } else if (slvAddrMatch == 0x48) {
          sensorVal = slvShift;
        }
        slvSdaOut = 0; // ACK
      } else if (slvBit == 9) {
        slvSdaOut = 1;
        slvBit = 0;
      }
    } else if (slvState == 3) {
      if (slvBit < 8) {
        slvSdaOut = (slvShift >> (7 - slvBit)) & 1;
      } else if (slvBit == 8) {
        slvSdaOut = 1; // Release SDA for master ACK/NACK
      } else if (slvBit == 9) {
        slvBit = 0;
        slvShift = slavePrepareTxByte();
        slvSdaOut = (slvShift >> 7) & 1;
      }
    }
  }
}

function stepMaster(m: i32): void {
  if (load<u8>(mActivePtr + <usize>m) == 0) return;

  const phase = load<u8>(mPhasePtr + <usize>m);

  // If slave is clock-stretching (SCL held low when master wants SCL=1), wait!
  if (load<u8>(mSclOutPtr + <usize>m) == 1 && busScl == 0) {
    return;
  }

  if (phase == 1) {
    // START A: pull SDA low while SCL is high
    store<u8>(mSclOutPtr + <usize>m, 1);
    store<u8>(mSdaOutPtr + <usize>m, 0);
    store<u8>(mPhasePtr + <usize>m, 2);
  } else if (phase == 2) {
    // START B: pull SCL low, prepare first bit
    store<u8>(mSclOutPtr + <usize>m, 0);
    const sh = load<u8>(mShiftPtr + <usize>m);
    store<u8>(mSdaOutPtr + <usize>m, (sh >> 7) & 1);
    store<u8>(mBitIdxPtr + <usize>m, 0);
    store<u8>(mPhasePtr + <usize>m, 3);
  } else if (phase == 3) {
    // TxBitLow -> drive SCL high
    store<u8>(mSclOutPtr + <usize>m, 1);
    store<u8>(mPhasePtr + <usize>m, 4);
  } else if (phase == 4) {
    // TxBitHigh -> check multi-master arbitration!
    if (load<u8>(mSdaOutPtr + <usize>m) == 1 && busSda == 0) {
      store<u8>(mArbLostPtr + <usize>m, 1);
      store<u8>(mActivePtr + <usize>m, 0);
      store<u8>(mDonePtr + <usize>m, 1);
      store<u8>(mSclOutPtr + <usize>m, 1);
      store<u8>(mSdaOutPtr + <usize>m, 1);
      i2cArbLossCount++;
      return;
    }
    store<u8>(mSclOutPtr + <usize>m, 0);
    const b = load<u8>(mBitIdxPtr + <usize>m) + 1;
    if (b < 8) {
      store<u8>(mBitIdxPtr + <usize>m, b);
      const sh = load<u8>(mShiftPtr + <usize>m);
      store<u8>(mSdaOutPtr + <usize>m, (sh >> (7 - b)) & 1);
      store<u8>(mPhasePtr + <usize>m, 3);
    } else {
      // Release SDA for slave ACK
      store<u8>(mSdaOutPtr + <usize>m, 1);
      store<u8>(mPhasePtr + <usize>m, 5);
    }
  } else if (phase == 5) {
    // AckLow -> raise SCL
    store<u8>(mSclOutPtr + <usize>m, 1);
    store<u8>(mPhasePtr + <usize>m, 6);
  } else if (phase == 6) {
    // AckHigh -> read ACK/NACK
    const nack = busSda != 0;
    store<u8>(mSclOutPtr + <usize>m, 0);
    if (nack) {
      store<u8>(mNackPtr + <usize>m, 1);
      i2cNackCount++;
      store<u8>(mSdaOutPtr + <usize>m, 0);
      store<u8>(mPhasePtr + <usize>m, 12); // Issue STOP
      return;
    }

    const inRep = load<u8>(mInRepReadPtr + <usize>m) != 0;
    const addrByte = inRep ? load<u8>(mRepAddrBytePtr + <usize>m) : load<u8>(mAddrBytePtr + <usize>m);
    const isRead = (addrByte & 1) != 0;

    if (!isRead) {
      const txIdx = load<u8>(mTxIdxPtr + <usize>m);
      const txLen = load<u8>(mTxLenPtr + <usize>m);
      if (txIdx < txLen) {
        const nextByte = getMasterTxByte(m, txIdx);
        store<u8>(mTxIdxPtr + <usize>m, txIdx + 1);
        store<u8>(mShiftPtr + <usize>m, nextByte);
        store<u8>(mSdaOutPtr + <usize>m, (nextByte >> 7) & 1);
        store<u8>(mBitIdxPtr + <usize>m, 0);
        store<u8>(mPhasePtr + <usize>m, 3);
      } else if (load<u8>(mRepAddrBytePtr + <usize>m) != 0 && !inRep) {
        // Repeated START for read phase!
        store<u8>(mInRepReadPtr + <usize>m, 1);
        store<u8>(mSdaOutPtr + <usize>m, 1);
        store<u8>(mPhasePtr + <usize>m, 11);
      } else {
        store<u8>(mSdaOutPtr + <usize>m, 0);
        store<u8>(mPhasePtr + <usize>m, 12);
      }
    } else {
      // Transition into receiving byte from slave
      const rxLen = load<u8>(mRxLenPtr + <usize>m);
      if (rxLen == 0) {
        store<u8>(mSdaOutPtr + <usize>m, 0);
        store<u8>(mPhasePtr + <usize>m, 12);
      } else {
        store<u8>(mSdaOutPtr + <usize>m, 1);
        store<u8>(mBitIdxPtr + <usize>m, 0);
        store<u8>(mShiftPtr + <usize>m, 0);
        store<u8>(mPhasePtr + <usize>m, 7);
      }
    }
  } else if (phase == 7) {
    // RxBitLow -> raise SCL
    store<u8>(mSclOutPtr + <usize>m, 1);
    store<u8>(mPhasePtr + <usize>m, 8);
  } else if (phase == 8) {
    // RxBitHigh -> sample busSda
    const sh = (load<u8>(mShiftPtr + <usize>m) << 1) | busSda;
    store<u8>(mShiftPtr + <usize>m, sh);
    store<u8>(mSclOutPtr + <usize>m, 0);
    const b = load<u8>(mBitIdxPtr + <usize>m) + 1;
    if (b < 8) {
      store<u8>(mBitIdxPtr + <usize>m, b);
      store<u8>(mPhasePtr + <usize>m, 7);
    } else {
      const rxIdx = load<u8>(mRxIdxPtr + <usize>m);
      const rxLen = load<u8>(mRxLenPtr + <usize>m);
      putMasterRxByte(m, rxIdx, sh);
      store<u8>(mRxIdxPtr + <usize>m, rxIdx + 1);
      // ACK if more bytes needed, NACK (1) on last byte
      store<u8>(mSdaOutPtr + <usize>m, (rxIdx + 1 < rxLen) ? 0 : 1);
      store<u8>(mPhasePtr + <usize>m, 9);
    }
  } else if (phase == 9) {
    store<u8>(mSclOutPtr + <usize>m, 1);
    store<u8>(mPhasePtr + <usize>m, 10);
  } else if (phase == 10) {
    store<u8>(mSclOutPtr + <usize>m, 0);
    const rxIdx = load<u8>(mRxIdxPtr + <usize>m);
    const rxLen = load<u8>(mRxLenPtr + <usize>m);
    if (rxIdx < rxLen) {
      store<u8>(mSdaOutPtr + <usize>m, 1);
      store<u8>(mBitIdxPtr + <usize>m, 0);
      store<u8>(mShiftPtr + <usize>m, 0);
      store<u8>(mPhasePtr + <usize>m, 7);
    } else {
      store<u8>(mSdaOutPtr + <usize>m, 0);
      store<u8>(mPhasePtr + <usize>m, 12);
    }
  } else if (phase == 11) {
    // RepStartPrep: raise SCL while SDA=1, then jump to StartA
    store<u8>(mSclOutPtr + <usize>m, 1);
    store<u8>(mShiftPtr + <usize>m, load<u8>(mRepAddrBytePtr + <usize>m));
    store<u8>(mPhasePtr + <usize>m, 1);
  } else if (phase == 12) {
    // StopA: raise SCL while SDA=0
    store<u8>(mSclOutPtr + <usize>m, 1);
    store<u8>(mPhasePtr + <usize>m, 13);
  } else if (phase == 13) {
    // StopB: release SDA -> 1 while SCL=1
    store<u8>(mSdaOutPtr + <usize>m, 1);
    store<u8>(mActivePtr + <usize>m, 0);
    store<u8>(mDonePtr + <usize>m, 1);
    store<u8>(mPhasePtr + <usize>m, 0);
  }
}

export function stepI2cBus(): void {
  stepMaster(0);
  stepMaster(1);

  prevBusScl = busScl;
  prevBusSda = busSda;
  busScl =
    load<u8>(mSclOutPtr + 0) &
    load<u8>(mSclOutPtr + 1) &
    slvSclOut;
  busSda =
    load<u8>(mSdaOutPtr + 0) &
    load<u8>(mSdaOutPtr + 1) &
    slvSdaOut;

  stepSlaveEdges();
  // Re-evaluate wired-AND after slave responds to edge
  busScl =
    load<u8>(mSclOutPtr + 0) &
    load<u8>(mSclOutPtr + 1) &
    slvSclOut;
  busSda =
    load<u8>(mSdaOutPtr + 0) &
    load<u8>(mSdaOutPtr + 1) &
    slvSdaOut;
}

export function readEepromByte(addr: i32): u8 {
  return load<u8>(eepromPtr + <usize>(addr & 0xFF));
}
