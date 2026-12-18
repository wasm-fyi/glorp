package dockerfile

import "base:runtime"

g_ast: DockerfileAst

mix64 :: proc(h: u64, v: u64) -> u64 {
	x := (h ~ v) * 1099511628211
	return x ~ (x >> 31)
}

hash_span :: proc(a: ^DockerfileAst, h: u64, s: Span) -> u64 {
	acc := mix64(h, u64(s.len))
	sl := span_slice(a, s)
	for i := 0; i < len(sl); i += 1 {
		acc = (acc ~ u64(sl[i])) * 1099511628211
	}
	return acc
}

DOCKERFILE_1 :: `# syntax=docker/dockerfile:1.7
ARG GO_VERSION=1.26.0
ARG BUILDPLATFORM=linux/amd64

FROM --platform=$BUILDPLATFORM golang:${GO_VERSION}-alpine AS builder
ARG TARGETARCH=arm64
WORKDIR /src
COPY go.mod go.sum ./
RUN --mount=type=cache,target=/go/pkg/mod \
    go mod download
COPY . .
RUN <<EOF
set -eu
CGO_ENABLED=0 GOARCH=${TARGETARCH} go build -ldflags="-s -w" -o /out/server ./cmd/server
EOF

FROM alpine:3.21 AS assets
WORKDIR /assets
RUN <<-'SH'
	echo "v1.0.0" > version.txt
	chmod 644 version.txt
SH

FROM gcr.io/distroless/static-debian12:nonroot AS runtime
COPY --from=builder --chown=65532:65532 /out/server /usr/local/bin/server
COPY --from=assets /assets/version.txt /etc/app/version.txt
COPY <<EOF /etc/app/config.toml
port = 8080
workers = 4
EOF
EXPOSE 8080
USER 65532:65532
ENTRYPOINT ["/usr/local/bin/server", "--config", "/etc/app/config.toml"]
`

DOCKERFILE_2 :: `# escape=` + "`" + `
ARG RUST_VER=1.99
FROM rust:` + "${RUST_VER}" + `-slim AS build
WORKDIR /app
COPY Cargo.toml Cargo.lock ./
RUN apt-get update && ` + "`" + `
    apt-get install -y --no-install-recommends ` + "`" + `
        pkg-config ` + "`" + `
        libssl-dev && ` + "`" + `
    rm -rf /var/lib/apt/lists/*
COPY src ./src
RUN cargo build --release --locked

FROM debian:bookworm-slim AS final
ARG RUST_VER
LABEL org.opencontainers.image.title="glorp-svc" ` + "`" + `
      org.opencontainers.image.version="1.0"
COPY --from=build /app/target/release/svc /usr/bin/svc
HEALTHCHECK --interval=30s --timeout=3s CMD ["curl", "-f", "http://localhost:8080/health"]
CMD ["/usr/bin/svc"]
`

DOCKERFILE_3 :: `ARG BASE_IMAGE=ubuntu:24.04
FROM ${BASE_IMAGE} AS deps
ENV DEBIAN_FRONTEND=noninteractive TZ=UTC
RUN set -eux; \
    # comment inside continuation
    apt-get update; \
    apt-get install -y ca-certificates curl

FROM deps AS app
WORKDIR /srv
COPY <<"JSON" /srv/manifest.json
{"name":"worker","threads":8}
JSON
RUN ["/bin/sh", "-c", "ls -la /srv"]
`

