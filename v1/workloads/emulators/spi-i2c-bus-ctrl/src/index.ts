import {
  getMasterRxByte,
  i2cArbLossCount,
  i2cNackCount,
  i2cStartCount,
  i2cStopCount,
  i2cStretchCycles,
  isMasterArbLost,
  isMasterDone,
  isMasterNack,
  readEepromByte,
  resetI2c,
  setMasterTxByte,
  startI2cMaster,
  stepI2cBus
} from "./i2c";
import {
  readFlashByte,
  resetSpi,
  spiConfigure,
  spiDeselect,
  spiEdgeCount,
  spiSelect,
  spiTransferByte
} from "./spi";

@inline
function fnv64(h: u64, v: u64): u64 {
  return (h ^ v) * 1099511628211;
}

function runI2cUntilDone(maxTicks: i32): void {
  for (let t: i32 = 0; t < maxTicks; t++) {
    stepI2cBus();
    if (isMasterDone(0) && isMasterDone(1)) break;
  }
}

export function benchmark(): u64 {
  let h: u64 = 14695981039346656037;

  // --- Phase 1: SPI Modes 0-3 against Flash & Sensor ---
  resetSpi();
  for (let mode: u8 = 0; mode < 4; mode++) {
    spiConfigure(mode, (mode & 1) != 0 && mode == 3);
    // JEDEC ID check (0x9F)
    spiSelect(0);
    spiTransferByte(0x9F);
    const id0 = spiTransferByte(0x00);
    const id1 = spiTransferByte(0x00);
    const id2 = spiTransferByte(0x00);
    spiDeselect();
    if (id0 != 0xEF || id1 != 0x40 || id2 != 0x18) unreachable();
    h = fnv64(h, (<u64>id0 << 16) | (<u64>id1 << 8) | <u64>id2);

    // Write Enable + Page Program 8 bytes at page base mode*16
    const baseAddr: u8 = mode * 16;
    spiSelect(0);
    spiTransferByte(0x06);
    spiDeselect();

    spiSelect(0);
    spiTransferByte(0x02);
    spiTransferByte(baseAddr);
    for (let i: i32 = 0; i < 8; i++) {
      spiTransferByte(<u8>(0x30 + mode * 17 + i * 5));
    }
    spiDeselect();

    // Readback & verify
    spiSelect(0);
    spiTransferByte(0x03);
    spiTransferByte(baseAddr);
    for (let i: i32 = 0; i < 8; i++) {
      const got = spiTransferByte(0x00);
      const want: u8 = <u8>(0x30 + mode * 17 + i * 5);
      if (got != want) unreachable();
      h = fnv64(h, <u64>got);
    }
    spiDeselect();

    // Sensor full-duplex exchange (slave 1)
    spiSelect(1);
    const s0 = spiTransferByte(<u8>(0xA0 + mode));
    const s1 = spiTransferByte(<u8>(0x55 ^ mode));
    spiDeselect();
    h = fnv64(h, (<u64>s0 << 8) | <u64>s1);
  }

  for (let i: i32 = 0; i < 64; i++) {
    h = fnv64(h, <u64>readFlashByte(i));
  }
  h = fnv64(h, <u64>spiEdgeCount);

  // --- Phase 2: I2C EEPROM Write + Repeated-START Read, Clock Stretching, NACK, Multi-Master Arbitration ---
  resetI2c();

  // 1. Write 8 bytes to EEPROM (0x50) starting at word addr 0x10
  setMasterTxByte(0, 0, 0x10);
  for (let i: i32 = 0; i < 8; i++) {
    setMasterTxByte(0, 1 + i, <u8>(0x71 + i * 11));
  }
  startI2cMaster(0, 0x50, false, 9, 0, false);
  runI2cUntilDone(1000);
  if (!isMasterDone(0) || isMasterNack(0)) unreachable();

  // 2. Random Repeated-START Read of 8 bytes from EEPROM at 0x10
  setMasterTxByte(0, 0, 0x10);
  startI2cMaster(0, 0x50, false, 1, 8, true);
  runI2cUntilDone(1000);
  if (!isMasterDone(0) || isMasterNack(0)) unreachable();
  for (let i: i32 = 0; i < 8; i++) {
    const got = getMasterRxByte(0, i);
    const want: u8 = <u8>(0x71 + i * 11);
    if (got != want) unreachable();
    h = fnv64(h, <u64>got);
  }

  // 3. Sensor (0x48) Read exercising slave clock stretching
  startI2cMaster(0, 0x48, true, 0, 3, false);
  runI2cUntilDone(1000);
  if (!isMasterDone(0) || isMasterNack(0) || i2cStretchCycles == 0) unreachable();
  for (let i: i32 = 0; i < 3; i++) {
    h = fnv64(h, <u64>getMasterRxByte(0, i));
  }

  // 4. Unaddressed slave (0x62) NACK check
  setMasterTxByte(0, 0, 0xAA);
  startI2cMaster(0, 0x62, false, 1, 0, false);
  runI2cUntilDone(1000);
  if (!isMasterDone(0) || !isMasterNack(0)) unreachable();

  // 5. Simultaneous 2-Master Arbitration:
  // Master 0 addresses 0x48 (0b1001000) vs Master 1 addresses 0x50 (0b1010000).
  // Bit 2 of 7-bit addr: 0x48 has 0, 0x50 has 1 -> Master 1 MUST lose arbitration!
  setMasterTxByte(0, 0, 0x99);
  setMasterTxByte(1, 0, 0x20);
  setMasterTxByte(1, 1, 0xEE);
  startI2cMaster(0, 0x48, false, 1, 0, false);
  startI2cMaster(1, 0x50, false, 2, 0, false);
  runI2cUntilDone(1500);
  if (!isMasterDone(0) || !isMasterDone(1)) unreachable();
  if (isMasterArbLost(0) || !isMasterArbLost(1)) unreachable();

  // Now Master 1 retries cleanly and writes 0xEE at EEPROM 0x20
  setMasterTxByte(1, 0, 0x20);
  setMasterTxByte(1, 1, 0xEE);
  startI2cMaster(1, 0x50, false, 2, 0, false);
  runI2cUntilDone(1000);
  if (readEepromByte(0x20) != 0xEE) unreachable();

  for (let i: i32 = 0x10; i <= 0x20; i++) {
    h = fnv64(h, <u64>readEepromByte(i));
  }
  h = fnv64(h, <u64>i2cArbLossCount);
  h = fnv64(h, <u64>i2cStretchCycles);
  h = fnv64(h, <u64>i2cNackCount);
  h = fnv64(h, <u64>i2cStartCount);
  h = fnv64(h, <u64>i2cStopCount);
  return h;
}
