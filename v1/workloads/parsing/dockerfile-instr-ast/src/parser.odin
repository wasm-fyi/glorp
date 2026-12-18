package dockerfile

LineCursor :: struct {
	src:      []u8,
	pos:      int,
	line_num: u32,
}

next_raw_line :: proc(c: ^LineCursor) -> ([]u8, u32, bool) {
	if c.pos >= len(c.src) {
		return nil, c.line_num, false
	}
	c.line_num += 1
	start := c.pos
	for c.pos < len(c.src) && c.src[c.pos] != '\n' {
		c.pos += 1
	}
	end := c.pos
	if end > start && c.src[end - 1] == '\r' {
		end -= 1
	}
	if c.pos < len(c.src) && c.src[c.pos] == '\n' {
		c.pos += 1
	}
	return c.src[start:end], c.line_num, true
}

trim_left :: proc(s: []u8) -> []u8 {
	i := 0
	for i < len(s) && is_ws(s[i]) { i += 1 }
	return s[i:]
}

trim_right :: proc(s: []u8) -> []u8 {
	e := len(s)
	for e > 0 && is_ws(s[e - 1]) { e -= 1 }
	return s[:e]
}

trim_both :: proc(s: []u8) -> []u8 {
	return trim_right(trim_left(s))
}

lookup_arg :: proc(a: ^DockerfileAst, stage_idx: int, key: []u8) -> (Span, bool) {
	if stage_idx >= 0 {
		st := &a.stages[stage_idx]
		s_end := int(st.arg_start) + int(st.arg_count)
		for i := s_end - 1; i >= int(st.arg_start); i -= 1 {
			ab := &a.stage_args[i]
			if bytes_eq(span_slice(a, ab.key), key) {
				if ab.has_val {
					return ab.val, true
				}
				// Bare `ARG NAME` in stage inherits from global ARG scope!
				break
			}
		}
	}
	for i := a.global_arg_cnt - 1; i >= 0; i -= 1 {
		ab := &a.global_args[i]
		if bytes_eq(span_slice(a, ab.key), key) && ab.has_val {
			return ab.val, true
		}
	}
	return Span{}, false
}

expand_vars :: proc(a: ^DockerfileAst, stage_idx: int, input: []u8) -> (Span, bool) {
	out_start := u32(a.buf_len)
	i := 0
	for i < len(input) {
		if input[i] == '$' && i + 1 < len(input) {
			if input[i + 1] == '{' {
				j := i + 2
				for j < len(input) && input[j] != '}' {
					j += 1
				}
				if j < len(input) {
					key := input[i + 2 : j]
					// Support ${VAR:-default}
					colon := -1
					for k := 0; k + 1 < len(key); k += 1 {
						if key[k] == ':' && key[k + 1] == '-' {
							colon = k
							break
						}
					}
					var_name := colon >= 0 ? key[:colon] : key
					val_sp, found := lookup_arg(a, stage_idx, var_name)
					if found && val_sp.len > 0 {
						for m := u32(0); m < val_sp.len; m += 1 {
							if !push_byte(a, a.buf[val_sp.off + m]) { return Span{}, false }
						}
					} else if colon >= 0 {
						def := key[colon + 2:]
						for m := 0; m < len(def); m += 1 {
							if !push_byte(a, def[m]) { return Span{}, false }
						}
					}
					i = j + 1
					continue
				}
			} else if (input[i + 1] >= 'A' && input[i + 1] <= 'Z') ||
			          (input[i + 1] >= 'a' && input[i + 1] <= 'z') ||
			          input[i + 1] == '_' {
				j := i + 1
				for j < len(input) && (
					(input[j] >= 'A' && input[j] <= 'Z') ||
					(input[j] >= 'a' && input[j] <= 'z') ||
					(input[j] >= '0' && input[j] <= '9') ||
					input[j] == '_') {
					j += 1
				}
				val_sp, found := lookup_arg(a, stage_idx, input[i + 1 : j])
				if found {
					for m := u32(0); m < val_sp.len; m += 1 {
						if !push_byte(a, a.buf[val_sp.off + m]) { return Span{}, false }
					}
				}
				i = j
				continue
			}
		}
		if !push_byte(a, input[i]) { return Span{}, false }
		i += 1
	}
	return Span{off = out_start, len = u32(a.buf_len) - out_start}, true
}

