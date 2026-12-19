module frame_codec;

import wire_primitives;
import field_table;

extern(C) @nogc nothrow:

enum ubyte FRAME_METHOD    = 1;
enum ubyte FRAME_HEADER    = 2;
enum ubyte FRAME_BODY      = 3;
enum ubyte FRAME_HEARTBEAT = 8;
enum ubyte FRAME_END       = 0xCE;

enum ushort CLASS_CONNECTION = 10;
enum ushort CLASS_CHANNEL    = 20;
enum ushort CLASS_EXCHANGE   = 40;
enum ushort CLASS_QUEUE      = 50;
enum ushort CLASS_BASIC      = 60;

enum int MAX_CHANNELS = 16;
enum int FRAME_BUF_CAP = 8192;

enum ChannelStatus : ubyte {
    Closed = 0,
    Open = 1,
    FlowPaused = 2
}

enum AssemblyPhase : ubyte {
    ExpectMethod = 0,
    ExpectHeader = 1,
    ExpectBody   = 2
}

struct AmqpChannel {
    ChannelStatus status;
    AssemblyPhase phase;

    // Credit-flow accounting
    ushort prefetch_count;
    uint prefetch_bytes;
    uint inflight_count;
    uint inflight_bytes;
    uint max_inflight_seen;
    uint acked_count;
    uint nacked_count;
    uint delivered_count;

    // In-progress message assembly
    ushort active_class;
    ushort active_method;
    ulong active_delivery_tag;
    ulong expected_body_size;
    ulong received_body_size;
    ulong msg_digest;
    uint header_prop_flags;
    ubyte delivery_mode;
    ubyte priority;
}

struct AmqpDemux {
    bool proto_header_seen;
    bool connection_open;
    uint frame_max;
    uint heartbeat_count;
    uint method_frames;
    uint header_frames;
    uint body_frames;
    uint completed_messages;
    ulong total_body_bytes;
    ulong global_digest;
    FieldTableStats ft_stats;

    AmqpChannel[MAX_CHANNELS] channels;

    // Streaming partial-frame staging buffer
    ubyte[FRAME_BUF_CAP] rx_buf;
    size_t rx_len;
}

void amqp_demux_init(AmqpDemux* d) {
    memset(d, 0, AmqpDemux.sizeof);
    d.global_digest = 0xcbf29ce484222325UL;
    d.ft_stats.digest = 0xcbf29ce484222325UL;
    d.frame_max = 4096;
}

void amqp_emit_frame(WireWriter* w, ubyte ftype, ushort channel, const(ubyte)* payload, uint len) {
    w.put_u8(ftype);
    w.put_u16(channel);
    w.put_u32(len);
    w.put_bytes(payload, len);
    w.put_u8(FRAME_END);
}

private bool parse_shortstr(const(ubyte)* p, size_t len, ref size_t pos, ref ulong digest) {
    if (pos + 1 > len) return false;
    ubyte n = p[pos++];
    if (pos + n > len) return false;
    digest = fnv1a64_bytes(digest, p + pos, n);
    pos += n;
    return true;
}

