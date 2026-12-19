const std = @import("std");
const replay = @import("replay.zig");

pub const MAX_PEERS: usize = 16;
pub const INDEX_SLOTS: usize = 64;

pub const PeerSession = struct {
    peer_id: u32 = 0,
    local_index: u32 = 0,
    remote_index: u32 = 0,
    static_priv: [32]u8 = @splat(0),
    static_pub: [32]u8 = @splat(0),
    remote_static_pub: [32]u8 = @splat(0),
    psk: [32]u8 = @splat(0),
    send_key: [32]u8 = @splat(0),
    recv_key: [32]u8 = @splat(0),
    cookie: [16]u8 = @splat(0),
    has_cookie: bool = false,
    send_counter: u64 = 0,
    handshake_complete: bool = false,
    window: replay.ReplayWindow = replay.ReplayWindow.init(),
    rx_bytes: u64 = 0,
};

const IndexSlot = struct {
    local_index: u32 = 0,
    peer_slot: u16 = 0,
    occupied: bool = false,
};

pub const PeerTable = struct {
    peers: [MAX_PEERS]PeerSession = @splat(.{}),
    peer_count: usize = 0,
    index_map: [INDEX_SLOTS]IndexSlot = @splat(.{}),

    pub fn init() PeerTable {
        return .{};
    }

    fn hashIndex(idx: u32) usize {
        var x = idx *% 0x9E3779B1;
        x ^= x >> 16;
        return x & (INDEX_SLOTS - 1);
    }

    pub fn addPeer(self: *PeerTable, session: PeerSession) ?usize {
        if (self.peer_count >= MAX_PEERS) return null;
        const slot = self.peer_count;
        self.peers[slot] = session;
        self.peer_count += 1;
        self.registerIndex(session.local_index, @intCast(slot));
        return slot;
    }

    pub fn registerIndex(self: *PeerTable, local_index: u32, peer_slot: u16) void {
        var pos = hashIndex(local_index);
        for (0..INDEX_SLOTS) |_| {
            if (!self.index_map[pos].occupied or self.index_map[pos].local_index == local_index) {
                self.index_map[pos] = .{
                    .local_index = local_index,
                    .peer_slot = peer_slot,
                    .occupied = true,
                };
                return;
            }
            pos = (pos + 1) & (INDEX_SLOTS - 1);
        }
    }

    pub fn findByIndex(self: *PeerTable, local_index: u32) ?*PeerSession {
        var pos = hashIndex(local_index);
        for (0..INDEX_SLOTS) |_| {
            const slot = self.index_map[pos];
            if (!slot.occupied) return null;
            if (slot.local_index == local_index) {
                return &self.peers[slot.peer_slot];
            }
            pos = (pos + 1) & (INDEX_SLOTS - 1);
        }
        return null;
    }

    pub fn findByRemoteStatic(self: *PeerTable, pubkey: *const [32]u8) ?*PeerSession {
        const target: @Vector(16, u8) = @bitCast(pubkey[0..16].*);
        const target2: @Vector(16, u8) = @bitCast(pubkey[16..32].*);
        for (0..self.peer_count) |i| {
            const p0: @Vector(16, u8) = @bitCast(self.peers[i].remote_static_pub[0..16].*);
            const p1: @Vector(16, u8) = @bitCast(self.peers[i].remote_static_pub[16..32].*);
            if (@reduce(.And, target == p0) and @reduce(.And, target2 == p1)) {
                return &self.peers[i];
            }
        }
        return null;
    }
};
