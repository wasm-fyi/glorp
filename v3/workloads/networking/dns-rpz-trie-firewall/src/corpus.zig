const std = @import("std");
const rpz = @import("rpz.zig");
const trie_mod = @import("trie.zig");
const cidr_mod = @import("cidr.zig");

const TLDS = [_][]const u8{
    "com", "net", "org", "io", "xyz", "top", "info", "biz",
    "ru",  "cn",  "de",  "uk", "jp",  "br",  "fr",   "nl",
};

const CATEGORIES = [_][]const u8{
    "malware-c2", "phish-login", "tracker-ads", "dga-botnet",
    "cryptominer", "spam-relay", "drop-zone",   "exfil-dns",
    "ad-network",  "spyware-kit", "rogue-cdn",  "sinkhole",
    "proxy-exit",  "scam-portal", "exploit-kit", "ransom-gate",
};

const NS_DOMAINS = [_][]const u8{
    "ns-bad1", "ns-bulletproof", "ns-rogue", "ns-sink",
    "ns-fastflux", "ns-offshore", "ns-dga", "ns-shadow",
};

inline fn formatCompactLabel(buf: *[24]u8, prefix: []const u8, id: u32) []const u8 {
    var pos: usize = 0;
    for (prefix) |c| {
        buf[pos] = c;
        pos += 1;
    }
    buf[pos] = '-';
    pos += 1;
    // Fast base-36 encoding for compact realistic host labels (e.g. "h-4k9z2")
    var v = id;
    var tmp: [8]u8 = undefined;
    var len: usize = 0;
    const digits = "0123456789abcdefghijklmnopqrstuvwxyz";
    while (true) {
        tmp[len] = digits[v % 36];
        len += 1;
        v /= 36;
        if (v == 0) break;
    }
    while (len > 0) {
        len -= 1;
        buf[pos] = tmp[len];
        pos += 1;
    }
    return buf[0..pos];
}

pub fn populate500kRpzPolicy(
    domain_trie: *trie_mod.ReversedDomainTrie,
    ns_trie: *trie_mod.ReversedDomainTrie,
    client_cidr: *cidr_mod.CidrRadixTrie,
    resp_cidr: *cidr_mod.CidrRadixTrie,
) void {
    var lbl_buf: [24]u8 = undefined;
    var sub_buf: [24]u8 = undefined;

    // 1. Insert 496,000 QNAME / wildcard RPZ rules into the Memory64 reversed-domain trie
    const qname_rules: u32 = 496_000;
    var rng: u64 = 0x52505A5F_3530304B;
    for (0..qname_rules) |i_usize| {
        const i: u32 = @intCast(i_usize);
        rng = rng *% 6364136223846793005 +% 1442695040888963407;

        const tld = TLDS[i & 15];
        const cat = CATEGORIES[(i >> 4) & 15];
        const sld = formatCompactLabel(&sub_buf, "z", (i >> 8) & 0x3F);
        const host = formatCompactLabel(&lbl_buf, "h", i);

        const is_wild = (i & 7) == 0;
        const action: rpz.Action = switch (i % 11) {
            0, 1, 2, 3 => .nxdomain,
            4, 5 => .nodata,
            6 => .passthru,
            7 => .drop,
            8 => .tcp_only,
            9 => .local_cname,
            else => .local_a,
        };
        const cname_id: u32 = if (action == .local_cname) (i & 63) + 1 else 0;

        if ((i & 3) == 0) {
            const chain = [_][]const u8{ host, sld, cat, tld };
            domain_trie.insertRule(&chain, is_wild, action, i + 1, cname_id);
        } else {
            const chain = [_][]const u8{ host, cat, tld };
            domain_trie.insertRule(&chain, is_wild, action, i + 1, cname_id);
        }
    }

    // 2. Insert 4,000 NSDNAME policy rules (total >= 500,000 domain rules!)
    for (0..4000) |j_usize| {
        const j: u32 = @intCast(j_usize);
        const tld = TLDS[j & 15];
        const ns_grp = NS_DOMAINS[(j >> 4) & 7];
        const ns_host = formatCompactLabel(&lbl_buf, "ns", j);
        const act: rpz.Action = if ((j & 3) == 0) .drop else .nxdomain;
        const chain = [_][]const u8{ ns_host, ns_grp, tld };
        ns_trie.insertRule(&chain, (j & 1) == 0, act, 500_000 + j, 0);
    }

    // 3. Insert 3,000 client-IP & 3,000 response-IP CIDR triggers
    for (0..3000) |k_usize| {
        const k: u32 = @intCast(k_usize);
        const ip_c: u32 = (10 << 24) | ((k & 0xFF) << 16) | (((k >> 8) & 0xFF) << 8);
        const act_c: rpz.Action = if ((k & 7) == 0) .passthru else .drop;
        client_cidr.insertV4(ip_c, 24, .client_ip, act_c, 600_000 + k);

        const ip_r: u32 = (198 << 24) | (51 << 16) | ((k & 0xFF) << 8) | ((k >> 8) & 0xFF);
        const act_r: rpz.Action = if ((k & 3) == 0) .nodata else .nxdomain;
        resp_cidr.insertV4(ip_r, 24 + @as(u8, @intCast(k & 7)), .response_ip, act_r, 700_000 + k);
    }
}