classify_instr :: proc(kw: []u8) -> InstrKind {
	if bytes_eq_ci(kw, "FROM") { return .From }
	if bytes_eq_ci(kw, "ARG") { return .Arg }
	if bytes_eq_ci(kw, "ENV") { return .Env }
	if bytes_eq_ci(kw, "RUN") { return .Run }
	if bytes_eq_ci(kw, "COPY") { return .Copy }
	if bytes_eq_ci(kw, "ADD") { return .Add }
	if bytes_eq_ci(kw, "WORKDIR") { return .Workdir }
	if bytes_eq_ci(kw, "EXPOSE") { return .Expose }
	if bytes_eq_ci(kw, "USER") { return .User }
	if bytes_eq_ci(kw, "LABEL") { return .Label }
	if bytes_eq_ci(kw, "CMD") { return .Cmd }
	if bytes_eq_ci(kw, "ENTRYPOINT") { return .Entrypoint }
	if bytes_eq_ci(kw, "VOLUME") { return .Volume }
	if bytes_eq_ci(kw, "SHELL") { return .Shell }
	if bytes_eq_ci(kw, "HEALTHCHECK") { return .Healthcheck }
	if bytes_eq_ci(kw, "STOPSIGNAL") { return .StopSignal }
	if bytes_eq_ci(kw, "ONBUILD") { return .OnBuild }
	return .Unknown
}

parse_json_exec_array :: proc(a: ^DockerfileAst, body: []u8, ins: ^Instr) -> bool {
	s := trim_both(body)
	if len(s) < 2 || s[0] != '[' || s[len(s) - 1] != ']' {
		return false
	}
	p := 1
	end := len(s) - 1
	for p < end {
		for p < end && is_ws(s[p]) { p += 1 }
		if p >= end { break }
		if s[p] != '"' { return false }
		p += 1
		out_start := u32(a.buf_len)
		closed := false
		for p < end {
			if s[p] == '"' {
				closed = true
				p += 1
				break
			}
			if s[p] == '\\' && p + 1 < end {
				p += 1
				ch := s[p]
				if ch == 'n' { ch = '\n' }
				else if ch == 't' { ch = '\t' }
				else if ch == 'r' { ch = '\r' }
				if !push_byte(a, ch) { return false }
				p += 1
			} else {
				if !push_byte(a, s[p]) { return false }
				p += 1
			}
		}
		if !closed { return false }
		if int(ins.arg_cnt) >= len(ins.args) { return false }
		ins.args[ins.arg_cnt] = Span{off = out_start, len = u32(a.buf_len) - out_start}
		ins.arg_cnt += 1

		for p < end && is_ws(s[p]) { p += 1 }
		if p < end {
			if s[p] != ',' { return false }
			p += 1
		}
	}
	ins.form = .ExecJsonForm
	return ins.arg_cnt > 0
}

HeredocTag :: struct {
	tag:        [32]u8,
	tag_len:    int,
	strip_tabs: bool,
}

detect_heredoc_tags :: proc(body: []u8, out_tags: []HeredocTag) -> int {
	cnt := 0
	i := 0
	for i + 2 < len(body) {
		if body[i] == '<' && body[i + 1] == '<' {
			// Skip if preceded by non-space in a non-flag? Allow `RUN <<EOF` or `COPY <<EOF`
			j := i + 2
			strip := false
			if j < len(body) && body[j] == '-' {
				strip = true
				j += 1
			}
			quote: u8 = 0
			if j < len(body) && (body[j] == '\'' || body[j] == '"') {
				quote = body[j]
				j += 1
			}
			tstart := j
			for j < len(body) {
				c := body[j]
				if quote != 0 {
					if c == quote { break }
				} else {
					if is_ws(c) || c == '\n' || c == ';' { break }
				}
				j += 1
			}
			tlen := j - tstart
			if tlen > 0 && tlen <= 32 && cnt < len(out_tags) {
				ht := HeredocTag{tag_len = tlen, strip_tabs = strip}
				for k := 0; k < tlen; k += 1 {
					ht.tag[k] = body[tstart + k]
				}
				out_tags[cnt] = ht
				cnt += 1
			}
			if quote != 0 && j < len(body) && body[j] == quote {
				j += 1
			}
			i = j
			continue
		}
		i += 1
	}
	return cnt
}

