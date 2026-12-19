use alloc::vec::Vec;
use crate::channel::{decode_channel_data, encode_channel_data, is_channel_data, ChannelTable};
use crate::stun::{
    compute_long_term_key, IpAddr, SocketAddr, StunAttr, StunMessage, MSG_ALLOCATE_ERR,
    MSG_ALLOCATE_OK, MSG_ALLOCATE_REQ, MSG_CHANNEL_BIND_ERR, MSG_CHANNEL_BIND_OK,
    MSG_CHANNEL_BIND_REQ, MSG_CREATE_PERM_ERR, MSG_CREATE_PERM_OK, MSG_CREATE_PERM_REQ,
    MSG_DATA_IND, MSG_REFRESH_ERR, MSG_REFRESH_OK, MSG_REFRESH_REQ, MSG_SEND_IND, PROTO_UDP,
};

pub const DEFAULT_ALLOC_LIFETIME_SEC: u32 = 600;
pub const MAX_ALLOC_LIFETIME_SEC: u32 = 3600;
#[allow(dead_code)]
pub const NONCE_LIFETIME_MS: u64 = 900_000;

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub struct FiveTuple {
    pub client: SocketAddr,
    pub server: SocketAddr,
    pub proto: u8,
}

#[derive(Clone, Debug)]
pub struct Allocation {
    pub tuple: FiveTuple,
    pub relay_addr: SocketAddr,
    #[allow(dead_code)]
    pub username: Vec<u8>,
    #[allow(dead_code)]
    pub key: [u8; 16],
    pub expires_at_ms: u64,
    pub channels: ChannelTable,
}

#[derive(Clone, Debug)]
pub struct ReservedPort {
    pub token: [u8; 8],
    pub relay_addr: SocketAddr,
    pub expires_at_ms: u64,
}

#[derive(Clone, Debug)]
pub struct Credential {
    pub username: Vec<u8>,
    pub key: [u8; 16],
}

#[derive(Clone, Debug)]
pub enum RelayAction {
    ToClient(#[allow(dead_code)] FiveTuple, Vec<u8>),
    ToPeer {
        #[allow(dead_code)]
        from_relay: SocketAddr,
        #[allow(dead_code)]
        to_peer: SocketAddr,
        payload: Vec<u8>,
    },
}

#[derive(Default, Clone, Debug)]
pub struct TurnStats {
    pub allocations_created: u64,
    pub allocations_refreshed: u64,
    pub allocations_deleted: u64,
    pub allocations_expired: u64,
    pub auth_challenges: u64,
    pub stale_nonces: u64,
    pub permissions_installed: u64,
    pub channels_bound: u64,
    pub send_indications: u64,
    pub data_indications: u64,
    pub channel_data_rx: u64,
    pub channel_data_tx: u64,
    pub permission_drops: u64,
    pub integrity_verified: u64,
    pub fingerprint_verified: u64,
}

pub struct TurnServer {
    pub realm: Vec<u8>,
    pub relay_ip_v4: IpAddr,
    pub relay_ip_v6: IpAddr,
    pub next_even_port: u16,
    pub next_token_seq: u64,
    pub active_nonce: Vec<u8>,
    pub prev_nonce: Vec<u8>,
    pub nonce_rotated_at_ms: u64,
    pub credentials: Vec<Credential>,
    pub allocations: Vec<Allocation>,
    pub reservations: Vec<ReservedPort>,
    pub stats: TurnStats,
}

impl TurnServer {
    pub fn new(realm: &[u8], relay_ip_v4: [u8; 4], relay_ip_v6: [u8; 16]) -> Self {
        Self {
            realm: realm.to_vec(),
            relay_ip_v4: IpAddr::V4(relay_ip_v4),
            relay_ip_v6: IpAddr::V6(relay_ip_v6),
            next_even_port: 49152,
            next_token_seq: 1,
            active_nonce: b"nonce-epoch-0001".to_vec(),
            prev_nonce: Vec::new(),
            nonce_rotated_at_ms: 0,
            credentials: Vec::new(),
            allocations: Vec::new(),
            reservations: Vec::new(),
            stats: TurnStats::default(),
        }
    }

    pub fn add_user(&mut self, username: &[u8], password: &[u8]) {
        let key = compute_long_term_key(username, &self.realm, password);
        self.credentials.push(Credential {
            username: username.to_vec(),
            key,
        });
    }

