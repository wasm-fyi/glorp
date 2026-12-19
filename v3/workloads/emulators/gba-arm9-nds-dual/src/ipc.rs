use bitflags::bitflags;

bitflags! {
    #[derive(Clone, Copy, Debug, Default)]
    pub struct IpcFifoCnt: u16 {
        const SEND_EMPTY      = 1 << 0;
        const SEND_FULL       = 1 << 1;
        const SEND_EMPTY_IRQ  = 1 << 2;
        const SEND_CLEAR      = 1 << 3;
        const RECV_EMPTY      = 1 << 8;
        const RECV_FULL       = 1 << 9;
        const RECV_NONEMPTY_IRQ = 1 << 10;
        const ERROR           = 1 << 14;
        const ENABLE          = 1 << 15;
    }

    #[derive(Clone, Copy, Debug, Default)]
    pub struct IrqBits: u32 {
        const VBLANK          = 1 << 0;
        const HBLANK          = 1 << 1;
        const VCOUNT          = 1 << 2;
        const TIMER0          = 1 << 3;
        const TIMER1          = 1 << 4;
        const TIMER2          = 1 << 5;
        const TIMER3          = 1 << 6;
        const DMA0            = 1 << 8;
        const DMA1            = 1 << 9;
        const DMA2            = 1 << 10;
        const DMA3            = 1 << 11;
        const IPC_SYNC        = 1 << 16;
        const IPC_SEND_EMPTY  = 1 << 17;
        const IPC_RECV_NEMPTY = 1 << 18;
    }

    #[derive(Clone, Copy, Debug, Default)]
    pub struct DmaCnt: u32 {
        const WORD_32         = 1 << 26;
        const REPEAT          = 1 << 25;
        const IRQ_ENABLE      = 1 << 30;
        const ENABLE          = 1 << 31;
    }
}

/// Hardware 16-word circular FIFO used by NDS IPC (ARM9 <-> ARM7)
#[derive(Clone)]
pub struct HardwareFifo {
    buf: [u32; 16],
    head: usize,
    tail: usize,
    len: usize,
    pub last_read: u32,
    pub total_pushed: u64,
    pub total_popped: u64,
}

impl HardwareFifo {
    pub fn new() -> Self {
        Self {
            buf: [0; 16],
            head: 0,
            tail: 0,
            len: 0,
            last_read: 0,
            total_pushed: 0,
            total_popped: 0,
        }
    }

    #[inline]
    pub fn is_empty(&self) -> bool {
        self.len == 0
    }

    #[inline]
    pub fn is_full(&self) -> bool {
        self.len == 16
    }

    pub fn clear(&mut self) {
        self.head = 0;
        self.tail = 0;
        self.len = 0;
    }

    pub fn push(&mut self, val: u32) -> bool {
        if self.len >= 16 {
            return false;
        }
        self.buf[self.tail] = val;
        self.tail = (self.tail + 1) & 15;
        self.len += 1;
        self.total_pushed += 1;
        true
    }

    pub fn pop(&mut self) -> Option<u32> {
        if self.len == 0 {
            return None;
        }
        let v = self.buf[self.head];
        self.head = (self.head + 1) & 15;
        self.len -= 1;
        self.last_read = v;
        self.total_popped += 1;
        Some(v)
    }

    #[inline]
    pub fn peek(&self) -> u32 {
        if self.len == 0 {
            self.last_read
        } else {
            self.buf[self.head]
        }
    }
}

#[derive(Clone)]
pub struct IpcSideState {
    pub sync_out: u8,
    pub sync_irq_en: bool,
    pub fifo_enable: bool,
    pub send_empty_irq: bool,
    pub recv_nonempty_irq: bool,
    pub error: bool,
}

impl IpcSideState {
    pub fn new() -> Self {
        Self {
            sync_out: 0,
            sync_irq_en: false,
            fifo_enable: false,
            send_empty_irq: false,
            recv_nonempty_irq: false,
            error: false,
        }
    }
}