collect_heredocs :: proc(a: ^DockerfileAst, cur: ^LineCursor, tags: []HeredocTag, tag_cnt: int) -> (Span, bool) {
	out_start := u32(a.buf_len)
	for t_idx := 0; t_idx < tag_cnt; t_idx += 1 {
		ht := &tags[t_idx]
		tag_slice := ht.tag[:ht.tag_len]
		closed := false
		for {
			raw, _, ok := next_raw_line(cur)
			if !ok { break }
			line := raw
			if ht.strip_tabs {
				k := 0
				for k < len(line) && line[k] == '\t' { k += 1 }
				line = line[k:]
			}
			if bytes_eq(line, tag_slice) {
				closed = true
				break
			}
			for m := 0; m < len(line); m += 1 {
				if !push_byte(a, line[m]) { return Span{}, false }
			}
			if !push_byte(a, '\n') { return Span{}, false }
		}
		if !closed { return Span{}, false }
	}
	return Span{off = out_start, len = u32(a.buf_len) - out_start}, true
}

parse_flags :: proc(a: ^DockerfileAst, s: []u8, ins: ^Instr) -> ([]u8, bool) {
	rem := trim_left(s)
	for len(rem) >= 2 && rem[0] == '-' && rem[1] == '-' {
		sp := 2
		for sp < len(rem) && !is_ws(rem[sp]) {
			sp += 1
		}
		tok := rem[2:sp]
		eq := -1
		for k := 0; k < len(tok); k += 1 {
			if tok[k] == '=' { eq = k; break }
		}
		if int(ins.flag_cnt) >= len(ins.flags) { return rem, false }
		if eq >= 0 {
			ksp, ok1 := push_bytes(a, tok[:eq])
			vsp, ok2 := push_bytes(a, tok[eq + 1:])
			if !ok1 || !ok2 { return rem, false }
			ins.flags[ins.flag_cnt] = FlagKV{key = ksp, val = vsp}
		} else {
			ksp, ok1 := push_bytes(a, tok)
			if !ok1 { return rem, false }
			ins.flags[ins.flag_cnt] = FlagKV{key = ksp, val = Span{}}
		}
		ins.flag_cnt += 1
		rem = trim_left(rem[sp:])
	}
	return rem, true
}

parse_ws_tokens :: proc(a: ^DockerfileAst, s: []u8, ins: ^Instr) -> bool {
	rem := trim_left(s)
	for len(rem) > 0 {
		sp := 0
		for sp < len(rem) && !is_ws(rem[sp]) { sp += 1 }
		sp_tok, ok := push_bytes(a, rem[:sp])
		if !ok { return false }
		if int(ins.arg_cnt) >= len(ins.args) { return false }
		ins.args[ins.arg_cnt] = sp_tok
		ins.arg_cnt += 1
		rem = trim_left(rem[sp:])
	}
	return true
}

// Joins physical lines ending with escape_char (skipping intermediate comments/empty lines)
read_logical_instruction :: proc(cur: ^LineCursor, escape_ch: u8, out_buf: []u8) -> (int, u32, bool) {
	n := 0
	first_line: u32 = 0
	in_cont := false

	for {
		raw, lnum, ok := next_raw_line(cur)
		if !ok {
			if in_cont {
				return n, first_line, n > 0
			}
			return 0, 0, false
		}
		trimmed := trim_both(raw)
		if len(trimmed) == 0 {
			if in_cont { continue }
			continue
		}
		if trimmed[0] == '#' {
			continue
		}

		if first_line == 0 {
			first_line = lnum
		}

		// Strip leading spaces on continuation lines, keep internal spaces
		seg := in_cont ? trim_left(raw) : trim_left(raw)
		seg = trim_right(seg)
		cont := false
		if len(seg) > 0 && seg[len(seg) - 1] == escape_ch {
			cont = true
			seg = seg[:len(seg) - 1]
		}

		if n + len(seg) + 1 >= len(out_buf) {
			return 0, first_line, false
		}
		for i := 0; i < len(seg); i += 1 {
			out_buf[n] = seg[i]
			n += 1
		}
		if !cont {
			return n, first_line, true
		}
		out_buf[n] = ' '
		n += 1
		in_cont = true
	}
}