    pub fn rotate_nonce(&mut self, now_ms: u64, new_nonce: &[u8]) {
        self.prev_nonce = core::mem::replace(&mut self.active_nonce, new_nonce.to_vec());
        self.nonce_rotated_at_ms = now_ms;
    }

    fn find_key(&self, username: &[u8]) -> Option<[u8; 16]> {
        self.credentials
            .iter()
            .find(|c| c.username.as_slice() == username)
            .map(|c| c.key)
    }

    fn find_alloc_idx(&self, tuple: FiveTuple) -> Option<usize> {
        self.allocations.iter().position(|a| a.tuple == tuple)
    }

    fn find_alloc_by_relay(&self, relay_addr: SocketAddr) -> Option<usize> {
        self.allocations
            .iter()
            .position(|a| a.relay_addr == relay_addr)
    }

    fn port_in_use(&self, port: u16) -> bool {
        self.allocations.iter().any(|a| a.relay_addr.port == port)
            || self.reservations.iter().any(|r| r.relay_addr.port == port)
    }

    fn alloc_relay_port(&mut self, need_even: bool) -> Option<u16> {
        let mut p = self.next_even_port;
        for _ in 0..4096 {
            if p >= 65530 {
                p = 49152;
            }
            if need_even {
                if (p & 1) == 0 && !self.port_in_use(p) && !self.port_in_use(p + 1) {
                    self.next_even_port = p + 2;
                    return Some(p);
                }
                p += 2;
            } else if !self.port_in_use(p) {
                self.next_even_port = p + 1;
                return Some(p);
            } else {
                p += 1;
            }
        }
        None
    }

    fn build_error_response(
        &self,
        req: &StunMessage,
        err_type: u16,
        code: u16,
        reason: &[u8],
        include_realm_nonce: bool,
        key: Option<&[u8]>,
    ) -> Vec<u8> {
        let mut resp = StunMessage::new(err_type, req.txn_id);
        resp.attrs.push(StunAttr::ErrorCode {
            code,
            reason: reason.to_vec(),
        });
        if include_realm_nonce {
            resp.attrs.push(StunAttr::Realm(self.realm.clone()));
            resp.attrs.push(StunAttr::Nonce(self.active_nonce.clone()));
        }
        resp.encode(key, true)
    }

    fn authenticate_request(
        &mut self,
        req: &StunMessage,
        raw: &[u8],
        err_type: u16,
        now_ms: u64,
    ) -> Result<([u8; 16], Vec<u8>), Vec<u8>> {
        let Some(user) = req.username() else {
            self.stats.auth_challenges += 1;
            return Err(self.build_error_response(
                req,
                err_type,
                401,
                b"Unauthorized",
                true,
                None,
            ));
        };
        let Some(realm) = req.realm() else {
            self.stats.auth_challenges += 1;
            return Err(self.build_error_response(
                req,
                err_type,
                401,
                b"Unauthorized",
                true,
                None,
            ));
        };
        let Some(nonce) = req.nonce() else {
            self.stats.auth_challenges += 1;
            return Err(self.build_error_response(
                req,
                err_type,
                401,
                b"Unauthorized",
                true,
                None,
            ));
        };
        if realm != self.realm.as_slice() {
            return Err(self.build_error_response(
                req,
                err_type,
                401,
                b"Invalid Realm",
                true,
                None,
            ));
        }
        let nonce_ok = nonce == self.active_nonce.as_slice()
            || (!self.prev_nonce.is_empty()
                && nonce == self.prev_nonce.as_slice()
                && now_ms.saturating_sub(self.nonce_rotated_at_ms) <= 60_000);
        if !nonce_ok {
            self.stats.stale_nonces += 1;
            return Err(self.build_error_response(
                req,
                err_type,
                438,
                b"Stale Nonce",
                true,
                None,
            ));
        }
        let Some(key) = self.find_key(user) else {
            return Err(self.build_error_response(
                req,
                err_type,
                401,
                b"Unknown User",
                true,
                None,
            ));
        };
        let Some(decoded) = StunMessage::decode(raw, Some(&key)) else {
            return Err(self.build_error_response(req, err_type, 400, b"Bad Request", false, None));
        };
        if decoded.integrity_valid != Some(true) {
            return Err(self.build_error_response(
                req,
                err_type,
                401,
                b"Integrity Mismatch",
                true,
                None,
            ));
        }
        self.stats.integrity_verified += 1;
        Ok((key, user.to_vec()))
    }

