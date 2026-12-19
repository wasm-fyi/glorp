import { copyBytes, hashBytes, simdBytesEqual } from "./prefix_int";

export const DYN_RING_CAP: i32 = 128; // power of 2
export const DYN_RING_MASK: i32 = DYN_RING_CAP - 1;
export const DYN_HASH_CAP: i32 = 256;
export const DYN_HASH_MASK: i32 = DYN_HASH_CAP - 1;
export const DYN_STR_CAP: i32 = 8192;

// Entry layout (32 bytes):
//  0: absIndex (i32)
//  4: nameOff (i32)
//  8: nameLen (i32)
// 12: valOff (i32)
// 16: valLen (i32)
// 20: nameHash (u32)
// 24: pairHash (u32)
// 28: refCount (i32)
const ENTRY_SIZE: i32 = 32;
export const DYN_MEM_SIZE: i32 = DYN_RING_CAP * ENTRY_SIZE + DYN_STR_CAP + DYN_HASH_CAP * 8;

export class DynamicTable {
  entries: usize;
  strArena: usize;
  pairHashTab: usize; // stores absIndex + 1 (0 = empty)
  nameHashTab: usize; // stores absIndex + 1 (0 = empty)

  maxCapacity: i32 = 4096;
  capacity: i32 = 4096;
  usedBytes: i32 = 0;
  insertCount: i32 = 0;
  droppedCount: i32 = 0;
  knownReceivedCount: i32 = 0;
  strHead: i32 = 0;

  constructor(baseMem: usize) {
    this.entries = baseMem;
    this.strArena = baseMem + <usize>(DYN_RING_CAP * ENTRY_SIZE);
    this.pairHashTab = this.strArena + <usize>DYN_STR_CAP;
    this.nameHashTab = this.pairHashTab + <usize>(DYN_HASH_CAP * 4);
    this.reset(4096);
  }

  static memSize(): i32 {
    return DYN_RING_CAP * ENTRY_SIZE + DYN_STR_CAP + DYN_HASH_CAP * 8;
  }

  reset(cap: i32): void {
    this.maxCapacity = cap;
    this.capacity = cap;
    this.usedBytes = 0;
    this.insertCount = 0;
    this.droppedCount = 0;
    this.knownReceivedCount = 0;
    this.strHead = 0;
    memory.fill(this.pairHashTab, 0, <usize>(DYN_HASH_CAP * 8));
  }

  @inline
  private entryPtr(absIdx: i32): usize {
    return this.entries + <usize>((absIdx & DYN_RING_MASK) * ENTRY_SIZE);
  }

  @inline
  entryNamePtr(absIdx: i32): usize {
    return this.strArena + <usize>load<i32>(this.entryPtr(absIdx) + 4);
  }

  @inline
  entryNameLen(absIdx: i32): i32 {
    return load<i32>(this.entryPtr(absIdx) + 8);
  }

  @inline
  entryValPtr(absIdx: i32): usize {
    return this.strArena + <usize>load<i32>(this.entryPtr(absIdx) + 12);
  }

  @inline
  entryValLen(absIdx: i32): i32 {
    return load<i32>(this.entryPtr(absIdx) + 16);
  }

  @inline
  entrySize(absIdx: i32): i32 {
    return this.entryNameLen(absIdx) + this.entryValLen(absIdx) + 32;
  }

  @inline
  isLive(absIdx: i32): bool {
    return absIdx >= this.droppedCount && absIdx < this.insertCount;
  }

  private evictOne(): bool {
    if (this.droppedCount >= this.insertCount) return false;
    const victim = this.droppedCount;
    const sz = this.entrySize(victim);
    this.usedBytes -= sz;
    this.droppedCount++;
    return true;
  }

  setCapacity(newCap: i32): bool {
    if (newCap > this.maxCapacity) return false;
    this.capacity = newCap;
    while (this.usedBytes > this.capacity) {
      if (!this.evictOne()) break;
    }
    return true;
  }

  canInsert(nameLen: i32, valLen: i32, protectUnacked: bool, minProtectedAbs: i32 = 0x7FFFFFFF): bool {
    const entrySz = nameLen + valLen + 32;
    if (entrySz > this.capacity) return false;
    if (this.insertCount - this.droppedCount >= DYN_RING_CAP) {
      if (protectUnacked && this.droppedCount >= this.knownReceivedCount) return false;
      if (this.droppedCount >= minProtectedAbs) return false;
    }
    let simUsed = this.usedBytes;
    let simDrop = this.droppedCount;
    while (simUsed + entrySz > this.capacity && simDrop < this.insertCount) {
      if (protectUnacked && simDrop >= this.knownReceivedCount) return false;
      if (simDrop >= minProtectedAbs) return false;
      simUsed -= this.entrySize(simDrop);
      simDrop++;
    }
    return simUsed + entrySz <= this.capacity;
  }

