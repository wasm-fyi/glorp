package main

import "base:intrinsics"

g_wire_shared: [131072]u8
g_wire_plain:  [131072]u8
g_encoder:     SmileEncoder
g_decoder:     SmileDecoder

@(rodata) SERVICES := [8]string{
	"checkout-api-prod",
	"auth-gateway-edge",
	"ledger-settlement-core",
	"ml-feature-store",
	"telemetry-ingestor-v2",
	"order-router-fix",
	"search-index-shard",
	"billing-webhook-worker",
}

@(rodata) REGIONS := [6]string{
	"us-east-1",
	"eu-central-1",
	"ap-northeast-1",
	"us-west-2",
	"sa-east-1",
	"eu-west-1",
}

@(rodata) CITIES_UTF8 := [4]string{
	"Zürich-DC1",
	"SãoPaulo-Edge",
	"München-Core",
	"Tokyo-渋谷-POP",
}

@(rodata) STATUS_TAGS := [5]string{
	"OK",
	"CACHE_HIT",
	"RATE_LIMITED",
	"RETRY_BACKOFF",
	"DEGRADED_MODE",
}

@(rodata) EXTRA_KEYS := [16]string{
	"span_id", "parent_id", "cpu_pct", "mem_mb",
	"http_code", "tls_ver", "retry_cnt", "queue_depth",
	"shard_key", "rack_id", "az_zone", "kernel_ns",
	"gc_pause", "net_rx", "net_tx", "disk_iops",
}

