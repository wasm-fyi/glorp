use crate::descriptor::{
    AddrStep, ChannelState, CtrlFlags, DmaDescriptor, DESC_STATUS_ACTIVE, DESC_STATUS_DONE,
};
use crc32fast::Hasher;

pub const NUM_CHANNELS: usize = 8;
pub const MAX_DESCS: usize = 64;
pub const SRAM_SIZE: usize = 65536;
pub const PERIPH_FIFO_SIZE: usize = 256;

pub struct DmaEngine {
    pub sram: [u8; SRAM_SIZE],
    pub periph_rx_fifo: [u8; PERIPH_FIFO_SIZE],
    pub periph_tx_fifo: [u8; PERIPH_FIFO_SIZE],
    pub rx_head: usize,
    pub tx_head: usize,
    pub descs: [DmaDescriptor; MAX_DESCS],
    pub channels: [ChannelState; NUM_CHANNELS],
    pub rr_cursor: usize,
    pub bus_cycles: u64,
    pub grant_trace_hash: u64,
}

impl DmaEngine {
    pub fn new() -> Self {
        Self {
            sram: [0u8; SRAM_SIZE],
            periph_rx_fifo: [0u8; PERIPH_FIFO_SIZE],
            periph_tx_fifo: [0u8; PERIPH_FIFO_SIZE],
            rx_head: 0,
            tx_head: 0,
            descs: [DmaDescriptor::empty(); MAX_DESCS],
            channels: [
                ChannelState::new(),
                ChannelState::new(),
                ChannelState::new(),
                ChannelState::new(),
                ChannelState::new(),
                ChannelState::new(),
                ChannelState::new(),
                ChannelState::new(),
            ],
            rr_cursor: 0,
            bus_cycles: 0,
            grant_trace_hash: 14695981039346656037u64,
        }
    }

    pub fn reset(&mut self) {
        let mut i = 0;
        while i < SRAM_SIZE {
            self.sram[i] = ((i * 73 + (i >> 5) * 19 + 0x5A) & 0xFF) as u8;
            i += 1;
        }
        let mut p = 0;
        while p < PERIPH_FIFO_SIZE {
            self.periph_rx_fifo[p] = ((p * 29 + 0xA7) & 0xFF) as u8;
            self.periph_tx_fifo[p] = 0;
            p += 1;
        }
        self.rx_head = 0;
        self.tx_head = 0;
        let mut d = 0;
        while d < MAX_DESCS {
            self.descs[d] = DmaDescriptor::empty();
            d += 1;
        }
        let mut c = 0;
        while c < NUM_CHANNELS {
            self.channels[c].reset();
            c += 1;
        }
        self.rr_cursor = 0;
        self.bus_cycles = 0;
        self.grant_trace_hash = 14695981039346656037u64;
    }

    pub fn start_channel(&mut self, ch_idx: usize, start_desc: u16, max_descs: u32) {
        let ch = &mut self.channels[ch_idx & 7];
        let d_idx = (start_desc as usize) & (MAX_DESCS - 1);
        let desc = &mut self.descs[d_idx];
        if !desc.flags.contains(CtrlFlags::ENABLE) || desc.length == 0 {
            return;
        }
        desc.status = DESC_STATUS_ACTIVE;
        ch.active = true;
        ch.cur_desc_idx = d_idx as u16;
        ch.cur_src = desc.src_addr;
        ch.cur_dst = desc.dst_addr;
        ch.remaining = desc.length;
        ch.row_progress = 0;
        ch.max_descs = max_descs;
        ch.hasher = Hasher::new();
    }

    #[inline(always)]
    fn read_bus_byte(&mut self, addr: u32, is_periph: bool) -> u8 {
        if is_periph {
            let b = self.periph_rx_fifo[self.rx_head & (PERIPH_FIFO_SIZE - 1)];
            self.rx_head = (self.rx_head + 1) & (PERIPH_FIFO_SIZE - 1);
            b
        } else {
            self.sram[(addr as usize) & (SRAM_SIZE - 1)]
        }
    }

    #[inline(always)]
    fn write_bus_byte(&mut self, addr: u32, val: u8, is_periph: bool) {
        if is_periph {
            let idx = self.tx_head & (PERIPH_FIFO_SIZE - 1);
            self.periph_tx_fifo[idx] = val ^ ((addr & 0xFF) as u8);
            self.tx_head = (self.tx_head + 1) & (PERIPH_FIFO_SIZE - 1);
        } else {
            self.sram[(addr as usize) & (SRAM_SIZE - 1)] = val;
        }
    }

    #[inline(always)]
    fn step_addr(addr: u32, step: AddrStep, row_prog: u16, row_bytes: u16, jump: u16) -> u32 {
        match step {
            AddrStep::Fixed => addr,
            AddrStep::Increment => addr.wrapping_add(1),
            AddrStep::Decrement => addr.wrapping_sub(1),
            AddrStep::Stride => {
                if row_bytes > 0 && row_prog + 1 >= row_bytes {
                    addr.wrapping_add(1).wrapping_add(jump as u32)
                } else {
                    addr.wrapping_add(1)
                }
            }
        }
    }

