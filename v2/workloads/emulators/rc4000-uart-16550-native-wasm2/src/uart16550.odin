package main

FIFO_CAP :: 16

// Register offsets
REG_RBR_THR :: 0
REG_IER     :: 1
REG_IIR_FCR :: 2
REG_LCR     :: 3
REG_MCR     :: 4
REG_LSR     :: 5
REG_MSR     :: 6
REG_SCR     :: 7

// LCR bits
LCR_WLS_MASK :: u8(0x03)
LCR_STB      :: u8(0x04)
LCR_PEN      :: u8(0x08)
LCR_EPS      :: u8(0x10)
LCR_SP       :: u8(0x20)
LCR_SB       :: u8(0x40)
LCR_DLAB     :: u8(0x80)

// IER bits
IER_ERBFI :: u8(0x01)
IER_ETBEI :: u8(0x02)
IER_ELSI  :: u8(0x04)
IER_EDSSI :: u8(0x08)

// FCR bits
FCR_FIFO_EN :: u8(0x01)
FCR_RX_RST  :: u8(0x02)
FCR_TX_RST  :: u8(0x04)

// LSR bits
LSR_DR   :: u8(0x01)
LSR_OE   :: u8(0x02)
LSR_PE   :: u8(0x04)
LSR_FE   :: u8(0x08)
LSR_BI   :: u8(0x10)
LSR_THRE :: u8(0x20)
LSR_TEMT :: u8(0x40)
LSR_RXFE :: u8(0x80)

// MCR bits
MCR_DTR  :: u8(0x01)
MCR_RTS  :: u8(0x02)
MCR_OUT1 :: u8(0x04)
MCR_OUT2 :: u8(0x08)
MCR_LOOP :: u8(0x10)

// IIR codes
IIR_NONE :: u8(0x01)
IIR_RLS  :: u8(0x06)
IIR_RDA  :: u8(0x04)
IIR_CTI  :: u8(0x0C)
IIR_THRE :: u8(0x02)
IIR_MS   :: u8(0x00)

TxState :: enum u8 {
	Idle,
	Start,
	Data,
	Parity,
	Stop1,
	Stop2,
}

RxState :: enum u8 {
	Idle,
	Start,
	Data,
	Parity,
	Stop,
}

Uart16550 :: struct {
	// Configuration & status registers
	ier: u8,
	fcr: u8,
	lcr: u8,
	mcr: u8,
	lsr: u8,
	msr: u8,
	scr: u8,
	dll: u8,
	dlm: u8,

	// 16-byte TX/RX ring FIFOs
	tx_fifo:  [FIFO_CAP]u8,
	tx_head:  u8,
	tx_tail:  u8,
	tx_count: u8,

	rx_fifo:  [FIFO_CAP]u8,
	rx_err:   [FIFO_CAP]u8,
	rx_head:  u8,
	rx_tail:  u8,
	rx_count: u8,

	// Interrupt bookkeeping
	thre_irq_pending: bool,
	cti_irq_pending:  bool,
	rx_idle_ticks:    u32,

	// Baud divisor counter
	baud_cnt: u16,

	// TX serial shift state machine
	tx_state:     TxState,
	tx_shift:     u8,
	tx_bit_idx:   u8,
	tx_subtick:   u8,
	tx_parity:    u8,
	tx_sout:      u8,

	// RX serial shift state machine
	rx_state:     RxState,
	rx_shift:     u8,
	rx_bit_idx:   u8,
	rx_subtick:   u8,
	rx_parity:    u8,
	rx_prev_sin:  u8,
	rx_all_zeros: bool,

	// External modem inputs (before loopback mux)
	ext_cts: u8,
	ext_dsr: u8,
	ext_ri:  u8,
	ext_dcd: u8,

	// Diagnostic counters
	tx_frames:  u32,
	rx_frames:  u32,
	irq_events: u32,
}

uart_init :: proc "contextless" (u: ^Uart16550) {
	u^ = {}
	u.dll = 1
	u.lsr = LSR_THRE | LSR_TEMT
	u.tx_sout = 1
	u.rx_prev_sin = 1
	u.thre_irq_pending = true
}