private bool handle_method_frame(AmqpDemux* d, ushort ch_id, const(ubyte)* p, size_t len) {
    if (len < 4) return false;
    ushort cls = read_u16_be(p);
    ushort mth = read_u16_be(p + 2);
    size_t pos = 4;

    d.method_frames++;
    d.global_digest = fnv1a64_u64(d.global_digest, (cast(ulong)ch_id << 32) | (cast(ulong)cls << 16) | mth);

    if (ch_id >= MAX_CHANNELS) return false;
    AmqpChannel* ch = &d.channels[ch_id];

    if (cls == CLASS_CONNECTION) {
        if (mth == 10) {
            // Connection.Start: version-major, version-minor, server-properties table, mechanisms, locales
            if (pos + 2 > len) return false;
            pos += 2;
            if (!ft_decode_table(p, len, pos, 0, &d.ft_stats)) return false;
        } else if (mth == 30) {
            // Connection.Tune: channel_max, frame_max, heartbeat
            if (pos + 8 > len) return false;
            uint fmax = read_u32_be(p + 2);
            if (fmax > 0) d.frame_max = fmax;
        } else if (mth == 40) {
            d.connection_open = true;
        }
        return true;
    }

    if (cls == CLASS_CHANNEL) {
        if (mth == 10) {
            ch.status = ChannelStatus.Open;
            ch.phase = AssemblyPhase.ExpectMethod;
        } else if (mth == 20) {
            // Channel.Flow(active: bit)
            if (pos + 1 > len) return false;
            bool active = (p[pos] & 1) != 0;
            ch.status = active ? ChannelStatus.Open : ChannelStatus.FlowPaused;
        } else if (mth == 40) {
            ch.status = ChannelStatus.Closed;
        }
        return true;
    }

    if (cls == CLASS_EXCHANGE || cls == CLASS_QUEUE) {
        // Skip ticket(u16) + name(shortstr) + ... scan any trailing field-table when Declare
        if (pos + 2 > len) return false;
        pos += 2;
        if (!parse_shortstr(p, len, pos, d.global_digest)) return false;
        if (cls == CLASS_QUEUE && mth == 10) {
            // Queue.Declare: passive/durable/exclusive/auto-delete/no-wait bits (1 byte) + arguments table
            if (pos + 1 > len) return false;
            pos += 1;
            if (!ft_decode_table(p, len, pos, 0, &d.ft_stats)) return false;
        }
        return true;
    }

    if (cls == CLASS_BASIC) {
        if (mth == 10) {
            // Basic.Qos: prefetch-size(u32), prefetch-count(u16), global(bit)
            if (pos + 7 > len) return false;
            ch.prefetch_bytes = read_u32_be(p + pos);
            ch.prefetch_count = read_u16_be(p + pos + 4);
            return true;
        } else if (mth == 40 || mth == 60) {
            // Basic.Publish(40) or Basic.Deliver(60) starts content assembly
            if (ch.phase != AssemblyPhase.ExpectMethod) return false;
            ch.active_class = cls;
            ch.active_method = mth;
            ch.msg_digest = 0xcbf29ce484222325UL;
            if (mth == 60) {
                // consumer-tag, delivery-tag(u64), redelivered(bit), exchange, routing-key
                if (!parse_shortstr(p, len, pos, ch.msg_digest)) return false;
                if (pos + 9 > len) return false;
                ch.active_delivery_tag = read_u64_be(p + pos);
                pos += 8;
                ubyte redel = p[pos++];
                ch.msg_digest = fnv1a64_u64(ch.msg_digest, redel);
                if (!parse_shortstr(p, len, pos, ch.msg_digest)) return false;
                if (!parse_shortstr(p, len, pos, ch.msg_digest)) return false;
            } else {
                // ticket(u16), exchange, routing-key, flags
                if (pos + 2 > len) return false;
                pos += 2;
                if (!parse_shortstr(p, len, pos, ch.msg_digest)) return false;
                if (!parse_shortstr(p, len, pos, ch.msg_digest)) return false;
            }
            ch.phase = AssemblyPhase.ExpectHeader;
            return true;
        } else if (mth == 80 || mth == 120) {
            // Basic.Ack(80) / Basic.Nack(120): delivery-tag(u64), multiple(bit) -> replenish credit
            if (pos + 9 > len) return false;
            ulong dtag = read_u64_be(p + pos);
            bool multiple = (p[pos + 8] & 1) != 0;
            uint release_cnt = multiple ? ch.inflight_count : (ch.inflight_count > 0 ? 1u : 0u);
            if (release_cnt > ch.inflight_count) release_cnt = ch.inflight_count;
            uint release_bytes = (ch.inflight_count > 0) ? (ch.inflight_bytes * release_cnt) / ch.inflight_count : 0;
            ch.inflight_count -= release_cnt;
            ch.inflight_bytes -= release_bytes;
            if (mth == 80) ch.acked_count += release_cnt;
            else ch.nacked_count += release_cnt;
            d.global_digest = fnv1a64_u64(d.global_digest, dtag);
            return true;
        }
        return true;
    }

    return true;
}

