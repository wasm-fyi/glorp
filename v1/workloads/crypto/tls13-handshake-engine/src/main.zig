const std = @import("std");
const crypto = std.crypto;
const mem = std.mem;

const wire = @import("wire.zig");
const ks = @import("key_schedule.zig");
const rec = @import("record.zig");
const sm = @import("state_machine.zig");

const Sha256 = crypto.hash.sha2.Sha256;

/// Static scratch memory backing `std.heap.FixedBufferAllocator`, reset on every `benchmark()` call.
var scratch_mem: [256 * 1024]u8 = undefined;

fn runBenchmarkCore() sm.TlsError!u64 {
    var fba = std.heap.FixedBufferAllocator.init(&scratch_mem);
    const alloc = fba.allocator();

    var final_hash = Sha256.init(.{});

    // 1. Verify RFC 5869 (HKDF-SHA256), RFC 7748 (X25519), and RFC 8446 Early Secret vectors
    const vec_digest = try ks.selfCheckVectors();
    final_hash.update(&vec_digest);

    // 2. Establish deterministic Root CA, Server leaf certs (3 hosts), and Client leaf cert (mTLS)
    var pki_drbg = sm.DetDrbg.init("glorp-tls13-pki-v1");
    const trust = try sm.TrustStore.initDeterministic(&pki_drbg);

    const hosts = [_][]const u8{
        "api.glorp.wasm.fyi",
        "edge.glorp.wasm.fyi",
        "payments.glorp.wasm.fyi",
    };
    const alpns = [_][]const u8{
        "h2",
        "http/1.1",
        "grpc-exp",
    };
    var server_creds: [3]sm.EndpointCredentials = undefined;
    for (hosts, 0..) |host, i| {
        server_creds[i] = try trust.issueLeaf(&pki_drbg, host, 0x1000 + i);
    }
    const client_creds = try trust.issueLeaf(&pki_drbg, "client-worker-01.glorp.internal", 0x9001);

    // 3. Synthesize deterministic application payloads of varying lengths (triggers record fragmentation & padding)
    var payload_drbg = sm.DetDrbg.init("glorp-tls13-app-payloads");
    var msg_buf0: [192]u8 = undefined;
    var msg_buf1: [768]u8 = undefined;
    var msg_buf2: [1536]u8 = undefined;
    var msg_buf3: [384]u8 = undefined;
    payload_drbg.fill(&msg_buf0);
    payload_drbg.fill(&msg_buf1);
    payload_drbg.fill(&msg_buf2);
    payload_drbg.fill(&msg_buf3);
    const app_msgs = [_][]const u8{
        &msg_buf0,
        &msg_buf1,
        &msg_buf2,
        &msg_buf3,
    };

    const suites = [_]wire.CipherSuite{
        .tls_aes_128_gcm_sha256,
        .tls_aes_256_gcm_sha256,
        .tls_chacha20_poly1305_sha256,
    };

    // 4. Run 18 full TLS 1.3 sessions covering:
    //    - All 3 RFC 8446 cipher suites (AES-128-GCM, AES-256-GCM, ChaCha20-Poly1305)
    //    - Standard 1-RTT X25519 + Ed25519 CertificateVerify handshakes
    //    - Mutual TLS (mTLS) client CertificateRequest + client Certificate + client CertificateVerify
    //    - HelloRetryRequest (HRR) with HMAC cookie + message_hash transcript compression
    //    - PSK-DHE session resumption using NewSessionTicket issued by prior session
    //    - Multi-record fragmentation, inner plaintext padding, and bidirectional KeyUpdate rotations
    var saved_tickets: [3]sm.ResumptionTicket = .{ .{}, .{}, .{} };
    var total_records: u64 = 0;
    var total_wire_bytes: u64 = 0;

    var round: usize = 0;
    while (round < 18) : (round += 1) {
        const suite_idx = round % 3;
        const host_idx = (round / 3) % 3;
        const is_resumption = (round >= 6 and (round % 2 == 1) and saved_tickets[suite_idx].valid);
        const is_mtls = (!is_resumption and (round % 3 == 1));
        const is_hrr = (!is_resumption and (round % 3 == 2));

        const cfg = sm.SessionConfig{
            .cipher_suite = suites[suite_idx],
            .sni = hosts[host_idx],
            .alpn = alpns[suite_idx],
            .require_client_auth = is_mtls,
            .force_hrr = is_hrr,
            .use_resumption_ticket = if (is_resumption) &saved_tickets[suite_idx] else null,
            .max_fragment_size = if ((round & 1) == 0) 512 else 1024,
            .record_padding = (round % 4) * 8,
            .key_updates = if ((round % 3) == 0) 2 else 1,
        };

        var seed_buf: [32]u8 = @splat(0);
        @memcpy(seed_buf[0..14], "glorp-session-");
        mem.writeInt(u64, seed_buf[14..22], @as(u64, round), .big);
        mem.writeInt(u16, seed_buf[22..24], @intFromEnum(suites[suite_idx]), .big);

        const res = try sm.runFullSession(
            alloc,
            cfg,
            &trust,
            &server_creds[host_idx],
            &client_creds,
            &seed_buf,
            &app_msgs,
        );

        // Save newly issued ticket for subsequent PSK-DHE resumption session
        saved_tickets[suite_idx] = res.issued_ticket;

        // Fold all session cryptographic outputs into final digest
        final_hash.update(&res.transcript_hash);
        final_hash.update(&res.exporter_secret);
        final_hash.update(&res.key_ring_digest);
        final_hash.update(&res.app_echo_digest);

        var stats_buf: [28]u8 = undefined;
        mem.writeInt(u64, stats_buf[0..8], res.client_records_tx, .big);
        mem.writeInt(u64, stats_buf[8..16], res.server_records_tx, .big);
        mem.writeInt(u64, stats_buf[16..24], res.total_wire_bytes, .big);
        mem.writeInt(u32, stats_buf[24..28], res.key_updates, .big);
        final_hash.update(&stats_buf);

        total_records += res.client_records_tx + res.server_records_tx;
        total_wire_bytes += res.total_wire_bytes;
    }

    // 5. Run negative security checks (tampered AEAD tags, bad seq, forged Finished, forged Ed25519 CV, wrong SNI)
    const neg_mask = try sm.runNegativeSecurityTests(&trust, &server_creds[0]);
    var tail_buf: [20]u8 = undefined;
    mem.writeInt(u32, tail_buf[0..4], neg_mask, .big);
    mem.writeInt(u64, tail_buf[4..12], total_records, .big);
    mem.writeInt(u64, tail_buf[12..20], total_wire_bytes, .big);
    final_hash.update(&tail_buf);

    var digest: [32]u8 = undefined;
    final_hash.final(&digest);
    return mem.readInt(u64, digest[0..8], .little);
}

pub export fn benchmark() u64 {
    return runBenchmarkCore() catch 0xDEAD_BEEF_BAD0_CAFE;
}

test "tls13-handshake-engine determinism and protocol verification" {
    const r1 = try runBenchmarkCore();
    const r2 = try runBenchmarkCore();
    try std.testing.expect(r1 != 0xDEAD_BEEF_BAD0_CAFE);
    try std.testing.expectEqual(r1, r2);
}