uart_data_bits :: #force_inline proc "contextless" (lcr: u8) -> u8 {
	return 5 + (lcr & LCR_WLS_MASK)
}

uart_rx_trigger :: proc "contextless" (u: ^Uart16550) -> u8 {
	if (u.fcr & FCR_FIFO_EN) == 0 {
		return 1
	}
	switch (u.fcr >> 6) & 0x03 {
	case 0:
		return 1
	case 1:
		return 4
	case 2:
		return 8
	case:
		return 14
	}
}

uart_fifo_enabled :: #force_inline proc "contextless" (u: ^Uart16550) -> bool {
	return (u.fcr & FCR_FIFO_EN) != 0
}

uart_refresh_rx_lsr :: proc "contextless" (u: ^Uart16550) {
	if u.rx_count > 0 {
		u.lsr |= LSR_DR
		head_err := u.rx_err[u.rx_head]
		u.lsr = (u.lsr & ~(LSR_PE | LSR_FE | LSR_BI)) | (head_err & (LSR_PE | LSR_FE | LSR_BI))
	} else {
		u.lsr &= ~(LSR_DR | LSR_PE | LSR_FE | LSR_BI | LSR_RXFE)
	}
	// Check if any entry in RX FIFO has an error
	if uart_fifo_enabled(u) && u.rx_count > 0 {
		any_err := false
		for i: u8 = 0; i < u.rx_count; i += 1 {
			idx := (u.rx_head + i) & 0x0F
			if (u.rx_err[idx] & (LSR_PE | LSR_FE | LSR_BI)) != 0 {
				any_err = true
				break
			}
		}
		if any_err {
			u.lsr |= LSR_RXFE
		} else {
			u.lsr &= ~LSR_RXFE
		}
	}
}

uart_update_modem_lines :: proc "contextless" (u: ^Uart16550) {
	cts, dsr, ri, dcd: u8
	if (u.mcr & MCR_LOOP) != 0 {
		cts = (u.mcr & MCR_RTS) != 0 ? 1 : 0
		dsr = (u.mcr & MCR_DTR) != 0 ? 1 : 0
		ri  = (u.mcr & MCR_OUT1) != 0 ? 1 : 0
		dcd = (u.mcr & MCR_OUT2) != 0 ? 1 : 0
	} else {
		cts = u.ext_cts
		dsr = u.ext_dsr
		ri  = u.ext_ri
		dcd = u.ext_dcd
	}

	old_cts := (u.msr >> 4) & 1
	old_dsr := (u.msr >> 5) & 1
	old_ri  := (u.msr >> 6) & 1
	old_dcd := (u.msr >> 7) & 1

	delta: u8 = u.msr & 0x0F
	if cts != old_cts { delta |= 0x01 }
	if dsr != old_dsr { delta |= 0x02 }
	if old_ri == 1 && ri == 0 { delta |= 0x04 } // TERI on trailing edge
	if dcd != old_dcd { delta |= 0x08 }

	u.msr = delta | (cts << 4) | (dsr << 5) | (ri << 6) | (dcd << 7)
}

uart_read_iir :: proc "contextless" (u: ^Uart16550) -> u8 {
	fifo_bits: u8 = uart_fifo_enabled(u) ? 0xC0 : 0x00

	// Priority 1: Receiver Line Status (OE, PE, FE, BI)
	if (u.ier & IER_ELSI) != 0 && (u.lsr & (LSR_OE | LSR_PE | LSR_FE | LSR_BI)) != 0 {
		return fifo_bits | IIR_RLS
	}
	// Priority 2a: Received Data Available (trigger reached)
	if (u.ier & IER_ERBFI) != 0 && u.rx_count >= uart_rx_trigger(u) {
		return fifo_bits | IIR_RDA
	}
	// Priority 2b: Character Timeout Indication
	if (u.ier & IER_ERBFI) != 0 && u.cti_irq_pending && u.rx_count > 0 {
		return fifo_bits | IIR_CTI
	}
	// Priority 3: Transmitter Holding Register Empty
	if (u.ier & IER_ETBEI) != 0 && u.thre_irq_pending {
		return fifo_bits | IIR_THRE
	}
	// Priority 4: Modem Status
	if (u.ier & IER_EDSSI) != 0 && (u.msr & 0x0F) != 0 {
		return fifo_bits | IIR_MS
	}
	return fifo_bits | IIR_NONE
}