private bool handle_header_frame(AmqpDemux* d, ushort ch_id, const(ubyte)* p, size_t len) {
    if (ch_id >= MAX_CHANNELS || len < 14) return false;
    AmqpChannel* ch = &d.channels[ch_id];
    if (ch.phase != AssemblyPhase.ExpectHeader) return false;

    ushort cls = read_u16_be(p);
    // weight = p[2..4]
    ulong body_size = read_u64_be(p + 4);
    ushort pflags = read_u16_be(p + 12);
    if (cls != ch.active_class) return false;

    size_t pos = 14;
    ch.expected_body_size = body_size;
    ch.received_body_size = 0;
    ch.header_prop_flags = pflags;

    // Decode standard Basic properties by bitmask (MSB = bit 15)
    if (pflags & 0x8000) { if (!parse_shortstr(p, len, pos, ch.msg_digest)) return false; } // content-type
    if (pflags & 0x4000) { if (!parse_shortstr(p, len, pos, ch.msg_digest)) return false; } // content-encoding
    if (pflags & 0x2000) { if (!ft_decode_table(p, len, pos, 0, &d.ft_stats)) return false; } // headers
    if (pflags & 0x1000) { if (pos + 1 > len) return false; ch.delivery_mode = p[pos++]; }
    if (pflags & 0x0800) { if (pos + 1 > len) return false; ch.priority = p[pos++]; }
    if (pflags & 0x0400) { if (!parse_shortstr(p, len, pos, ch.msg_digest)) return false; } // correlation-id
    if (pflags & 0x0200) { if (!parse_shortstr(p, len, pos, ch.msg_digest)) return false; } // reply-to
    if (pflags & 0x0100) { if (!parse_shortstr(p, len, pos, ch.msg_digest)) return false; } // expiration
    if (pflags & 0x0080) { if (!parse_shortstr(p, len, pos, ch.msg_digest)) return false; } // message-id
    if (pflags & 0x0040) { if (pos + 8 > len) return false; ch.msg_digest = fnv1a64_u64(ch.msg_digest, read_u64_be(p + pos)); pos += 8; }

    d.header_frames++;

    // Charge credit-flow window on message header arrival
    ch.inflight_count++;
    ch.inflight_bytes += cast(uint)body_size;
    if (ch.inflight_count > ch.max_inflight_seen) {
        ch.max_inflight_seen = ch.inflight_count;
    }

    if (body_size == 0) {
        ch.delivered_count++;
        d.completed_messages++;
        d.global_digest = fnv1a64_u64(d.global_digest, ch.msg_digest);
        ch.phase = AssemblyPhase.ExpectMethod;
    } else {
        ch.phase = AssemblyPhase.ExpectBody;
    }
    return true;
}

private bool handle_body_frame(AmqpDemux* d, ushort ch_id, const(ubyte)* p, size_t len) {
    if (ch_id >= MAX_CHANNELS) return false;
    AmqpChannel* ch = &d.channels[ch_id];
    if (ch.phase != AssemblyPhase.ExpectBody) return false;

    ch.msg_digest = fnv1a64_bytes(ch.msg_digest, p, len);
    ch.received_body_size += len;
    d.total_body_bytes += len;
    d.body_frames++;

    if (ch.received_body_size > ch.expected_body_size) return false;
    if (ch.received_body_size == ch.expected_body_size) {
        ch.delivered_count++;
        d.completed_messages++;
        d.global_digest = fnv1a64_u64(d.global_digest, ch.msg_digest ^ ch.received_body_size);
        ch.phase = AssemblyPhase.ExpectMethod;
    }
    return true;
}

bool amqp_feed_bytes(AmqpDemux* d, const(ubyte)* chunk, size_t len) {
    size_t offset = 0;
    while (offset < len) {
        size_t space = FRAME_BUF_CAP - d.rx_len;
        if (space == 0) return false;
        size_t take = len - offset;
        if (take > space) take = space;
        memcpy(d.rx_buf.ptr + d.rx_len, chunk + offset, take);
        d.rx_len += take;
        offset += take;

        // Parse as many complete items from rx_buf as possible
        size_t consumed = 0;
        while (true) {
            size_t avail = d.rx_len - consumed;
            if (!d.proto_header_seen) {
                if (avail < 8) break;
                const(ubyte)* hdr = d.rx_buf.ptr + consumed;
                if (hdr[0] != 'A' || hdr[1] != 'M' || hdr[2] != 'Q' || hdr[3] != 'P' ||
                    hdr[4] != 0 || hdr[5] != 0 || hdr[6] != 9 || hdr[7] != 1) {
                    return false;
                }
                d.proto_header_seen = true;
                consumed += 8;
                continue;
            }

            if (avail < 7) break;
            const(ubyte)* fh = d.rx_buf.ptr + consumed;
            ubyte ftype = fh[0];
            ushort ch_id = read_u16_be(fh + 1);
            uint plen = read_u32_be(fh + 3);
            if (plen + 8 > FRAME_BUF_CAP) return false;
            if (avail < 8 + plen) break;

            if (fh[7 + plen] != FRAME_END) return false;
            const(ubyte)* payload = fh + 7;

            bool ok = true;
            if (ftype == FRAME_METHOD) ok = handle_method_frame(d, ch_id, payload, plen);
            else if (ftype == FRAME_HEADER) ok = handle_header_frame(d, ch_id, payload, plen);
            else if (ftype == FRAME_BODY) ok = handle_body_frame(d, ch_id, payload, plen);
            else if (ftype == FRAME_HEARTBEAT) {
                if (ch_id != 0 || plen != 0) ok = false;
                d.heartbeat_count++;
            } else {
                ok = false;
            }
            if (!ok) return false;
            consumed += 8 + plen;
        }

        if (consumed > 0) {
            size_t rem = d.rx_len - consumed;
            if (rem > 0) {
                memmove(d.rx_buf.ptr, d.rx_buf.ptr + consumed, rem);
            }
            d.rx_len = rem;
        }
    }
    return true;
}