  insert(namePtr: usize, nameLen: i32, valPtr: usize, valLen: i32): i32 {
    const entrySz = nameLen + valLen + 32;
    if (entrySz > this.capacity) return -1;

    while (
      this.usedBytes + entrySz > this.capacity ||
      this.insertCount - this.droppedCount >= DYN_RING_CAP
    ) {
      if (!this.evictOne()) return -1;
    }

    const totalStr = nameLen + valLen;
    if (this.strHead + totalStr > DYN_STR_CAP) {
      this.strHead = 0;
    }
    const nOff = this.strHead;
    copyBytes(this.strArena + <usize>nOff, namePtr, nameLen);
    const vOff = nOff + nameLen;
    copyBytes(this.strArena + <usize>vOff, valPtr, valLen);
    this.strHead += totalStr;

    const absIdx = this.insertCount;
    const ep = this.entryPtr(absIdx);
    const nh = hashBytes(this.strArena + <usize>nOff, nameLen);
    const vh = hashBytes(this.strArena + <usize>vOff, valLen);
    const ph = nh * 2654435761 ^ vh;

    store<i32>(ep + 0, absIdx);
    store<i32>(ep + 4, nOff);
    store<i32>(ep + 8, nameLen);
    store<i32>(ep + 12, vOff);
    store<i32>(ep + 16, valLen);
    store<u32>(ep + 20, nh);
    store<u32>(ep + 24, ph);
    store<i32>(ep + 28, 0);

    // Dual index update (linear probe, overwrite stale/evicted slots)
    let slot = <i32>(ph & <u32>DYN_HASH_MASK);
    for (let step: i32 = 0; step < 16; step++) {
      const cur = load<i32>(this.pairHashTab + <usize>(slot << 2)) - 1;
      if (cur < this.droppedCount || (cur >= this.droppedCount && load<u32>(this.entryPtr(cur) + 24) == ph)) {
        store<i32>(this.pairHashTab + <usize>(slot << 2), absIdx + 1);
        break;
      }
      slot = (slot + 1) & DYN_HASH_MASK;
    }

    let nslot = <i32>(nh & <u32>DYN_HASH_MASK);
    for (let step: i32 = 0; step < 16; step++) {
      const cur = load<i32>(this.nameHashTab + <usize>(nslot << 2)) - 1;
      if (cur < this.droppedCount || (cur >= this.droppedCount && load<u32>(this.entryPtr(cur) + 20) == nh)) {
        store<i32>(this.nameHashTab + <usize>(nslot << 2), absIdx + 1);
        break;
      }
      nslot = (nslot + 1) & DYN_HASH_MASK;
    }

    this.insertCount++;
    this.usedBytes += entrySz;
    return absIdx;
  }

  // Returns packed i32: (1 << 24) | absIdx on exact match; absIdx on name-only match; -1 on miss
  lookup(namePtr: usize, nameLen: i32, valPtr: usize, valLen: i32): i32 {
    const nh = hashBytes(namePtr, nameLen);
    const vh = hashBytes(valPtr, valLen);
    const ph = nh * 2654435761 ^ vh;

    let slot = <i32>(ph & <u32>DYN_HASH_MASK);
    for (let step: i32 = 0; step < 16; step++) {
      const cand = load<i32>(this.pairHashTab + <usize>(slot << 2)) - 1;
      if (cand < 0) break;
      if (this.isLive(cand)) {
        const ep = this.entryPtr(cand);
        if (
          load<u32>(ep + 24) == ph &&
          this.entryNameLen(cand) == nameLen &&
          this.entryValLen(cand) == valLen &&
          simdBytesEqual(this.entryNamePtr(cand), namePtr, nameLen) &&
          simdBytesEqual(this.entryValPtr(cand), valPtr, valLen)
        ) {
          return (1 << 24) | cand;
        }
      }
      slot = (slot + 1) & DYN_HASH_MASK;
    }

    let nslot = <i32>(nh & <u32>DYN_HASH_MASK);
    for (let step: i32 = 0; step < 16; step++) {
      const cand = load<i32>(this.nameHashTab + <usize>(nslot << 2)) - 1;
      if (cand < 0) break;
      if (this.isLive(cand)) {
        const ep = this.entryPtr(cand);
        if (
          load<u32>(ep + 20) == nh &&
          this.entryNameLen(cand) == nameLen &&
          simdBytesEqual(this.entryNamePtr(cand), namePtr, nameLen)
        ) {
          return cand;
        }
      }
      nslot = (nslot + 1) & DYN_HASH_MASK;
    }
    return -1;
  }
}