    pub fn handle_client_packet(
        &mut self,
        now_ms: u64,
        tuple: FiveTuple,
        pkt: &[u8],
    ) -> Vec<RelayAction> {
        let mut actions = Vec::new();
        if is_channel_data(pkt) {
            if let Some(frame) = decode_channel_data(pkt) {
                if let Some(idx) = self.find_alloc_idx(tuple) {
                    if self.allocations[idx].expires_at_ms > now_ms {
                        let relay = self.allocations[idx].relay_addr;
                        if let Some(peer) =
                            self.allocations[idx].channels.lookup_peer(frame.channel, now_ms)
                        {
                            self.stats.channel_data_rx += 1;
                            actions.push(RelayAction::ToPeer {
                                from_relay: relay,
                                to_peer: peer,
                                payload: frame.payload.to_vec(),
                            });
                        }
                    }
                }
            }
            return actions;
        }

        let Some(req) = StunMessage::decode(pkt, None) else {
            return actions;
        };
        if req.fingerprint_valid == Some(true) {
            self.stats.fingerprint_verified += 1;
        } else if req.fingerprint_valid == Some(false) {
            return actions;
        }

        match req.msg_type {
            MSG_ALLOCATE_REQ => {
                let (key, user) = match self.authenticate_request(&req, pkt, MSG_ALLOCATE_ERR, now_ms) {
                    Ok(v) => v,
                    Err(err_pkt) => {
                        actions.push(RelayAction::ToClient(tuple, err_pkt));
                        return actions;
                    }
                };
                if self.find_alloc_idx(tuple).is_some() {
                    actions.push(RelayAction::ToClient(
                        tuple,
                        self.build_error_response(
                            &req,
                            MSG_ALLOCATE_ERR,
                            437,
                            b"Allocation Mismatch",
                            false,
                            Some(&key),
                        ),
                    ));
                    return actions;
                }
                if req.requested_transport() != Some(PROTO_UDP) {
                    actions.push(RelayAction::ToClient(
                        tuple,
                        self.build_error_response(
                            &req,
                            MSG_ALLOCATE_ERR,
                            442,
                            b"Unsupported Transport Protocol",
                            false,
                            Some(&key),
                        ),
                    ));
                    return actions;
                }

                let relay_ip = match tuple.server.ip {
                    IpAddr::V4(_) => self.relay_ip_v4,
                    IpAddr::V6(_) => self.relay_ip_v6,
                };

                let mut res_token_out: Option<[u8; 8]> = None;
                let relay_addr = if let Some(tok) = req.reservation_token() {
                    if let Some(pos) = self
                        .reservations
                        .iter()
                        .position(|r| r.token == tok && r.expires_at_ms > now_ms)
                    {
                        let r = self.reservations.remove(pos);
                        r.relay_addr
                    } else {
                        actions.push(RelayAction::ToClient(
                            tuple,
                            self.build_error_response(
                                &req,
                                MSG_ALLOCATE_ERR,
                                508,
                                b"Insufficient Capacity",
                                false,
                                Some(&key),
                            ),
                        ));
                        return actions;
                    }
                } else {
                    let need_even = req.even_port().unwrap_or(false);
                    let Some(port) = self.alloc_relay_port(need_even) else {
                        actions.push(RelayAction::ToClient(
                            tuple,
                            self.build_error_response(
                                &req,
                                MSG_ALLOCATE_ERR,
                                508,
                                b"Insufficient Capacity",
                                false,
                                Some(&key),
                            ),
                        ));
                        return actions;
                    };
                    if need_even {
                        let mut tok = [0u8; 8];
                        tok.copy_from_slice(&self.next_token_seq.to_le_bytes());
                        self.next_token_seq += 1;
                        self.reservations.push(ReservedPort {
                            token: tok,
                            relay_addr: SocketAddr {
                                ip: relay_ip,
                                port: port + 1,
                            },
                            expires_at_ms: now_ms + 30_000,
                        });
                        res_token_out = Some(tok);
                    }
                    SocketAddr { ip: relay_ip, port }
                };

                let lifetime_sec = req
                    .lifetime()
                    .unwrap_or(DEFAULT_ALLOC_LIFETIME_SEC)
                    .clamp(60, MAX_ALLOC_LIFETIME_SEC);
                self.allocations.push(Allocation {
                    tuple,
                    relay_addr,
                    username: user,
                    key,
                    expires_at_ms: now_ms + (lifetime_sec as u64) * 1000,
                    channels: ChannelTable::default(),
                });
                self.stats.allocations_created += 1;

                let mut resp = StunMessage::new(MSG_ALLOCATE_OK, req.txn_id);
                resp.attrs.push(StunAttr::XorRelayedAddr(relay_addr));
                resp.attrs.push(StunAttr::Lifetime(lifetime_sec));
                resp.attrs.push(StunAttr::XorMappedAddr(tuple.client));
                if let Some(tok) = res_token_out {
                    resp.attrs.push(StunAttr::ReservationToken(tok));
                }
                actions.push(RelayAction::ToClient(tuple, resp.encode(Some(&key), true)));
            }

            MSG_REFRESH_REQ => {
                let (key, _) = match self.authenticate_request(&req, pkt, MSG_REFRESH_ERR, now_ms) {
                    Ok(v) => v,
                    Err(err_pkt) => {
                        actions.push(RelayAction::ToClient(tuple, err_pkt));
                        return actions;
                    }
                };
                let Some(idx) = self.find_alloc_idx(tuple) else {
                    actions.push(RelayAction::ToClient(
                        tuple,
                        self.build_error_response(
                            &req,
                            MSG_REFRESH_ERR,
                            437,
                            b"Allocation Mismatch",
                            false,
                            Some(&key),
                        ),
                    ));
                    return actions;
                };
                let req_life = req.lifetime().unwrap_or(DEFAULT_ALLOC_LIFETIME_SEC);
                let granted = if req_life == 0 {
                    self.allocations.remove(idx);
                    self.stats.allocations_deleted += 1;
                    0
                } else {
                    let clamped = req_life.clamp(60, MAX_ALLOC_LIFETIME_SEC);
                    self.allocations[idx].expires_at_ms = now_ms + (clamped as u64) * 1000;
                    self.stats.allocations_refreshed += 1;
                    clamped
                };
                let mut resp = StunMessage::new(MSG_REFRESH_OK, req.txn_id);
                resp.attrs.push(StunAttr::Lifetime(granted));
                actions.push(RelayAction::ToClient(tuple, resp.encode(Some(&key), true)));
            }

            MSG_CREATE_PERM_REQ => {
                let (key, _) = match self.authenticate_request(&req, pkt, MSG_CREATE_PERM_ERR, now_ms) {
                    Ok(v) => v,
                    Err(err_pkt) => {
                        actions.push(RelayAction::ToClient(tuple, err_pkt));
                        return actions;
                    }
                };
                let Some(idx) = self.find_alloc_idx(tuple) else {
                    actions.push(RelayAction::ToClient(
                        tuple,
                        self.build_error_response(
                            &req,
                            MSG_CREATE_PERM_ERR,
                            437,
                            b"Allocation Mismatch",
                            false,
                            Some(&key),
                        ),
                    ));
                    return actions;
                };
                let peers = req.xor_peer_addrs();
                if peers.is_empty() {
                    actions.push(RelayAction::ToClient(
                        tuple,
                        self.build_error_response(
                            &req,
                            MSG_CREATE_PERM_ERR,
                            400,
                            b"Missing XOR-PEER-ADDRESS",
                            false,
                            Some(&key),
                        ),
                    ));
                    return actions;
                }
                for p in peers {
                    self.allocations[idx].channels.install_permission(p.ip, now_ms);
                    self.stats.permissions_installed += 1;
                }
                let resp = StunMessage::new(MSG_CREATE_PERM_OK, req.txn_id);
                actions.push(RelayAction::ToClient(tuple, resp.encode(Some(&key), true)));
            }

            MSG_CHANNEL_BIND_REQ => {
                let (key, _) = match self.authenticate_request(&req, pkt, MSG_CHANNEL_BIND_ERR, now_ms) {
                    Ok(v) => v,
                    Err(err_pkt) => {
                        actions.push(RelayAction::ToClient(tuple, err_pkt));
                        return actions;
                    }
                };
                let Some(idx) = self.find_alloc_idx(tuple) else {
                    actions.push(RelayAction::ToClient(
                        tuple,
                        self.build_error_response(
                            &req,
                            MSG_CHANNEL_BIND_ERR,
                            437,
                            b"Allocation Mismatch",
                            false,
                            Some(&key),
                        ),
                    ));
                    return actions;
                };
                let Some(ch) = req.channel_number() else {
                    actions.push(RelayAction::ToClient(
                        tuple,
                        self.build_error_response(
                            &req,
                            MSG_CHANNEL_BIND_ERR,
                            400,
                            b"Missing CHANNEL-NUMBER",
                            false,
                            Some(&key),
                        ),
                    ));
                    return actions;
                };
                let peers = req.xor_peer_addrs();
                let Some(peer) = peers.first().copied() else {
                    actions.push(RelayAction::ToClient(
                        tuple,
                        self.build_error_response(
                            &req,
                            MSG_CHANNEL_BIND_ERR,
                            400,
                            b"Missing XOR-PEER-ADDRESS",
                            false,
                            Some(&key),
                        ),
                    ));
                    return actions;
                };
                match self.allocations[idx].channels.bind_channel(ch, peer, now_ms) {
                    Ok(()) => {
                        self.stats.channels_bound += 1;
                        let resp = StunMessage::new(MSG_CHANNEL_BIND_OK, req.txn_id);
                        actions.push(RelayAction::ToClient(tuple, resp.encode(Some(&key), true)));
                    }
                    Err(code) => {
                        actions.push(RelayAction::ToClient(
                            tuple,
                            self.build_error_response(
                                &req,
                                MSG_CHANNEL_BIND_ERR,
                                code,
                                b"Channel Conflict",
                                false,
                                Some(&key),
                            ),
                        ));
                    }
                }
            }

            MSG_SEND_IND => {
                if let Some(idx) = self.find_alloc_idx(tuple) {
                    if self.allocations[idx].expires_at_ms > now_ms {
                        let peers = req.xor_peer_addrs();
                        if let (Some(&peer), Some(data)) = (peers.first(), req.data()) {
                            if self.allocations[idx].channels.has_permission(peer.ip, now_ms) {
                                self.stats.send_indications += 1;
                                actions.push(RelayAction::ToPeer {
                                    from_relay: self.allocations[idx].relay_addr,
                                    to_peer: peer,
                                    payload: data.to_vec(),
                                });
                            } else {
                                self.stats.permission_drops += 1;
                            }
                        }
                    }
                }
            }

            _ => {}
        }
        actions
    }