#[derive(Clone)]
pub struct IpcBridge {
    pub arm9_to_7: HardwareFifo,
    pub arm7_to_9: HardwareFifo,
    pub arm9: IpcSideState,
    pub arm7: IpcSideState,
    pub sync_irqs_to_9: u32,
    pub sync_irqs_to_7: u32,
}

impl IpcBridge {
    pub fn new() -> Self {
        Self {
            arm9_to_7: HardwareFifo::new(),
            arm7_to_9: HardwareFifo::new(),
            arm9: IpcSideState::new(),
            arm7: IpcSideState::new(),
            sync_irqs_to_9: 0,
            sync_irqs_to_7: 0,
        }
    }

    pub fn read_sync(&self, is_arm9: bool) -> u16 {
        let (me, peer) = if is_arm9 {
            (&self.arm9, &self.arm7)
        } else {
            (&self.arm7, &self.arm9)
        };
        let mut val = (peer.sync_out as u16) & 0xF;
        val |= ((me.sync_out as u16) & 0xF) << 8;
        if me.sync_irq_en {
            val |= 1 << 14;
        }
        val
    }

    /// Writes IPCSYNC; returns true if peer should receive IPC_SYNC IRQ
    pub fn write_sync(&mut self, is_arm9: bool, val: u16) -> bool {
        let send_irq = (val & (1 << 13)) != 0;
        let out = ((val >> 8) & 0xF) as u8;
        let irq_en = (val & (1 << 14)) != 0;
        if is_arm9 {
            self.arm9.sync_out = out;
            self.arm9.sync_irq_en = irq_en;
            if send_irq && self.arm7.sync_irq_en {
                self.sync_irqs_to_7 += 1;
                return true;
            }
        } else {
            self.arm7.sync_out = out;
            self.arm7.sync_irq_en = irq_en;
            if send_irq && self.arm9.sync_irq_en {
                self.sync_irqs_to_9 += 1;
                return true;
            }
        }
        false
    }

    pub fn read_fifo_cnt(&self, is_arm9: bool) -> u16 {
        let (me, send_q, recv_q) = if is_arm9 {
            (&self.arm9, &self.arm9_to_7, &self.arm7_to_9)
        } else {
            (&self.arm7, &self.arm7_to_9, &self.arm9_to_7)
        };
        let mut flags = IpcFifoCnt::empty();
        if send_q.is_empty() {
            flags |= IpcFifoCnt::SEND_EMPTY;
        }
        if send_q.is_full() {
            flags |= IpcFifoCnt::SEND_FULL;
        }
        if me.send_empty_irq {
            flags |= IpcFifoCnt::SEND_EMPTY_IRQ;
        }
        if recv_q.is_empty() {
            flags |= IpcFifoCnt::RECV_EMPTY;
        }
        if recv_q.is_full() {
            flags |= IpcFifoCnt::RECV_FULL;
        }
        if me.recv_nonempty_irq {
            flags |= IpcFifoCnt::RECV_NONEMPTY_IRQ;
        }
        if me.error {
            flags |= IpcFifoCnt::ERROR;
        }
        if me.fifo_enable {
            flags |= IpcFifoCnt::ENABLE;
        }
        flags.bits()
    }

    /// Writes IPCFIFOCNT; returns (self_irq_bits, peer_irq_bits)
    pub fn write_fifo_cnt(&mut self, is_arm9: bool, val: u16) -> (IrqBits, IrqBits) {
        let flags = IpcFifoCnt::from_bits_retain(val);
        let (me, send_q, recv_q) = if is_arm9 {
            (&mut self.arm9, &mut self.arm9_to_7, &mut self.arm7_to_9)
        } else {
            (&mut self.arm7, &mut self.arm7_to_9, &mut self.arm9_to_7)
        };
        let mut self_irq = IrqBits::empty();
        if flags.contains(IpcFifoCnt::SEND_CLEAR) {
            send_q.clear();
        }
        if flags.contains(IpcFifoCnt::ERROR) {
            me.error = false;
        }
        let was_send_irq = me.send_empty_irq;
        let was_recv_irq = me.recv_nonempty_irq;
        me.send_empty_irq = flags.contains(IpcFifoCnt::SEND_EMPTY_IRQ);
        me.recv_nonempty_irq = flags.contains(IpcFifoCnt::RECV_NONEMPTY_IRQ);
        me.fifo_enable = flags.contains(IpcFifoCnt::ENABLE);

        if !was_send_irq && me.send_empty_irq && send_q.is_empty() {
            self_irq |= IrqBits::IPC_SEND_EMPTY;
        }
        if !was_recv_irq && me.recv_nonempty_irq && !recv_q.is_empty() {
            self_irq |= IrqBits::IPC_RECV_NEMPTY;
        }
        (self_irq, IrqBits::empty())
    }