pub fn evaluateFirewallTraffic(
    domain_trie: *const trie_mod.ReversedDomainTrie,
    ns_trie: *const trie_mod.ReversedDomainTrie,
    client_cidr: *const cidr_mod.CidrRadixTrie,
    resp_cidr: *const cidr_mod.CidrRadixTrie,
    hasher: *std.crypto.hash.Blake3,
) void {
    var lbl_buf: [24]u8 = undefined;
    var sub_buf: [24]u8 = undefined;
    var ns_buf: [24]u8 = undefined;

    var action_counts: [8]u64 = @splat(0);
    var trigger_counts: [6]u64 = @splat(0);
    var rule_sum: u64 = 0;

    var rng: u64 = 0x46495245_57414C4C;
    const num_queries: u32 = 32_000;

    for (0..num_queries) |q_usize| {
        const q: u32 = @intCast(q_usize);
        rng = rng *% 6364136223846793005 +% 1442695040888963407;

        const client_ip: u32 = if ((q & 7) == 0)
            (10 << 24) | (((q >> 3) & 0xFF) << 16) | (((q >> 11) & 0x1F) << 8) | 42
        else
            (172 << 24) | (16 << 16) | (q & 0xFFFF);

        const resp_ip: u32 = if ((q % 5) == 0)
            (198 << 24) | (51 << 16) | ((q & 0xFF) << 8) | ((q >> 8) & 0xFF)
        else
            (93 << 24) | (184 << 16) | (216 << 8) | 34;

        var best = client_cidr.lookupV4(client_ip, .client_ip);

        // Construct QNAME (mix of hits, wildcard subdomain hits, mixed-case, and clean misses)
        const rule_idx: u32 = @truncate(rng % 496_000);
        const tld = TLDS[rule_idx & 15];
        const cat = CATEGORIES[(rule_idx >> 4) & 15];
        const sld = formatCompactLabel(&sub_buf, "z", (rule_idx >> 8) & 0x3F);
        const host = formatCompactLabel(&lbl_buf, "h", rule_idx);

        var q_dec: rpz.Decision = undefined;
        if ((q % 3) == 2) {
            // Clean legitimate query miss
            const clean_chain = [_][]const u8{ "api", "service-legit", "org" };
            q_dec = domain_trie.matchDomain(&clean_chain, .qname);
        } else if ((rule_idx & 7) == 0) {
            // Wildcard hit `sub.h-xxx...`
            if ((rule_idx & 3) == 0) {
                const wc_chain = [_][]const u8{ "sub", host, sld, cat, tld };
                q_dec = domain_trie.matchDomain(&wc_chain, .qname);
            } else {
                const wc_chain = [_][]const u8{ "sub", host, cat, tld };
                q_dec = domain_trie.matchDomain(&wc_chain, .qname);
            }
        } else if ((rule_idx & 3) == 0) {
            const chain = [_][]const u8{ host, sld, cat, tld };
            q_dec = domain_trie.matchDomain(&chain, .qname);
        } else {
            const chain = [_][]const u8{ host, cat, tld };
            q_dec = domain_trie.matchDomain(&chain, .qname);
        }
        best = rpz.pickHigherPrecedence(best, q_dec);

        // Evaluate NSDNAME trigger
        const ns_id: u32 = q % 8000;
        if (ns_id < 4000) {
            const ns_host = formatCompactLabel(&ns_buf, "ns", ns_id);
            const ns_chain = [_][]const u8{ ns_host, NS_DOMAINS[(ns_id >> 4) & 7], TLDS[ns_id & 15] };
            const ns_dec = ns_trie.matchDomain(&ns_chain, .nsdname);
            best = rpz.pickHigherPrecedence(best, ns_dec);
        }

        // Evaluate RESPONSE_IP trigger
        const r_dec = resp_cidr.lookupV4(resp_ip, .response_ip);
        best = rpz.pickHigherPrecedence(best, r_dec);

        action_counts[@intFromEnum(best.action)] += 1;
        trigger_counts[@intFromEnum(best.trigger)] += 1;
        rule_sum +%= (@as(u64, best.rule_id) *% 2654435761) ^ (@as(u64, best.cname_id) << 16);
    }

    hasher.update(std.mem.sliceAsBytes(&action_counts));
    hasher.update(std.mem.sliceAsBytes(&trigger_counts));
    hasher.update(std.mem.asBytes(&rule_sum));
}