    pub fn handle_peer_datagram(
        &mut self,
        now_ms: u64,
        relay_addr: SocketAddr,
        peer_addr: SocketAddr,
        payload: &[u8],
    ) -> Option<RelayAction> {
        let idx = self.find_alloc_by_relay(relay_addr)?;
        let alloc = &self.allocations[idx];
        if alloc.expires_at_ms <= now_ms {
            return None;
        }
        if !alloc.channels.has_permission(peer_addr.ip, now_ms) {
            self.stats.permission_drops += 1;
            return None;
        }
        if let Some(ch) = alloc.channels.lookup_channel(peer_addr, now_ms) {
            self.stats.channel_data_tx += 1;
            let frame = encode_channel_data(ch, payload, false);
            return Some(RelayAction::ToClient(alloc.tuple, frame));
        }

        // Otherwise wrap in TURN Data Indication (0x0017)
        let mut txn = [0u8; 12];
        let tag = (now_ms ^ (payload.len() as u64)).to_le_bytes();
        txn[0..8].copy_from_slice(&tag);
        let mut ind = StunMessage::new(MSG_DATA_IND, txn);
        ind.attrs.push(StunAttr::XorPeerAddr(peer_addr));
        ind.attrs.push(StunAttr::Data(payload.to_vec()));
        self.stats.data_indications += 1;
        Some(RelayAction::ToClient(alloc.tuple, ind.encode(None, true)))
    }

    pub fn gc_expired(&mut self, now_ms: u64) {
        let before = self.allocations.len();
        self.allocations.retain(|a| a.expires_at_ms > now_ms);
        self.stats.allocations_expired += (before - self.allocations.len()) as u64;
        for a in &mut self.allocations {
            a.channels.expire(now_ms);
        }
        self.reservations.retain(|r| r.expires_at_ms > now_ms);
    }
}
