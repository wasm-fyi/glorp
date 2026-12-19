pub enum ChannelStatus {
  Opening
  Open
  EofReceived
  Closed
}

pub struct Channel {
  local_id : UInt
  mut remote_id : UInt
  mut local_window : UInt
  mut remote_window : UInt
  max_packet : UInt
  mut rx_bytes : UInt64
  mut ext_rx_bytes : UInt64
  mut window_adjusts_sent : UInt
  mut status : ChannelStatus
}

pub struct ChannelMux {
  channels : Array[Channel]
  mut window_underflows : UInt
  mut total_requests : UInt
  mut digest : UInt64
}

pub fn ChannelMux::new() -> ChannelMux {
  {
    channels: Array(capacity=32),
    window_underflows: 0U,
    total_requests: 0U,
    digest: 14695981039346656037UL,
  }
}

fn find_channel(self : ChannelMux, local_id : UInt) -> Int {
  for i = 0; i < self.channels.length(); i = i + 1 {
    if self.channels[i].local_id == local_id {
      return i
    }
  }
  -1
}

fn ChannelMux::mix(self : ChannelMux, v : UInt64) -> Unit {
  self.digest = (self.digest ^ v) * 1099511628211UL
}

pub fn ChannelMux::handle_payload(self : ChannelMux, buf : Array[Byte], start : Int, end : Int) -> Bool {
  let cur = ByteCursor::new(buf, start, end)
  let msg = match cur.read_u8() {
    Some(m) => m
    None => return false
  }
  self.mix(msg.to_uint64())

  if msg == 90 {
    // SSH_MSG_CHANNEL_OPEN
    let _ctype = match cur.read_ssh_string() {
      Some(s) => s
      None => return false
    }
    let sender_chan = match cur.read_u32() {
      Some(id) => id
      None => return false
    }
    let init_win = match cur.read_u32() {
      Some(w) => w
      None => return false
    }
    let max_pkt = match cur.read_u32() {
      Some(m) => m
      None => return false
    }
    let local_id = self.channels.length().reinterpret_as_uint()
    self.channels.push({
      local_id,
      remote_id: sender_chan,
      local_window: 131072U,
      remote_window: init_win,
      max_packet: max_pkt,
      rx_bytes: 0UL,
      ext_rx_bytes: 0UL,
      window_adjusts_sent: 0U,
      status: Opening,
    })
    self.mix(sender_chan.to_uint64())
    self.mix(init_win.to_uint64())
    return true
  } else if msg == 91 {
    // SSH_MSG_CHANNEL_OPEN_CONFIRMATION
    let recip = match cur.read_u32() {
      Some(id) => id
      None => return false
    }
    let sender = match cur.read_u32() {
      Some(id) => id
      None => return false
    }
    let init_win = match cur.read_u32() {
      Some(w) => w
      None => return false
    }
    let idx = find_channel(self, recip)
    if idx >= 0 {
      self.channels[idx].remote_id = sender
      self.channels[idx].remote_window = init_win
      self.channels[idx].status = Open
    }
    return true
  } else if msg == 93 {
    // SSH_MSG_CHANNEL_WINDOW_ADJUST
    let recip = match cur.read_u32() {
      Some(id) => id
      None => return false
    }
    let bytes_to_add = match cur.read_u32() {
      Some(b) => b
      None => return false
    }
    let idx = find_channel(self, recip)
    if idx >= 0 {
      self.channels[idx].remote_window = self.channels[idx].remote_window + bytes_to_add
      self.mix(self.channels[idx].remote_window.to_uint64())
    }
    return true
  } else if msg == 94 {
    // SSH_MSG_CHANNEL_DATA
    let recip = match cur.read_u32() {
      Some(id) => id
      None => return false
    }
    let data = match cur.read_ssh_string() {
      Some(d) => d
      None => return false
    }
    let idx = find_channel(self, recip)
    if idx < 0 {
      return false
    }
    let dlen = data.length().reinterpret_as_uint()
    if dlen > self.channels[idx].local_window || dlen > self.channels[idx].max_packet {
      self.window_underflows = self.window_underflows + 1U
      return false
    }
    self.channels[idx].local_window = self.channels[idx].local_window - dlen
    self.channels[idx].rx_bytes = self.channels[idx].rx_bytes + dlen.to_uint64()
    // Replenish local window when half consumed
    if self.channels[idx].local_window < 65536U {
      self.channels[idx].local_window = self.channels[idx].local_window + 65536U
      self.channels[idx].window_adjusts_sent = self.channels[idx].window_adjusts_sent + 1U
    }
    self.mix(self.channels[idx].rx_bytes)
    self.mix(self.channels[idx].local_window.to_uint64())
    return true
  } else if msg == 95 {
    // SSH_MSG_CHANNEL_EXTENDED_DATA
    let recip = match cur.read_u32() {
      Some(id) => id
      None => return false
    }
    let _dtype = match cur.read_u32() {
      Some(t) => t
      None => return false
    }
    let data = match cur.read_ssh_string() {
      Some(d) => d
      None => return false
    }
    let idx = find_channel(self, recip)
    if idx >= 0 {
      let dlen = data.length().reinterpret_as_uint()
      if dlen <= self.channels[idx].local_window {
        self.channels[idx].local_window = self.channels[idx].local_window - dlen
        self.channels[idx].ext_rx_bytes = self.channels[idx].ext_rx_bytes + dlen.to_uint64()
      }
      self.mix(self.channels[idx].ext_rx_bytes)
    }
    return true
  } else if msg == 96 {
    let recip = match cur.read_u32() {
      Some(id) => id
      None => return false
    }
    let idx = find_channel(self, recip)
    if idx >= 0 {
      self.channels[idx].status = EofReceived
    }
    return true
  } else if msg == 97 {
    let recip = match cur.read_u32() {
      Some(id) => id
      None => return false
    }
    let idx = find_channel(self, recip)
    if idx >= 0 {
      self.channels[idx].status = Closed
    }
    return true
  } else if msg == 98 {
    // SSH_MSG_CHANNEL_REQUEST
    let recip = match cur.read_u32() {
      Some(id) => id
      None => return false
    }
    let req_type = match cur.read_ssh_string() {
      Some(r) => r
      None => return false
    }
    let _want_reply = cur.read_u8()
    let idx = find_channel(self, recip)
    if idx >= 0 {
      self.total_requests = self.total_requests + 1U
      self.digest = hash_bytes(self.digest, req_type)
    }
    return true
  }
  true
}
