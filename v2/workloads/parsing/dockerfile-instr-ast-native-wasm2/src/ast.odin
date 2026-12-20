package dockerfile

Span :: struct {
	off: u32,
	len: u32,
}

InstrKind :: enum u8 {
	Unknown = 0,
	From,
	Arg,
	Env,
	Run,
	Copy,
	Add,
	Workdir,
	Expose,
	User,
	Label,
	Cmd,
	Entrypoint,
	Volume,
	Shell,
	Healthcheck,
	StopSignal,
	OnBuild,
}

FormKind :: enum u8 {
	ShellForm = 0,
	ExecJsonForm,
	HeredocForm,
}

FlagKV :: struct {
	key: Span,
	val: Span,
}

ArgBinding :: struct {
	key:     Span,
	val:     Span,
	has_val: bool,
}

Instr :: struct {
	kind:         InstrKind,
	form:         FormKind,
	flags:        [6]FlagKV,
	flag_cnt:     u8,
	args:         [16]Span,
	arg_cnt:      u8,
	heredoc_body: Span,
	line_num:     u32,
}

BuildStage :: struct {
	name:            Span,
	base_image:      Span,
	platform:        Span,
	instr_start:     u16,
	instr_count:     u16,
	arg_start:       u16,
	arg_count:       u16,
	copy_deps:       [8]i16,
	copy_dep_cnt:    u8,
}

MAX_BUF    :: 8192
MAX_INSTRS :: 128
MAX_STAGES :: 16
MAX_ARGS   :: 64

DockerfileAst :: struct {
	buf:             [MAX_BUF]u8,
	buf_len:         int,
	escape_char:     u8,
	instrs:          [MAX_INSTRS]Instr,
	instr_cnt:       int,
	stages:          [MAX_STAGES]BuildStage,
	stage_cnt:       int,
	global_args:     [16]ArgBinding,
	global_arg_cnt:  int,
	stage_args:      [MAX_ARGS]ArgBinding,
	stage_arg_cnt:   int,
}

ast_reset :: proc(a: ^DockerfileAst) {
	a.buf_len = 0
	a.escape_char = '\\'
	a.instr_cnt = 0
	a.stage_cnt = 0
	a.global_arg_cnt = 0
	a.stage_arg_cnt = 0
}

push_bytes :: proc(a: ^DockerfileAst, data: []u8) -> (Span, bool) {
	if a.buf_len + len(data) > MAX_BUF {
		return Span{}, false
	}
	off := u32(a.buf_len)
	for i := 0; i < len(data); i += 1 {
		a.buf[a.buf_len + i] = data[i]
	}
	a.buf_len += len(data)
	return Span{off = off, len = u32(len(data))}, true
}

push_byte :: proc(a: ^DockerfileAst, b: u8) -> bool {
	if a.buf_len >= MAX_BUF {
		return false
	}
	a.buf[a.buf_len] = b
	a.buf_len += 1
	return true
}

span_slice :: proc(a: ^DockerfileAst, s: Span) -> []u8 {
	return a.buf[s.off : s.off + s.len]
}

to_upper_ascii :: proc(c: u8) -> u8 {
	if c >= 'a' && c <= 'z' { return c - 32 }
	return c
}

to_lower_ascii :: proc(c: u8) -> u8 {
	if c >= 'A' && c <= 'Z' { return c + 32 }
	return c
}

is_ws :: proc(c: u8) -> bool {
	return c == ' ' || c == '\t'
}

bytes_eq_ci :: proc(a: []u8, b: string) -> bool {
	if len(a) != len(b) { return false }
	for i := 0; i < len(b); i += 1 {
		if to_upper_ascii(a[i]) != to_upper_ascii(b[i]) {
			return false
		}
	}
	return true
}

bytes_eq :: proc(a: []u8, b: []u8) -> bool {
	if len(a) != len(b) { return false }
	for i := 0; i < len(a); i += 1 {
		if a[i] != b[i] { return false }
	}
	return true
}
