package main

import "base:intrinsics"

g_uart_a: Uart16550
g_uart_b: Uart16550

fnv64_u64 :: #force_inline proc "contextless" (h: u64, v: u64) -> u64 {
	return (h ~ v) * 1099511628211
}

configure_uart :: proc "contextless" (u: ^Uart16550, divisor: u16, lcr: u8, fcr: u8, ier: u8, mcr: u8) {
	uart_write_reg(u, REG_LCR, LCR_DLAB)
	uart_write_reg(u, REG_RBR_THR, u8(divisor & 0xFF))
	uart_write_reg(u, REG_IER, u8(divisor >> 8))
	uart_write_reg(u, REG_LCR, lcr & ~LCR_DLAB)
	uart_write_reg(u, REG_IIR_FCR, fcr)
	uart_write_reg(u, REG_IER, ier)
	uart_write_reg(u, REG_MCR, mcr)
}

run_loopback_fifo_test :: proc "contextless" (h0: u64) -> u64 {
	h := h0
	triggers := [4]u8{0x01, 0x41, 0x81, 0xC1} // FCR trigger 1, 4, 8, 14
	expected_trig := [4]u8{1, 4, 8, 14}

	for ti in 0 ..< 4 {
		uart_init(&g_uart_a)
		configure_uart(&g_uart_a, 1, 0x03, triggers[ti] | FCR_RX_RST | FCR_TX_RST, IER_ERBFI | IER_ETBEI | IER_ELSI | IER_EDSSI, MCR_LOOP | MCR_RTS | MCR_DTR | MCR_OUT1 | MCR_OUT2)

		// Drain initial MSR delta
		h = fnv64_u64(h, u64(uart_read_reg(&g_uart_a, REG_MSR)))

		// Write 15 bytes into TX FIFO
		for i: u8 = 0; i < 15; i += 1 {
			uart_write_reg(&g_uart_a, REG_RBR_THR, u8(0x41 + ((i * 7) & 0x3F)))
		}

		saw_rda := false
		rda_rx_count: u8 = 0
		for tick := 0; tick < 4000; tick += 1 {
			_ = uart_tick(&g_uart_a, 1)
			iir := uart_read_reg(&g_uart_a, REG_IIR_FCR)
			h = fnv64_u64(h, u64(iir))
			if !saw_rda && (iir & 0x0F) == IIR_RDA {
				saw_rda = true
				rda_rx_count = g_uart_a.rx_count
			}
		}

		if !saw_rda || rda_rx_count != expected_trig[ti] {
			intrinsics.trap()
		}

		// Read back all 15 bytes and verify exact match
		for i: u8 = 0; i < 15; i += 1 {
			lsr := uart_read_reg(&g_uart_a, REG_LSR)
			if (lsr & LSR_DR) == 0 {
				intrinsics.trap()
			}
			got := uart_read_reg(&g_uart_a, REG_RBR_THR)
			want := u8(0x41 + ((i * 7) & 0x3F))
			if got != want {
				intrinsics.trap()
			}
			h = fnv64_u64(h, (u64(lsr) << 8) | u64(got))
		}
		h = fnv64_u64(h, u64(g_uart_a.irq_events))
	}
	return h
}

run_null_modem_framing_test :: proc "contextless" (h0: u64) -> u64 {
	h := h0
	// Test 5N1, 7E1, 8O2, 8M1 (stick mark), 8S1 (stick space)
	lcr_modes := [5]u8{
		0x00,                            // 5N1
		0x02 | LCR_PEN | LCR_EPS,        // 7E1
		0x03 | LCR_STB | LCR_PEN,        // 8O2
		0x03 | LCR_PEN | LCR_SP,         // 8M1
		0x03 | LCR_PEN | LCR_EPS | LCR_SP, // 8S1
	}
	masks := [5]u8{0x1F, 0x7F, 0xFF, 0xFF, 0xFF}

	for mi in 0 ..< 5 {
		uart_init(&g_uart_a)
		uart_init(&g_uart_b)
		div := u16(1 + (mi % 3))
		configure_uart(&g_uart_a, div, lcr_modes[mi], 0x81, IER_ERBFI | IER_ELSI | IER_EDSSI, MCR_DTR | MCR_RTS)
		configure_uart(&g_uart_b, div, lcr_modes[mi], 0x81, IER_ERBFI | IER_ELSI | IER_EDSSI, MCR_DTR | MCR_RTS)

		line_ab: u8 = 1
		line_ba: u8 = 1

		// Transmit 12 bytes in both directions simultaneously
		for i: u8 = 0; i < 12; i += 1 {
			uart_write_reg(&g_uart_a, REG_RBR_THR, u8(0x23 + i * 13) & masks[mi])
			uart_write_reg(&g_uart_b, REG_RBR_THR, u8(0xA5 ~ (i * 19)) & masks[mi])
		}

		for tick := 0; tick < 12000; tick += 1 {
			// Cross-wire modem signals midway to verify delta MSR interrupts
			if tick == 100 {
				g_uart_a.ext_cts = (g_uart_b.mcr & MCR_RTS) != 0 ? 1 : 0
				g_uart_a.ext_dsr = (g_uart_b.mcr & MCR_DTR) != 0 ? 1 : 0
				g_uart_b.ext_cts = (g_uart_a.mcr & MCR_RTS) != 0 ? 1 : 0
				g_uart_b.ext_dsr = (g_uart_a.mcr & MCR_DTR) != 0 ? 1 : 0
				uart_update_modem_lines(&g_uart_a)
				uart_update_modem_lines(&g_uart_b)
			}
			next_ab := uart_tick(&g_uart_a, line_ba)
			next_ba := uart_tick(&g_uart_b, line_ab)
			line_ab = next_ab
			line_ba = next_ba
		}

		for i: u8 = 0; i < 12; i += 1 {
			b_got := uart_read_reg(&g_uart_b, REG_RBR_THR)
			a_got := uart_read_reg(&g_uart_a, REG_RBR_THR)
			b_want := u8(0x23 + i * 13) & masks[mi]
			a_want := u8(0xA5 ~ (i * 19)) & masks[mi]
			if b_got != b_want || a_got != a_want {
				intrinsics.trap()
			}
			h = fnv64_u64(h, (u64(a_got) << 8) | u64(b_got))
		}
		h = fnv64_u64(h, u64(uart_read_reg(&g_uart_a, REG_MSR)))
		h = fnv64_u64(h, u64(uart_read_reg(&g_uart_b, REG_MSR)))
		h = fnv64_u64(h, u64(uart_read_reg(&g_uart_a, REG_LSR)))
		h = fnv64_u64(h, u64(uart_read_reg(&g_uart_b, REG_LSR)))
	}
	return h
}

