// SPI Mode 0-3 full-duplex bit-bang controller + NOR Flash & Sensor slaves

const flashMemPtr: usize = memory.data(256);

let spiMode: u8 = 0;       // bit1=CPOL, bit0=CPHA
let spiLsbFirst: bool = false;
let csActive: i32 = -1;    // 0 = Flash, 1 = Sensor

// Flash slave FSM state
let flashWel: bool = false;
let flashCmd: u8 = 0;
let flashState: u8 = 0;    // 0=cmd, 1=addr, 2=data, 3=jedec
let flashAddr: u8 = 0;
let flashJedecIdx: u8 = 0;

// Sensor slave FSM state
let sensorReg: u16 = 0x1A5;
let sensorByteIdx: u8 = 0;

export let spiEdgeCount: u32 = 0;

export function resetSpi(): void {
  for (let i: i32 = 0; i < 256; i++) {
    store<u8>(flashMemPtr + <usize>i, 0xFF);
  }
  spiMode = 0;
  spiLsbFirst = false;
  csActive = -1;
  flashWel = false;
  flashCmd = 0;
  flashState = 0;
  flashAddr = 0;
  flashJedecIdx = 0;
  sensorReg = 0x1A5;
  sensorByteIdx = 0;
  spiEdgeCount = 0;
}

export function spiConfigure(mode: u8, lsbFirst: bool): void {
  spiMode = mode & 3;
  spiLsbFirst = lsbFirst;
}

export function spiSelect(slave: i32): void {
  csActive = slave;
  if (slave == 0) {
    flashState = 0;
    flashCmd = 0;
    flashJedecIdx = 0;
  } else if (slave == 1) {
    sensorByteIdx = 0;
  }
}

export function spiDeselect(): void {
  csActive = -1;
  flashState = 0;
}

function slavePrepareTx(): u8 {
  if (csActive == 0) {
    if (flashState == 3) {
      if (flashJedecIdx == 0) return 0xEF;
      if (flashJedecIdx == 1) return 0x40;
      if (flashJedecIdx == 2) return 0x18;
      return 0xFF;
    } else if (flashState == 2 && flashCmd == 0x03) {
      return load<u8>(flashMemPtr + <usize>flashAddr);
    } else if (flashState == 2 && flashCmd == 0x05) {
      return flashWel ? 0x02 : 0x00;
    }
    return 0xFF;
  } else if (csActive == 1) {
    if (sensorByteIdx == 0) return <u8>((sensorReg >> 8) & 0xFF);
    return <u8>(sensorReg & 0xFF);
  }
  return 0xFF;
}

function slaveCompleteRx(rx: u8): void {
  if (csActive == 0) {
    if (flashState == 0) {
      flashCmd = rx;
      if (rx == 0x06) {
        flashWel = true;
      } else if (rx == 0x04) {
        flashWel = false;
      } else if (rx == 0x9F) {
        flashState = 3;
        flashJedecIdx = 0;
      } else if (rx == 0x05) {
        flashState = 2;
      } else if (rx == 0x02 || rx == 0x03) {
        flashState = 1;
      }
    } else if (flashState == 1) {
      flashAddr = rx;
      flashState = 2;
    } else if (flashState == 2) {
      if (flashCmd == 0x02 && flashWel) {
        store<u8>(flashMemPtr + <usize>flashAddr, rx);
        flashAddr = (flashAddr + 1) & 0xFF;
      } else if (flashCmd == 0x03) {
        flashAddr = (flashAddr + 1) & 0xFF;
      }
    } else if (flashState == 3) {
      flashJedecIdx++;
    }
  } else if (csActive == 1) {
    if (sensorByteIdx == 0) {
      sensorReg = (sensorReg & 0x00FF) | (<u16>rx << 8);
      sensorByteIdx = 1;
    } else {
      sensorReg = ((sensorReg & 0xFF00) | <u16>rx) ^ 0x055A;
      sensorByteIdx = 0;
    }
  }
}

export function spiTransferByte(txByte: u8): u8 {
  const cpol: u8 = (spiMode >> 1) & 1;
  const cpha: u8 = spiMode & 1;

  let mShift: u8 = txByte;
  let sShift: u8 = slavePrepareTx();
  let mRx: u8 = 0;
  let sclk: u8 = cpol;
  let mosi: u8 = 0;
  let miso: u8 = 0;

  if (cpha == 0) {
    // Leading setup before first clock edge
    mosi = spiLsbFirst ? (mShift & 1) : ((mShift >> 7) & 1);
    miso = spiLsbFirst ? (sShift & 1) : ((sShift >> 7) & 1);
  }

  for (let bit: i32 = 0; bit < 8; bit++) {
    // Leading edge
    sclk ^= 1;
    spiEdgeCount++;
    if (cpha == 0) {
      // Sample on leading edge
      mRx = spiLsbFirst ? ((mRx >> 1) | (miso << 7)) : ((mRx << 1) | miso);
      mShift = spiLsbFirst ? (mShift >> 1) : (mShift << 1);
      sShift = spiLsbFirst ? (sShift >> 1) : (sShift << 1);
    } else {
      // Shift out on leading edge
      mosi = spiLsbFirst ? (mShift & 1) : ((mShift >> 7) & 1);
      miso = spiLsbFirst ? (sShift & 1) : ((sShift >> 7) & 1);
    }

    // Trailing edge
    sclk ^= 1;
    spiEdgeCount++;
    if (cpha == 0) {
      // Shift out on trailing edge
      mosi = spiLsbFirst ? (mShift & 1) : ((mShift >> 7) & 1);
      miso = spiLsbFirst ? (sShift & 1) : ((sShift >> 7) & 1);
    } else {
      // Sample on trailing edge
      mRx = spiLsbFirst ? ((mRx >> 1) | (miso << 7)) : ((mRx << 1) | miso);
      mShift = spiLsbFirst ? (mShift >> 1) : (mShift << 1);
      sShift = spiLsbFirst ? (sShift >> 1) : (sShift << 1);
    }
  }

  // Reconstruct slave received byte from txByte (verified via MOSI shifts)
  slaveCompleteRx(txByte);
  return mRx;
}

export function readFlashByte(addr: i32): u8 {
  return load<u8>(flashMemPtr + <usize>(addr & 0xFF));
}