uart_write_reg :: proc "contextless" (u: ^Uart16550, reg: u8, val: u8) {
	r := reg & 0x07
	dlab := (u.lcr & LCR_DLAB) != 0

	if r == REG_RBR_THR && dlab {
		u.dll = val
		return
	}
	if r == REG_IER && dlab {
		u.dlm = val
		return
	}

	switch r {
	case REG_RBR_THR:
		cap: u8 = uart_fifo_enabled(u) ? FIFO_CAP : 1
		if u.tx_count < cap {
			u.tx_fifo[u.tx_tail] = val
			u.tx_tail = (u.tx_tail + 1) & 0x0F
			u.tx_count += 1
		} else {
			// Overwrite last in non-FIFO or tail in FIFO if full
			last := (u.tx_tail - 1) & 0x0F
			u.tx_fifo[last] = val
		}
		u.lsr &= ~(LSR_THRE | LSR_TEMT)
		u.thre_irq_pending = false

	case REG_IER:
		u.ier = val & 0x0F
		if (u.ier & IER_ETBEI) != 0 && (u.lsr & LSR_THRE) != 0 {
			u.thre_irq_pending = true
		}

	case REG_IIR_FCR:
		was_en := uart_fifo_enabled(u)
		now_en := (val & FCR_FIFO_EN) != 0
		u.fcr = val & 0xCF
		if now_en != was_en {
			// Hardware clears FIFOs when enabling/disabling FIFO mode
			u.tx_head = 0
			u.tx_tail = 0
			u.tx_count = 0
			u.rx_head = 0
			u.rx_tail = 0
			u.rx_count = 0
			u.cti_irq_pending = false
			u.lsr |= LSR_THRE
			u.thre_irq_pending = true
		}
		if (val & FCR_RX_RST) != 0 {
			u.rx_head = 0
			u.rx_tail = 0
			u.rx_count = 0
			u.cti_irq_pending = false
			u.rx_idle_ticks = 0
		}
		if (val & FCR_TX_RST) != 0 {
			u.tx_head = 0
			u.tx_tail = 0
			u.tx_count = 0
			u.lsr |= LSR_THRE
			u.thre_irq_pending = true
		}
		uart_refresh_rx_lsr(u)

	case REG_LCR:
		u.lcr = val

	case REG_MCR:
		u.mcr = val & 0x1F
		uart_update_modem_lines(u)

	case REG_SCR:
		u.scr = val
	}
}

uart_read_reg :: proc "contextless" (u: ^Uart16550, reg: u8) -> u8 {
	r := reg & 0x07
	dlab := (u.lcr & LCR_DLAB) != 0

	if r == REG_RBR_THR && dlab {
		return u.dll
	}
	if r == REG_IER && dlab {
		return u.dlm
	}

	switch r {
	case REG_RBR_THR:
		if u.rx_count == 0 {
			return 0
		}
		b := u.rx_fifo[u.rx_head]
		u.rx_head = (u.rx_head + 1) & 0x0F
		u.rx_count -= 1
		u.cti_irq_pending = false
		u.rx_idle_ticks = 0
		uart_refresh_rx_lsr(u)
		return b

	case REG_IER:
		return u.ier

	case REG_IIR_FCR:
		iir := uart_read_iir(u)
		if (iir & 0x0F) == IIR_THRE {
			u.thre_irq_pending = false
		}
		return iir

	case REG_LCR:
		return u.lcr

	case REG_MCR:
		return u.mcr

	case REG_LSR:
		val := u.lsr
		// Reading LSR clears OE, PE, FE, BI
		u.lsr &= ~(LSR_OE | LSR_PE | LSR_FE | LSR_BI)
		return val

	case REG_MSR:
		val := u.msr
		u.msr &= 0xF0 // Clear delta bits
		return val

	case REG_SCR:
		return u.scr
	}
	return 0
}

