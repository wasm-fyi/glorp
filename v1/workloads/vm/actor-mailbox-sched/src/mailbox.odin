package main

MAILBOX_CAP :: 128

MsgTag :: enum u8 {
	PING = 0,
	PONG = 1,
	WORK = 2,
	RESULT = 3,
	REDUCE = 4,
	EXIT = 5,
	RESTART = 6,
	HEARTBEAT = 7,
	FLUSH = 8,
}

Message :: struct {
	tag:      MsgTag,
	sender:   u16,
	reply_to: u16,
	seq:      u32,
	arg0:     u64,
	arg1:     u64,
}

Mailbox :: struct {
	ring:       [MAILBOX_CAP]Message,
	head:       u16,
	tail:       u16,
	count:      u16,
	high_water: u16,
	drops:      u32,
}

mb_reset :: proc "contextless" (mb: ^Mailbox) {
	mb.head = 0
	mb.tail = 0
	mb.count = 0
	mb.high_water = 0
	mb.drops = 0
}

mb_push :: proc "contextless" (mb: ^Mailbox, msg: Message) -> bool {
	if mb.count >= MAILBOX_CAP {
		mb.drops += 1
		return false
	}
	mb.ring[mb.tail] = msg
	mb.tail = (mb.tail + 1) % MAILBOX_CAP
	mb.count += 1
	if mb.count > mb.high_water {
		mb.high_water = mb.count
	}
	return true
}

mb_pop_any :: proc "contextless" (mb: ^Mailbox) -> (Message, bool) {
	if mb.count == 0 {
		return Message{}, false
	}
	msg := mb.ring[mb.head]
	mb.head = (mb.head + 1) % MAILBOX_CAP
	mb.count -= 1
	return msg, true
}

// Selective receive: scans FIFO mailbox for the first message whose tag is in tag_mask.
// Preserves relative FIFO order of all unmatched messages in the ring buffer.
mb_pop_selective :: proc "contextless" (mb: ^Mailbox, tag_mask: u32, skips: ^u32) -> (Message, bool) {
	if mb.count == 0 {
		return Message{}, false
	}
	found_idx: i32 = -1
	for i: u16 = 0; i < mb.count; i += 1 {
		idx := (mb.head + i) % MAILBOX_CAP
		bit := u32(1) << u32(mb.ring[idx].tag)
		if (tag_mask & bit) != 0 {
			found_idx = i32(i)
			break
		}
	}
	if found_idx < 0 {
		return Message{}, false
	}
	skips^ += u32(found_idx)
	target_pos := (mb.head + u16(found_idx)) % MAILBOX_CAP
	out := mb.ring[target_pos]

	// Shift preceding elements forward by 1 to close the gap while preserving FIFO order
	for j := found_idx; j > 0; j -= 1 {
		dst := (mb.head + u16(j)) % MAILBOX_CAP
		src := (mb.head + u16(j - 1)) % MAILBOX_CAP
		mb.ring[dst] = mb.ring[src]
	}
	mb.head = (mb.head + 1) % MAILBOX_CAP
	mb.count -= 1
	return out, true
}
