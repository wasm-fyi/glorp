use alloc::vec::Vec;
use crate::stun::{IpAddr, SocketAddr};

pub const CHANNEL_MIN: u16 = 0x4000;
pub const CHANNEL_MAX: u16 = 0x7FFF;
pub const PERMISSION_LIFETIME_MS: u64 = 300_000; // 5 minutes per RFC 8656 §9
pub const CHANNEL_LIFETIME_MS: u64 = 600_000; // 10 minutes per RFC 8656 §12

#[derive(Clone, Debug)]
pub struct ChannelFrame<'a> {
    pub channel: u16,
    pub payload: &'a [u8],
}

#[inline]
pub fn is_channel_data(pkt: &[u8]) -> bool {
    if pkt.len() < 4 {
        return false;
    }
    let ch = u16::from_be_bytes([pkt[0], pkt[1]]);
    (CHANNEL_MIN..=CHANNEL_MAX).contains(&ch)
}

pub fn encode_channel_data(channel: u16, payload: &[u8], pad_to_4: bool) -> Vec<u8> {
    let len = payload.len() as u16;
    let pad = if pad_to_4 { (4 - (payload.len() & 3)) & 3 } else { 0 };
    let mut out = Vec::with_capacity(4 + payload.len() + pad);
    out.extend_from_slice(&channel.to_be_bytes());
    out.extend_from_slice(&len.to_be_bytes());
    out.extend_from_slice(payload);
    for _ in 0..pad {
        out.push(0);
    }
    out
}

pub fn decode_channel_data(pkt: &[u8]) -> Option<ChannelFrame<'_>> {
    if pkt.len() < 4 {
        return None;
    }
    let channel = u16::from_be_bytes([pkt[0], pkt[1]]);
    if !(CHANNEL_MIN..=CHANNEL_MAX).contains(&channel) {
        return None;
    }
    let len = u16::from_be_bytes([pkt[2], pkt[3]]) as usize;
    if 4 + len > pkt.len() {
        return None;
    }
    Some(ChannelFrame {
        channel,
        payload: &pkt[4..4 + len],
    })
}

#[derive(Clone, Debug)]
pub struct Permission {
    pub peer_ip: IpAddr,
    pub expires_at_ms: u64,
}

#[derive(Clone, Debug)]
pub struct ChannelBinding {
    pub channel: u16,
    pub peer: SocketAddr,
    pub expires_at_ms: u64,
}

#[derive(Default, Clone, Debug)]
pub struct ChannelTable {
    pub permissions: Vec<Permission>,
    pub bindings: Vec<ChannelBinding>,
}

impl ChannelTable {
    pub fn install_permission(&mut self, peer_ip: IpAddr, now_ms: u64) {
        let exp = now_ms + PERMISSION_LIFETIME_MS;
        for p in &mut self.permissions {
            if p.peer_ip == peer_ip {
                p.expires_at_ms = exp;
                return;
            }
        }
        self.permissions.push(Permission {
            peer_ip,
            expires_at_ms: exp,
        });
    }

    pub fn has_permission(&self, peer_ip: IpAddr, now_ms: u64) -> bool {
        self.permissions
            .iter()
            .any(|p| p.peer_ip == peer_ip && p.expires_at_ms > now_ms)
    }

    pub fn bind_channel(&mut self, channel: u16, peer: SocketAddr, now_ms: u64) -> Result<(), u16> {
        if !(CHANNEL_MIN..=CHANNEL_MAX).contains(&channel) {
            return Err(400); // Bad Request
        }
        // Check RFC 8656 §12.2 conflicts:
        // - channel currently bound to a different peer
        // - peer currently bound to a different channel
        for b in &self.bindings {
            if b.expires_at_ms > now_ms {
                if b.channel == channel && b.peer != peer {
                    return Err(400);
                }
                if b.peer == peer && b.channel != channel {
                    return Err(400);
                }
            }
        }

        let exp = now_ms + CHANNEL_LIFETIME_MS;
        self.install_permission(peer.ip, now_ms);

        for b in &mut self.bindings {
            if b.channel == channel && b.peer == peer {
                b.expires_at_ms = exp;
                return Ok(());
            }
        }
        self.bindings.push(ChannelBinding {
            channel,
            peer,
            expires_at_ms: exp,
        });
        Ok(())
    }

    pub fn lookup_peer(&self, channel: u16, now_ms: u64) -> Option<SocketAddr> {
        self.bindings
            .iter()
            .find(|b| b.channel == channel && b.expires_at_ms > now_ms)
            .map(|b| b.peer)
    }

    pub fn lookup_channel(&self, peer: SocketAddr, now_ms: u64) -> Option<u16> {
        self.bindings
            .iter()
            .find(|b| b.peer == peer && b.expires_at_ms > now_ms)
            .map(|b| b.channel)
    }

    pub fn expire(&mut self, now_ms: u64) -> (usize, usize) {
        let p_before = self.permissions.len();
        self.permissions.retain(|p| p.expires_at_ms > now_ms);
        let b_before = self.bindings.len();
        self.bindings.retain(|b| b.expires_at_ms > now_ms);
        (p_before - self.permissions.len(), b_before - self.bindings.len())
    }
}