uart_compute_parity_bit :: proc "contextless" (lcr: u8, ones: u8) -> u8 {
	if (lcr & LCR_SP) != 0 {
		// Stick parity: EPS=1 -> 0, EPS=0 -> 1
		return (lcr & LCR_EPS) != 0 ? 0 : 1
	}
	odd := ones & 1
	if (lcr & LCR_EPS) != 0 {
		return odd // Even parity: total 1s including parity is even
	}
	return odd ~ 1 // Odd parity
}

uart_step_tx_baud :: proc "contextless" (u: ^Uart16550) {
	if u.tx_state == .Idle {
		if u.tx_count > 0 {
			b := u.tx_fifo[u.tx_head]
			u.tx_head = (u.tx_head + 1) & 0x0F
			u.tx_count -= 1
			if u.tx_count == 0 {
				u.lsr |= LSR_THRE
				u.thre_irq_pending = true
			}
			u.tx_shift = b
			u.tx_bit_idx = 0
			u.tx_subtick = 0
			u.tx_parity = 0
			u.tx_state = .Start
			u.tx_sout = 0
			u.lsr &= ~LSR_TEMT
		} else {
			u.tx_sout = 1
			if u.tx_count == 0 {
				u.lsr |= LSR_THRE | LSR_TEMT
			}
		}
	} else {
		u.tx_subtick += 1
		if u.tx_subtick < 16 {
			// Hold current bit; check 1.5 stop bit half-duration in Stop2
			if u.tx_state == .Stop2 && (u.lcr & LCR_WLS_MASK) == 0 && u.tx_subtick >= 8 {
				u.tx_state = .Idle
				if u.tx_count == 0 {
					u.lsr |= LSR_TEMT
				}
				u.tx_frames += 1
			}
		} else {
			u.tx_subtick = 0
			switch u.tx_state {
			case .Idle:
				u.tx_sout = 1
			case .Start:
				u.tx_state = .Data
				u.tx_bit_idx = 0
				bit := u.tx_shift & 1
				u.tx_parity ~= bit
				u.tx_sout = bit
			case .Data:
				u.tx_bit_idx += 1
				wls := uart_data_bits(u.lcr)
				if u.tx_bit_idx < wls {
					bit := (u.tx_shift >> u.tx_bit_idx) & 1
					u.tx_parity ~= bit
					u.tx_sout = bit
				} else if (u.lcr & LCR_PEN) != 0 {
					u.tx_state = .Parity
					u.tx_sout = uart_compute_parity_bit(u.lcr, u.tx_parity)
				} else {
					u.tx_state = .Stop1
					u.tx_sout = 1
				}
			case .Parity:
				u.tx_state = .Stop1
				u.tx_sout = 1
			case .Stop1:
				if (u.lcr & LCR_STB) != 0 {
					u.tx_state = .Stop2
					u.tx_sout = 1
				} else {
					u.tx_state = .Idle
					u.tx_frames += 1
					if u.tx_count == 0 {
						u.lsr |= LSR_TEMT
					}
				}
			case .Stop2:
				u.tx_state = .Idle
				u.tx_frames += 1
				if u.tx_count == 0 {
					u.lsr |= LSR_TEMT
				}
			}
		}
	}

	if (u.lcr & LCR_SB) != 0 {
		u.tx_sout = 0
	}
}