    /// Push word to outgoing FIFO; returns peer IRQ bits if triggered
    pub fn send_word(&mut self, is_arm9: bool, word: u32) -> IrqBits {
        let (me, peer, q) = if is_arm9 {
            (&mut self.arm9, &self.arm7, &mut self.arm9_to_7)
        } else {
            (&mut self.arm7, &self.arm9, &mut self.arm7_to_9)
        };
        if !me.fifo_enable {
            return IrqBits::empty();
        }
        let was_empty = q.is_empty();
        if !q.push(word) {
            me.error = true;
            return IrqBits::empty();
        }
        if was_empty && peer.recv_nonempty_irq {
            IrqBits::IPC_RECV_NEMPTY
        } else {
            IrqBits::empty()
        }
    }

    /// Pop word from incoming FIFO; returns (word, peer_irq_bits)
    pub fn recv_word(&mut self, is_arm9: bool) -> (u32, IrqBits) {
        let (me, peer, q) = if is_arm9 {
            (&mut self.arm9, &self.arm7, &mut self.arm7_to_9)
        } else {
            (&mut self.arm7, &self.arm9, &mut self.arm9_to_7)
        };
        if !me.fifo_enable {
            return (q.peek(), IrqBits::empty());
        }
        match q.pop() {
            Some(w) => {
                let peer_irq = if q.is_empty() && peer.send_empty_irq {
                    IrqBits::IPC_SEND_EMPTY
                } else {
                    IrqBits::empty()
                };
                (w, peer_irq)
            }
            None => {
                me.error = true;
                (q.last_read, IrqBits::empty())
            }
        }
    }
}

#[derive(Clone, Default)]
pub struct DmaChannel {
    pub sad: u32,
    pub dad: u32,
    pub cnt: u32,
    pub transfers: u32,
}

#[derive(Clone, Default)]
pub struct TimerChannel {
    pub reload: u16,
    pub counter: u16,
    pub cnt: u16,
    pub prescale_acc: u32,
    pub overflows: u32,
}

impl TimerChannel {
    pub fn step(&mut self, cycles: u32, prev_overflow: bool) -> bool {
        if (self.cnt & (1 << 7)) == 0 {
            return false;
        }
        let cascade = (self.cnt & (1 << 2)) != 0;
        let ticks = if cascade {
            if prev_overflow { 1 } else { 0 }
        } else {
            let shift = match self.cnt & 3 {
                0 => 0,
                1 => 6,
                2 => 8,
                _ => 10,
            };
            self.prescale_acc += cycles;
            let step = 1u32 << shift;
            let t = self.prescale_acc >> shift;
            self.prescale_acc &= step - 1;
            t
        };
        if ticks == 0 {
            return false;
        }
        let sum = (self.counter as u32) + ticks;
        if sum >= 0x10000 {
            self.counter = self.reload.wrapping_add((sum - 0x10000) as u16);
            self.overflows += 1;
            true
        } else {
            self.counter = sum as u16;
            false
        }
    }
}

#[derive(Clone, Default)]
pub struct IrqController {
    pub ime: u32,
    pub ie: IrqBits,
    pub if_flags: IrqBits,
}

impl IrqController {
    #[inline]
    pub fn raise(&mut self, bits: IrqBits) {
        self.if_flags |= bits;
    }

    #[inline]
    pub fn pending(&self) -> bool {
        (self.ime & 1) != 0 && !(self.ie & self.if_flags).is_empty()
    }
}
