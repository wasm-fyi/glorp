/// BEAM process mailbox with selective-receive save-queue cursor semantics.
/// Unmatched messages stay in FIFO order in `msgs` while `cursor` advances past them,
/// and `remove_current` resets `cursor` to 0 so subsequent receives scan from the head.

pub struct Mailbox {
  msgs : Array[BeamTerm]
  mut cursor : Int
  mut total_enqueued : Int
  mut total_removed : Int
  mut selective_skips : Int
}

pub fn Mailbox::new() -> Mailbox {
  {
    msgs: [],
    cursor: 0,
    total_enqueued: 0,
    total_removed: 0,
    selective_skips: 0,
  }
}

pub fn Mailbox::enqueue(self : Mailbox, msg : BeamTerm) -> Unit {
  self.msgs.push(msg)
  self.total_enqueued = self.total_enqueued + 1
}

pub fn Mailbox::peek_current(self : Mailbox) -> BeamTerm? {
  if self.cursor < self.msgs.length() {
    Some(self.msgs[self.cursor])
  } else {
    None
  }
}

pub fn Mailbox::advance_skip(self : Mailbox) -> Unit {
  if self.cursor < self.msgs.length() {
    self.cursor = self.cursor + 1
    self.selective_skips = self.selective_skips + 1
  }
}

pub fn Mailbox::remove_current(self : Mailbox) -> BeamTerm {
  let idx = self.cursor
  let msg = self.msgs.remove(idx)
  self.cursor = 0
  self.total_removed = self.total_removed + 1
  msg
}

pub fn Mailbox::reset_cursor(self : Mailbox) -> Unit {
  self.cursor = 0
}