uart_push_rx :: proc "contextless" (u: ^Uart16550, byte_val: u8, err_flags: u8) {
	cap: u8 = uart_fifo_enabled(u) ? FIFO_CAP : 1
	if u.rx_count >= cap {
		u.lsr |= LSR_OE
		return
	}
	u.rx_fifo[u.rx_tail] = byte_val
	u.rx_err[u.rx_tail] = err_flags
	u.rx_tail = (u.rx_tail + 1) & 0x0F
	u.rx_count += 1
	u.rx_frames += 1
	u.rx_idle_ticks = 0
	u.cti_irq_pending = false
	uart_refresh_rx_lsr(u)
}

uart_step_rx_baud :: proc "contextless" (u: ^Uart16550, sin: u8) {
	if u.rx_count > 0 && u.rx_state == .Idle {
		u.rx_idle_ticks += 1
		// 4 character times (each ~10 bits * 16 baud ticks)
		frame_bits := u32(2 + uart_data_bits(u.lcr)) + ((u.lcr & LCR_PEN) != 0 ? 1 : 0)
		if u.rx_idle_ticks >= 4 * frame_bits * 16 {
			u.cti_irq_pending = true
		}
	} else {
		u.rx_idle_ticks = 0
	}

	switch u.rx_state {
	case .Idle:
		if u.rx_prev_sin == 1 && sin == 0 {
			u.rx_state = .Start
			u.rx_subtick = 0
			u.rx_shift = 0
			u.rx_bit_idx = 0
			u.rx_parity = 0
			u.rx_all_zeros = true
		}

	case .Start:
		u.rx_subtick += 1
		if u.rx_subtick == 7 {
			// Mid-bit sample of start bit
			if sin != 0 {
				// False start
				u.rx_state = .Idle
			}
		} else if u.rx_subtick >= 15 {
			u.rx_state = .Data
			u.rx_subtick = 0
		}

	case .Data:
		u.rx_subtick += 1
		if u.rx_subtick == 8 {
			if sin != 0 {
				u.rx_all_zeros = false
			}
			u.rx_shift |= (sin & 1) << u.rx_bit_idx
			u.rx_parity ~= (sin & 1)
		} else if u.rx_subtick >= 16 {
			u.rx_subtick = 0
			u.rx_bit_idx += 1
			if u.rx_bit_idx >= uart_data_bits(u.lcr) {
				if (u.lcr & LCR_PEN) != 0 {
					u.rx_state = .Parity
				} else {
					u.rx_state = .Stop
				}
			}
		}

	case .Parity:
		u.rx_subtick += 1
		if u.rx_subtick == 8 {
			if sin != 0 {
				u.rx_all_zeros = false
			}
			expected := uart_compute_parity_bit(u.lcr, u.rx_parity)
			if (sin & 1) != expected {
				u.rx_parity = 0x80 // Flag parity error in top bit
			} else {
				u.rx_parity = 0x00
			}
		} else if u.rx_subtick >= 16 {
			u.rx_subtick = 0
			u.rx_state = .Stop
		}

	case .Stop:
		u.rx_subtick += 1
		if u.rx_subtick == 8 {
			err: u8 = 0
			if (u.lcr & LCR_PEN) != 0 && (u.rx_parity & 0x80) != 0 {
				err |= LSR_PE
			}
			if sin == 0 {
				if u.rx_all_zeros && u.rx_shift == 0 {
					err |= LSR_BI
				} else {
					err |= LSR_FE
				}
			}
			uart_push_rx(u, u.rx_shift, err)
			u.rx_state = .Idle
		}
	}

	u.rx_prev_sin = sin
}

uart_tick :: proc "contextless" (u: ^Uart16550, ext_sin: u8) -> u8 {
	div := (u16(u.dlm) << 8) | u16(u.dll)
	if div == 0 {
		div = 1
	}

	u.baud_cnt += 1
	if u.baud_cnt >= div {
		u.baud_cnt = 0
		uart_step_tx_baud(u)
		sin := (u.mcr & MCR_LOOP) != 0 ? u.tx_sout : ext_sin
		uart_step_rx_baud(u, sin)
	}

	if (uart_read_iir(u) & IIR_NONE) == 0 {
		u.irq_events += 1
	}
	return (u.mcr & MCR_LOOP) != 0 ? 1 : u.tx_sout
}
