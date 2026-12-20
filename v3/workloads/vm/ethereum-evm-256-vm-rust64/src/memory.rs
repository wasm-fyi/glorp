extern crate alloc;

use alloc::vec::Vec;
use crate::gas::memory_gas_cost;
use crate::u256::U256;

pub struct EvmMemory {
    data: Vec<u8>,
    last_gas_cost: u64,
}

impl EvmMemory {
    pub fn new() -> Self {
        Self {
            data: Vec::new(),
            last_gas_cost: 0,
        }
    }

    pub fn size_bytes(&self) -> usize {
        self.data.len()
    }

    /// Expands memory to cover [offset .. offset + size) rounded up to 32-byte words.
    /// Returns incremental gas cost.
    pub fn ensure_range(&mut self, offset: usize, size: usize) -> Result<u64, ()> {
        if size == 0 {
            return Ok(0);
        }
        let end = offset.checked_add(size).ok_or(())?;
        if end > 256 * 1024 {
            return Err(());
        }
        let words = ((end + 31) / 32) as u64;
        let new_bytes = (words as usize) * 32;
        if new_bytes > self.data.len() {
            self.data.resize(new_bytes, 0);
            let new_cost = memory_gas_cost(words);
            let delta = new_cost.saturating_sub(self.last_gas_cost);
            self.last_gas_cost = new_cost;
            Ok(delta)
        } else {
            Ok(0)
        }
    }

    pub fn load32(&mut self, offset: usize) -> Result<(U256, u64), ()> {
        let gas = self.ensure_range(offset, 32)?;
        let mut buf = [0u8; 32];
        buf.copy_from_slice(&self.data[offset..offset + 32]);
        Ok((U256::from_be_bytes(&buf), gas))
    }

    pub fn store32(&mut self, offset: usize, val: &U256) -> Result<u64, ()> {
        let gas = self.ensure_range(offset, 32)?;
        let bytes = val.to_be_bytes();
        self.data[offset..offset + 32].copy_from_slice(&bytes);
        Ok(gas)
    }

    pub fn store8(&mut self, offset: usize, byte: u8) -> Result<u64, ()> {
        let gas = self.ensure_range(offset, 1)?;
        self.data[offset] = byte;
        Ok(gas)
    }

    pub fn write_slice(&mut self, offset: usize, src: &[u8]) -> Result<u64, ()> {
        if src.is_empty() {
            return Ok(0);
        }
        let gas = self.ensure_range(offset, src.len())?;
        self.data[offset..offset + src.len()].copy_from_slice(src);
        Ok(gas)
    }

    pub fn write_padded_copy(&mut self, dst_off: usize, src: &[u8], src_off: usize, size: usize) -> Result<u64, ()> {
        if size == 0 {
            return Ok(0);
        }
        let gas = self.ensure_range(dst_off, size)?;
        if src_off >= src.len() {
            self.data[dst_off..dst_off + size].fill(0);
        } else {
            let avail = (src.len() - src_off).min(size);
            self.data[dst_off..dst_off + avail].copy_from_slice(&src[src_off..src_off + avail]);
            if avail < size {
                self.data[dst_off + avail..dst_off + size].fill(0);
            }
        }
        Ok(gas)
    }

    /// EIP-5656 Cancun MCOPY: overlapping copy inside EVM memory via bulk-memory copy_within
    pub fn mcopy(&mut self, dst: usize, src: usize, size: usize) -> Result<u64, ()> {
        if size == 0 {
            return Ok(0);
        }
        let max_end = dst.max(src).checked_add(size).ok_or(())?;
        let gas = self.ensure_range(0, max_end)?;
        self.data.copy_within(src..src + size, dst);
        Ok(gas)
    }

    pub fn read_slice(&mut self, offset: usize, size: usize) -> Result<(&[u8], u64), ()> {
        if size == 0 {
            return Ok((&[], 0));
        }
        let gas = self.ensure_range(offset, size)?;
        Ok((&self.data[offset..offset + size], gas))
    }
}