splitmix64 :: proc "contextless" (state: ^u64) -> u64 {
	state^ += 0x9e3779b97f4a7c15
	z := state^
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

emit_telemetry_stream :: proc "contextless" (enc: ^SmileEncoder, rng_seed: u64, count: int) {
	rng := rng_seed
	enc_write_header(enc)
	enc_start_object(enc)

	enc_write_field_name(enc, transmute([]u8)string("schema"))
	enc_write_string(enc, transmute([]u8)string("telemetry.batch.v4"))

	enc_write_field_name(enc, transmute([]u8)string("events"))
	enc_start_array(enc)

	for i := 0; i < count; i += 1 {
		r0 := splitmix64(&rng)
		r1 := splitmix64(&rng)
		enc_start_object(enc)

		enc_write_field_name(enc, transmute([]u8)string("seq"))
		enc_write_i64(enc, i64(i) - 10)

		enc_write_field_name(enc, transmute([]u8)string("timestamp_ns"))
		enc_write_i64(enc, i64(1735000000000000000 + u64(i) * 412345))

		enc_write_field_name(enc, transmute([]u8)string("service"))
		svc := SERVICES[r0 & 7]
		enc_write_string(enc, transmute([]u8)svc)

		enc_write_field_name(enc, transmute([]u8)string("region"))
		reg := REGIONS[(r0 >> 3) % 6]
		enc_write_string(enc, transmute([]u8)reg)

		enc_write_field_name(enc, transmute([]u8)string("pop_city"))
		city := CITIES_UTF8[(r0 >> 7) & 3]
		enc_write_string(enc, transmute([]u8)city)

		enc_write_field_name(enc, transmute([]u8)string("status"))
		st := STATUS_TAGS[(r0 >> 10) % 5]
		enc_write_string(enc, transmute([]u8)st)

		enc_write_field_name(enc, transmute([]u8)string("latency_ms"))
		lat := f64((r1 & 0xFFFF)) * 0.0125 + 0.25
		enc_write_f64(enc, lat)

		enc_write_field_name(enc, transmute([]u8)string("ok"))
		enc_write_bool(enc, (r0 & 1) == 0)

		enc_write_field_name(enc, transmute([]u8)string("err"))
		if (r0 & 7) == 0 {
			enc_write_string(enc, transmute([]u8)string("upstream-timeout-504"))
		} else {
			enc_write_null(enc)
		}

		// Nested tags array + dynamic properties (exercises >64 shared keys / long table)
		enc_write_field_name(enc, transmute([]u8)string("tags"))
		enc_start_array(enc)
		enc_write_string(enc, transmute([]u8)svc)
		enc_write_string(enc, transmute([]u8)reg)
		enc_write_string(enc, transmute([]u8)string(""))
		enc_end_array(enc)

		enc_write_field_name(enc, transmute([]u8)string("metrics"))
		enc_start_object(enc)
		k_base := int((r1 >> 16) & 15)
		for m := 0; m < 4; m += 1 {
			ek := EXTRA_KEYS[(k_base + m) & 15]
			enc_write_field_name(enc, transmute([]u8)ek)
			enc_write_i64(enc, i64(i32((r1 >> u32(m * 8)) & 0xFF)) - 128)
		}
		enc_end_object(enc)

		// Trace span binary payload (tests raw binary vs 7-bit binary)
		if (i & 3) == 0 {
			enc_write_field_name(enc, transmute([]u8)string("trace_id"))
			span: [16]u8
			for b := 0; b < 8; b += 1 {
				span[b] = u8(r0 >> u32(b * 8))
				span[b + 8] = u8(r1 >> u32(b * 8))
			}
			enc_write_binary(enc, span[:])
		}

		enc_end_object(enc)
	}

	enc_end_array(enc)
	enc_end_object(enc)
	enc_put_byte(enc, TOKEN_END_OF_DOC)
}

@(export)
benchmark :: proc "c" () -> u64 {
	// Zero wire buffers cleanly with bulk-memory fill
	intrinsics.mem_zero(&g_wire_shared[0], 4096)
	intrinsics.mem_zero(&g_wire_plain[0], 4096)

	// 1. Encode 220 structured events with shared keys + shared values + raw binary
	enc_init(&g_encoder, g_wire_shared[:], true, true, true)
	emit_telemetry_stream(&g_encoder, 0x534D494C450001, 220)
	if g_encoder.overflow {
		return 0xDEAD0001
	}
	shared_len := g_encoder.pos
	key_hits := g_encoder.key_table.hits
	val_hits := g_encoder.val_table.hits
	table_resets := g_encoder.key_table.resets + g_encoder.val_table.resets

	// 2. Encode identical stream WITHOUT shared tables and with 7-bit binary
	enc_init(&g_encoder, g_wire_plain[:], false, false, false)
	emit_telemetry_stream(&g_encoder, 0x534D494C450001, 220)
	if g_encoder.overflow {
		return 0xDEAD0002
	}
	plain_len := g_encoder.pos

	// Shared mode MUST be significantly more compact than non-shared mode
	if shared_len >= plain_len {
		return 0xDEAD0003
	}

	// 3. Decode both streams and verify exact structural & semantic equivalence
	vis_shared := SmileVisitor{hash = 14695981039346656037}
	if !dec_decode_stream(&g_decoder, g_wire_shared[:shared_len], &vis_shared) {
		return 0xDEAD0004
	}

	vis_plain := SmileVisitor{hash = 14695981039346656037}
	if !dec_decode_stream(&g_decoder, g_wire_plain[:plain_len], &vis_plain) {
		return 0xDEAD0005
	}

	if vis_shared.hash != vis_plain.hash ||
	   vis_shared.objects != vis_plain.objects ||
	   vis_shared.fields != vis_plain.fields ||
	   vis_shared.strings != vis_plain.strings ||
	   vis_shared.ints != vis_plain.ints ||
	   vis_shared.floats != vis_plain.floats ||
	   vis_shared.binaries != vis_plain.binaries ||
	   vis_shared.byte_total != vis_plain.byte_total {
		return 0xDEAD0006
	}

	h := vis_shared.hash
	h = mix_fnv64(h, u64(shared_len))
	h = mix_fnv64(h, u64(plain_len))
	h = mix_fnv64(h, u64(key_hits))
	h = mix_fnv64(h, u64(val_hits))
	h = mix_fnv64(h, u64(table_resets))
	return h
}