run_errors_and_timeout_test :: proc "contextless" (h0: u64) -> u64 {
	h := h0

	// 1. Parity error: A transmits 8E1, B expects 8O1
	uart_init(&g_uart_a)
	uart_init(&g_uart_b)
	configure_uart(&g_uart_a, 1, 0x03 | LCR_PEN | LCR_EPS, 0x01, 0, 0)
	configure_uart(&g_uart_b, 1, 0x03 | LCR_PEN, 0x01, IER_ERBFI | IER_ELSI, 0)
	uart_write_reg(&g_uart_a, REG_RBR_THR, 0x5A)
	line: u8 = 1
	for _ in 0 ..< 400 {
		line = uart_tick(&g_uart_a, 1)
		_ = uart_tick(&g_uart_b, line)
	}
	iir_pe := uart_read_reg(&g_uart_b, REG_IIR_FCR)
	lsr_pe := uart_read_reg(&g_uart_b, REG_LSR)
	if (iir_pe & 0x0F) != IIR_RLS || (lsr_pe & (LSR_PE | LSR_RXFE)) != (LSR_PE | LSR_RXFE) {
		intrinsics.trap()
	}
	h = fnv64_u64(h, (u64(iir_pe) << 8) | u64(lsr_pe))
	h = fnv64_u64(h, u64(uart_read_reg(&g_uart_b, REG_RBR_THR)))

	// 2. Overrun + Character Timeout Interrupt test in loopback
	uart_init(&g_uart_a)
	configure_uart(&g_uart_a, 1, 0x03, 0x81, IER_ERBFI | IER_ELSI, MCR_LOOP) // trigger=8
	for i: u8 = 0; i < 3; i += 1 {
		uart_write_reg(&g_uart_a, REG_RBR_THR, 0x90 + i)
	}
	saw_cti := false
	for _ in 0 ..< 2500 {
		_ = uart_tick(&g_uart_a, 1)
		if (uart_read_reg(&g_uart_a, REG_IIR_FCR) & 0x0F) == IIR_CTI {
			saw_cti = true
		}
	}
	if !saw_cti {
		intrinsics.trap()
	}
	for _ in 0 ..< 3 {
		h = fnv64_u64(h, u64(uart_read_reg(&g_uart_a, REG_RBR_THR)))
	}

	// 3. Overrun error (>16 bytes)
	for i: u8 = 0; i < 18; i += 1 {
		uart_write_reg(&g_uart_a, REG_RBR_THR, 0x30 + i)
		for _ in 0 ..< 220 {
			_ = uart_tick(&g_uart_a, 1)
		}
	}
	lsr_oe := uart_read_reg(&g_uart_a, REG_LSR)
	if (lsr_oe & LSR_OE) == 0 {
		intrinsics.trap()
	}
	h = fnv64_u64(h, u64(lsr_oe))
	for g_uart_a.rx_count > 0 {
		h = fnv64_u64(h, u64(uart_read_reg(&g_uart_a, REG_RBR_THR)))
	}

	// 4. Break condition test (LCR_SB held low across one frame)
	uart_init(&g_uart_b)
	configure_uart(&g_uart_b, 1, 0x03, 0x01, IER_ELSI, 0)
	for _ in 0 ..< 220 {
		_ = uart_tick(&g_uart_b, 0)
	}
	for _ in 0 ..< 50 {
		_ = uart_tick(&g_uart_b, 1)
	}
	lsr_bi := uart_read_reg(&g_uart_b, REG_LSR)
	if (lsr_bi & LSR_BI) == 0 {
		intrinsics.trap()
	}
	h = fnv64_u64(h, u64(lsr_bi))

	return h
}

@(export)
benchmark :: proc "c" () -> u64 {
	h: u64 = 14695981039346656037
	h = run_loopback_fifo_test(h)
	h = run_null_modem_framing_test(h)
	h = run_errors_and_timeout_test(h)
	return h
}