parse_dockerfile :: proc(a: ^DockerfileAst, src: []u8) -> bool {
	ast_reset(a)
	cur := LineCursor{src = src, pos = 0, line_num = 0}

	// Parse leading parser directives (# escape=... , # syntax=...)
	for cur.pos < len(src) {
		saved := cur
		raw, _, ok := next_raw_line(&cur)
		if !ok { break }
		tr := trim_both(raw)
		if len(tr) == 0 { continue }
		if tr[0] != '#' {
			cur = saved
			break
		}
		d := trim_left(tr[1:])
		if len(d) >= 7 && bytes_eq_ci(d[:6], "escape") {
			r := trim_left(d[6:])
			if len(r) >= 2 && r[0] == '=' {
				v := trim_both(r[1:])
				if len(v) == 1 && (v[0] == '\\' || v[0] == '`') {
					a.escape_char = v[0]
				}
			}
		}
	}

	line_buf: [2048]u8
	cur_stage := -1

	for {
		llen, lnum, ok := read_logical_instruction(&cur, a.escape_char, line_buf[:])
		if !ok { break }
		line := line_buf[:llen]

		sp := 0
		for sp < len(line) && !is_ws(line[sp]) { sp += 1 }
		kw := line[:sp]
		rest := trim_left(line[sp:])

		if a.instr_cnt >= MAX_INSTRS { return false }
		ins := Instr{
			kind = classify_instr(kw),
			form = .ShellForm,
			line_num = lnum,
		}
		if ins.kind == .Unknown { return false }

		rest_after_flags, ok_flags := parse_flags(a, rest, &ins)
		if !ok_flags { return false }

		switch ins.kind {
		case .From:
			// Close previous stage instr_count
			if cur_stage >= 0 {
				a.stages[cur_stage].instr_count = u16(a.instr_cnt) - a.stages[cur_stage].instr_start
			}
			if a.stage_cnt >= MAX_STAGES { return false }
			if !parse_ws_tokens(a, rest_after_flags, &ins) { return false }
			if ins.arg_cnt < 1 { return false }

			img_expanded, ok_exp := expand_vars(a, -1, span_slice(a, ins.args[0]))
			if !ok_exp { return false }
			stage := BuildStage{
				base_image = img_expanded,
				instr_start = u16(a.instr_cnt),
				arg_start = u16(a.stage_arg_cnt),
			}
			// Check flags for --platform
			for fi := 0; fi < int(ins.flag_cnt); fi += 1 {
				if bytes_eq_ci(span_slice(a, ins.flags[fi].key), "platform") {
					p_exp, ok_p := expand_vars(a, -1, span_slice(a, ins.flags[fi].val))
					if !ok_p { return false }
					stage.platform = p_exp
				}
			}
			// Check `AS <name>`
			if ins.arg_cnt >= 3 && bytes_eq_ci(span_slice(a, ins.args[1]), "AS") {
				stage.name = ins.args[2]
			}
			cur_stage = a.stage_cnt
			a.stages[cur_stage] = stage
			a.stage_cnt += 1

		case .Arg:
			if !parse_ws_tokens(a, rest_after_flags, &ins) { return false }
			for ai := 0; ai < int(ins.arg_cnt); ai += 1 {
				tok := span_slice(a, ins.args[ai])
				eq := -1
				for k := 0; k < len(tok); k += 1 {
					if tok[k] == '=' { eq = k; break }
				}
				bind: ArgBinding
				if eq >= 0 {
					ksp, ok1 := push_bytes(a, tok[:eq])
					v := tok[eq + 1:]
					if len(v) >= 2 && ((v[0] == '"' && v[len(v) - 1] == '"') || (v[0] == '\'' && v[len(v) - 1] == '\'')) {
						v = v[1 : len(v) - 1]
					}
					vsp, ok2 := push_bytes(a, v)
					if !ok1 || !ok2 { return false }
					bind = ArgBinding{key = ksp, val = vsp, has_val = true}
				} else {
					ksp, ok1 := push_bytes(a, tok)
					if !ok1 { return false }
					bind = ArgBinding{key = ksp, has_val = false}
				}
				if cur_stage < 0 {
					if a.global_arg_cnt >= len(a.global_args) { return false }
					a.global_args[a.global_arg_cnt] = bind
					a.global_arg_cnt += 1
				} else {
					if a.stage_arg_cnt >= MAX_ARGS { return false }
					a.stage_args[a.stage_arg_cnt] = bind
					a.stage_arg_cnt += 1
					a.stages[cur_stage].arg_count += 1
				}
			}

		case .Run, .Cmd, .Entrypoint, .Shell, .Volume:
			trimmed := trim_both(rest_after_flags)
			if len(trimmed) >= 2 && trimmed[0] == '[' {
				if !parse_json_exec_array(a, trimmed, &ins) { return false }
			} else {
				tags: [4]HeredocTag
				tcnt := (ins.kind == .Run) ? detect_heredoc_tags(trimmed, tags[:]) : 0
				cmd_sp, ok_c := push_bytes(a, trimmed)
				if !ok_c { return false }
				ins.args[0] = cmd_sp
				ins.arg_cnt = 1
				if tcnt > 0 {
					body_sp, ok_hd := collect_heredocs(a, &cur, tags[:], tcnt)
					if !ok_hd { return false }
					ins.form = .HeredocForm
					ins.heredoc_body = body_sp
				}
			}

		case .Copy, .Add:
			trimmed := trim_both(rest_after_flags)
			if len(trimmed) >= 2 && trimmed[0] == '[' {
				if !parse_json_exec_array(a, trimmed, &ins) { return false }
			} else {
				tags: [4]HeredocTag
				tcnt := detect_heredoc_tags(trimmed, tags[:])
				if !parse_ws_tokens(a, trimmed, &ins) { return false }
				if tcnt > 0 {
					body_sp, ok_hd := collect_heredocs(a, &cur, tags[:], tcnt)
					if !ok_hd { return false }
					ins.form = .HeredocForm
					ins.heredoc_body = body_sp
				}
			}
			// Resolve COPY --from=<stage> dependency
			if cur_stage >= 0 {
				for fi := 0; fi < int(ins.flag_cnt); fi += 1 {
					if bytes_eq_ci(span_slice(a, ins.flags[fi].key), "from") {
						from_val := span_slice(a, ins.flags[fi].val)
						dep_idx: i16 = -1
						for si := 0; si < cur_stage; si += 1 {
							if a.stages[si].name.len > 0 && bytes_eq(span_slice(a, a.stages[si].name), from_val) {
								dep_idx = i16(si)
								break
							}
						}
						st := &a.stages[cur_stage]
						if int(st.copy_dep_cnt) < len(st.copy_deps) {
							st.copy_deps[st.copy_dep_cnt] = dep_idx
							st.copy_dep_cnt += 1
						}
					}
				}
			}

		case .Env, .Label, .Expose, .Workdir, .User, .Healthcheck, .StopSignal, .OnBuild:
			sp_rest, ok_r := push_bytes(a, trim_both(rest_after_flags))
			if !ok_r { return false }
			ins.args[0] = sp_rest
			ins.arg_cnt = 1
		case .Unknown:
			return false
		}

		a.instrs[a.instr_cnt] = ins
		a.instr_cnt += 1
	}

	if cur_stage >= 0 {
		a.stages[cur_stage].instr_count = u16(a.instr_cnt) - a.stages[cur_stage].instr_start
	}
	return a.stage_cnt > 0
}