@(export)
benchmark :: proc "c" () -> u64 {
	context = runtime.default_context()
	h: u64 = 14695981039346656037

	// 1. Parse DOCKERFILE_1 and assert stage graph, ARG substitution, heredoc, JSON-exec
	if !parse_dockerfile(&g_ast, transmute([]u8)string(DOCKERFILE_1)) {
		return 0xDEAD0001
	}
	if g_ast.stage_cnt != 3 { return 0xDEAD0002 }
	if !bytes_eq(span_slice(&g_ast, g_ast.stages[0].base_image), transmute([]u8)string("golang:1.26.0-alpine")) {
		return 0xDEAD0003
	}
	if !bytes_eq(span_slice(&g_ast, g_ast.stages[0].platform), transmute([]u8)string("linux/amd64")) {
		return 0xDEAD0004
	}
	// Runtime stage depends on stage 0 (builder) and stage 1 (assets)
	if g_ast.stages[2].copy_dep_cnt != 2 || g_ast.stages[2].copy_deps[0] != 0 || g_ast.stages[2].copy_deps[1] != 1 {
		return 0xDEAD0005
	}
	// Last instruction is ENTRYPOINT in ExecJsonForm with 3 elements
	last := &g_ast.instrs[g_ast.instr_cnt - 1]
	if last.kind != .Entrypoint || last.form != .ExecJsonForm || last.arg_cnt != 3 {
		return 0xDEAD0006
	}

	// Hash all stages & instructions of DOCKERFILE_1
	h = hash_ast(&g_ast, h)

	// 2. Parse DOCKERFILE_2 (backtick escape directive + multi-line continuation + global ARG inherit)
	if !parse_dockerfile(&g_ast, transmute([]u8)string(DOCKERFILE_2)) {
		return 0xDEAD0010
	}
	if g_ast.escape_char != '`' || g_ast.stage_cnt != 2 {
		return 0xDEAD0011
	}
	if !bytes_eq(span_slice(&g_ast, g_ast.stages[0].base_image), transmute([]u8)string("rust:1.99-slim")) {
		return 0xDEAD0012
	}
	if g_ast.stages[1].copy_dep_cnt != 1 || g_ast.stages[1].copy_deps[0] != 0 {
		return 0xDEAD0013
	}
	h = hash_ast(&g_ast, h)

	// 3. Parse DOCKERFILE_3 (stage-derived FROM + quoted heredoc + comment-interleaved continuation)
	if !parse_dockerfile(&g_ast, transmute([]u8)string(DOCKERFILE_3)) {
		return 0xDEAD0020
	}
	if g_ast.stage_cnt != 2 {
		return 0xDEAD0021
	}
	h = hash_ast(&g_ast, h)

	// 4. Reject invalid Dockerfiles (unclosed heredoc, malformed JSON exec, unknown instruction)
	bad_cases := [?]string{
		"FROM alpine\nRUN <<EOF\necho hi\n",
		"FROM alpine\nCMD [\"unclosed\"\n",
		"FROM alpine\nNOTAREALINSTR foo\n",
		"ARG ONLY=1\n",
	}
	for i := 0; i < len(bad_cases); i += 1 {
		if parse_dockerfile(&g_ast, transmute([]u8)bad_cases[i]) {
			return 0xDEAD0030 + u64(i)
		}
		h = mix64(h, u64(i) + 777)
	}

	return h
}

hash_ast :: proc(a: ^DockerfileAst, h_in: u64) -> u64 {
	h := mix64(h_in, u64(a.stage_cnt) << 16 | u64(a.instr_cnt))
	for si := 0; si < a.stage_cnt; si += 1 {
		st := &a.stages[si]
		h = hash_span(a, h, st.name)
		h = hash_span(a, h, st.base_image)
		h = hash_span(a, h, st.platform)
		h = mix64(h, (u64(st.instr_start) << 16) | u64(st.instr_count))
		for di := 0; di < int(st.copy_dep_cnt); di += 1 {
			h = mix64(h, u64(i64(st.copy_deps[di]) + 10))
		}
	}
	for ii := 0; ii < a.instr_cnt; ii += 1 {
		ins := &a.instrs[ii]
		h = mix64(h, (u64(ins.kind) << 24) | (u64(ins.form) << 16) | u64(ins.line_num))
		for fi := 0; fi < int(ins.flag_cnt); fi += 1 {
			h = hash_span(a, h, ins.flags[fi].key)
			h = hash_span(a, h, ins.flags[fi].val)
		}
		for ai := 0; ai < int(ins.arg_cnt); ai += 1 {
			h = hash_span(a, h, ins.args[ai])
		}
		if ins.form == .HeredocForm {
			h = hash_span(a, h, ins.heredoc_body)
		}
	}
	return h
}