    pub fn any_active(&self) -> bool {
        let mut i = 0;
        while i < NUM_CHANNELS {
            if self.channels[i].active {
                return true;
            }
            i += 1;
        }
        false
    }

    /// Executes one round-robin bus arbitration grant.
    /// Returns true if a channel was granted the bus, false if all channels idle.
    pub fn step_arbiter(&mut self) -> bool {
        let mut chosen: Option<usize> = None;
        let mut offset = 0;
        while offset < NUM_CHANNELS {
            let cand = (self.rr_cursor + offset) & (NUM_CHANNELS - 1);
            if self.channels[cand].active {
                chosen = Some(cand);
                self.rr_cursor = (cand + 1) & (NUM_CHANNELS - 1);
                break;
            }
            offset += 1;
        }

        let ch_idx = match chosen {
            Some(c) => c,
            None => return false,
        };

        let d_idx = (self.channels[ch_idx].cur_desc_idx as usize) & (MAX_DESCS - 1);
        let desc_copy = self.descs[d_idx];
        let burst = if desc_copy.burst_size == 0 {
            1u32
        } else {
            desc_copy.burst_size as u32
        };
        let to_xfer = if self.channels[ch_idx].remaining < burst {
            self.channels[ch_idx].remaining
        } else {
            burst
        };

        let src_periph = desc_copy.flags.contains(CtrlFlags::SRC_PERIPH);
        let dst_periph = desc_copy.flags.contains(CtrlFlags::DST_PERIPH);
        let do_crc = desc_copy.flags.contains(CtrlFlags::CRC_CHECK);

        let mut burst_buf = [0u8; 64];
        let mut cur_src = self.channels[ch_idx].cur_src;
        let mut cur_dst = self.channels[ch_idx].cur_dst;
        let mut row_prog = self.channels[ch_idx].row_progress;

        let mut transferred = 0u32;
        while transferred < to_xfer {
            let chunk = {
                let left = to_xfer - transferred;
                if left > 64 { 64 } else { left }
            };
            let mut k = 0usize;
            while k < chunk as usize {
                let byte = self.read_bus_byte(cur_src, src_periph);
                burst_buf[k] = byte;
                self.write_bus_byte(cur_dst, byte, dst_periph);

                cur_src = Self::step_addr(
                    cur_src,
                    desc_copy.src_step,
                    row_prog,
                    desc_copy.stride_row_bytes,
                    desc_copy.stride_jump,
                );
                cur_dst = Self::step_addr(
                    cur_dst,
                    desc_copy.dst_step,
                    row_prog,
                    desc_copy.stride_row_bytes,
                    desc_copy.stride_jump,
                );

                if desc_copy.stride_row_bytes > 0 {
                    row_prog += 1;
                    if row_prog >= desc_copy.stride_row_bytes {
                        row_prog = 0;
                    }
                }
                k += 1;
            }
            if do_crc {
                self.channels[ch_idx].hasher.update(&burst_buf[..chunk as usize]);
            }
            transferred += chunk;
        }

        self.bus_cycles += to_xfer as u64 + 1;
        self.grant_trace_hash ^= ((ch_idx as u64) << 16) ^ ((to_xfer as u64) << 8) ^ (d_idx as u64);
        self.grant_trace_hash = self.grant_trace_hash.wrapping_mul(1099511628211u64);

        let ch = &mut self.channels[ch_idx];
        ch.cur_src = cur_src;
        ch.cur_dst = cur_dst;
        ch.row_progress = row_prog;
        ch.remaining -= to_xfer;
        ch.bytes_moved += to_xfer;
        ch.burst_grants += 1;

        if ch.remaining == 0 {
            if do_crc {
                let finalized = ch.hasher.clone().finalize();
                self.descs[d_idx].crc_out = finalized;
                ch.last_crc = finalized;
            }
            self.descs[d_idx].status = DESC_STATUS_DONE;
            ch.descs_completed += 1;

            if desc_copy.flags.contains(CtrlFlags::IRQ_ON_DONE) {
                ch.irq_pending = true;
                ch.irq_count += 1;
            }

            let can_continue = ch.descs_completed < ch.max_descs
                && (desc_copy.flags.contains(CtrlFlags::CHAIN)
                    || desc_copy.flags.contains(CtrlFlags::CIRCULAR));

            if can_continue {
                let next_idx = (desc_copy.next_idx as usize) & (MAX_DESCS - 1);
                let next_desc = &mut self.descs[next_idx];
                if next_desc.flags.contains(CtrlFlags::ENABLE) && next_desc.length > 0 {
                    next_desc.status = DESC_STATUS_ACTIVE;
                    ch.cur_desc_idx = next_idx as u16;
                    ch.cur_src = next_desc.src_addr;
                    ch.cur_dst = next_desc.dst_addr;
                    ch.remaining = next_desc.length;
                    ch.row_progress = 0;
                    ch.hasher = Hasher::new();
                } else {
                    ch.active = false;
                }
            } else {
                ch.active = false;
            }
        }

        true
    }
}
