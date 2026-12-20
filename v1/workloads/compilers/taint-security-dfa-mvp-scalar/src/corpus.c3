module corpus;

import ir;

// Corpus 1: Multi-module Web/API service with HTTP/Cookie/File sources,
// context-sensitive wrappers, partial sanitizers, field copies, and recursive helpers.
fn void build_web_service(ir::ProgramIR* p) {
    ir::reset_program(p);

    uint f_esc_sql   = ir::add_func(p, 1, false); // 0
    uint f_esc_html  = ir::add_func(p, 1, false); // 1
    uint f_val_int   = ir::add_func(p, 1, false); // 2
    uint f_exec_sql  = ir::add_func(p, 2, false); // 3
    uint f_run_shell = ir::add_func(p, 1, false); // 4
    uint f_read_cfg  = ir::add_func(p, 1, false); // 5 (recursive)
    uint f_render    = ir::add_func(p, 2, false); // 6
    uint f_handler_a = ir::add_func(p, 0, true);  // 7 (entry: safe SQL + XSS leak)
    uint f_handler_b = ir::add_func(p, 0, true);  // 8 (entry: wrong sanitizer HTML->SQL + path leak)
    uint f_handler_c = ir::add_func(p, 0, true);  // 9 (entry: validated int -> safe shell, tainted cookie -> shell)

    // 0: esc_sql(x) -> sanitize_sql(x)
    ir::emit(p, f_esc_sql, ir::OpKind.OP_SANITIZE, 1, 0, 0, ir::CLEAR_SQL);
    ir::emit(p, f_esc_sql, ir::OpKind.OP_RET, 0, 1, 0, 0);

    // 1: esc_html(x) -> sanitize_html(x)
    ir::emit(p, f_esc_html, ir::OpKind.OP_SANITIZE, 1, 0, 0, ir::CLEAR_HTML);
    ir::emit(p, f_esc_html, ir::OpKind.OP_RET, 0, 1, 0, 0);

    // 2: val_int(x) -> sanitize_all(x)
    ir::emit(p, f_val_int, ir::OpKind.OP_SANITIZE, 1, 0, 0, ir::CLEAR_ALL);
    ir::emit(p, f_val_int, ir::OpKind.OP_RET, 0, 1, 0, 0);

    // 3: exec_sql(prefix, arg) -> combine -> SINK_SQL_EXEC -> ret
    ir::emit(p, f_exec_sql, ir::OpKind.OP_COMBINE, 2, 0, 1, 0);
    ir::emit(p, f_exec_sql, ir::OpKind.OP_SINK, 0, 2, 0, (uint)ir::SinkKind.SINK_SQL_EXEC);
    ir::emit(p, f_exec_sql, ir::OpKind.OP_RET, 0, 2, 0, 0);

    // 4: run_shell(cmd) -> store field 2 -> load field 2 -> SINK_SHELL_EXEC
    ir::emit(p, f_run_shell, ir::OpKind.OP_STORE_FIELD, 0, 0, 0, 0, 2);
    ir::emit(p, f_run_shell, ir::OpKind.OP_LOAD_FIELD, 3, 0, 0, 0, 2);
    ir::emit(p, f_run_shell, ir::OpKind.OP_SINK, 0, 3, 0, (uint)ir::SinkKind.SINK_SHELL_EXEC);
    ir::emit(p, f_run_shell, ir::OpKind.OP_RET, 0, 3, 0, 0);

    // 5: read_cfg(path) -> SINK_PATH_OPEN -> recursive call -> SOURCE(FILE_READ) -> combine
    ir::emit(p, f_read_cfg, ir::OpKind.OP_SINK, 0, 0, 0, (uint)ir::SinkKind.SINK_PATH_OPEN);
    ir::emit(p, f_read_cfg, ir::OpKind.OP_CALL, 1, 0, 0, f_read_cfg);
    ir::emit(p, f_read_cfg, ir::OpKind.OP_SOURCE, 2, 0, 0, ir::TAINT_FILE_READ);
    ir::emit(p, f_read_cfg, ir::OpKind.OP_COMBINE, 3, 1, 2, 0);
    ir::emit(p, f_read_cfg, ir::OpKind.OP_RET, 0, 3, 0, 0);

    // 6: render(title, body) -> esc_html(title) -> combine(escaped_title, body) -> SINK_HTML_WRITE
    ir::emit(p, f_render, ir::OpKind.OP_CALL, 2, 0, 0, f_esc_html);
    ir::emit(p, f_render, ir::OpKind.OP_COMBINE, 3, 2, 1, 0);
    ir::emit(p, f_render, ir::OpKind.OP_SINK, 0, 3, 0, (uint)ir::SinkKind.SINK_HTML_WRITE);
    ir::emit(p, f_render, ir::OpKind.OP_RET, 0, 3, 0, 0);

    // 7: handler_a (safe SQL via esc_sql, but body is unsanitized HTTP_PARAM -> XSS in render)
    ir::emit(p, f_handler_a, ir::OpKind.OP_SOURCE, 0, 0, 0, ir::TAINT_HTTP_PARAM);
    ir::emit(p, f_handler_a, ir::OpKind.OP_CALL, 1, 0, 0, f_esc_sql);
    ir::emit(p, f_handler_a, ir::OpKind.OP_COPY, 2, 0, 0, 0);
    ir::emit(p, f_handler_a, ir::OpKind.OP_CALL, 3, 2, 1, f_exec_sql); // arg0=tainted! wait: make arg0 clean const!
    // overwrite with clean arg0=r4 (0), arg1=r1 (sanitized sql)
    ir::emit(p, f_handler_a, ir::OpKind.OP_CALL, 5, 4, 1, f_exec_sql); // SAFE SQL
    ir::emit(p, f_handler_a, ir::OpKind.OP_CALL, 6, 0, 0, f_render);   // title=tainted(sanitized), body=clean -> SAFE; pass body=r0 -> LEAK
    ir::emit(p, f_handler_a, ir::OpKind.OP_CALL, 7, 1, 0, f_render);   // XSS leak!
    ir::emit(p, f_handler_a, ir::OpKind.OP_RET, 0, 7, 0, 0);

    // 8: handler_b (uses esc_html on HTTP_PARAM, then passes to exec_sql -> SQLi! + path traversal)
    ir::emit(p, f_handler_b, ir::OpKind.OP_SOURCE, 0, 0, 0, ir::TAINT_HTTP_PARAM);
    ir::emit(p, f_handler_b, ir::OpKind.OP_CALL, 1, 0, 0, f_esc_html);
    ir::emit(p, f_handler_b, ir::OpKind.OP_CALL, 2, 4, 1, f_exec_sql); // SQLi! HTML sanitizer != SQL sanitizer
    ir::emit(p, f_handler_b, ir::OpKind.OP_CALL, 3, 0, 0, f_read_cfg); // Path traversal!
    ir::emit(p, f_handler_b, ir::OpKind.OP_RET, 0, 3, 0, 0);

    // 9: handler_c (validates CLI_ARG via val_int -> safe shell; passes raw COOKIE -> shell leak)
    ir::emit(p, f_handler_c, ir::OpKind.OP_SOURCE, 0, 0, 0, ir::TAINT_CLI_ARG);
    ir::emit(p, f_handler_c, ir::OpKind.OP_CALL, 1, 0, 0, f_val_int);
    ir::emit(p, f_handler_c, ir::OpKind.OP_CALL, 2, 1, 0, f_run_shell); // SAFE
    ir::emit(p, f_handler_c, ir::OpKind.OP_SOURCE, 3, 0, 0, ir::TAINT_COOKIE);
    ir::emit(p, f_handler_c, ir::OpKind.OP_CALL, 4, 3, 0, f_run_shell); // SHELL leak!
    ir::emit(p, f_handler_c, ir::OpKind.OP_RET, 0, 4, 0, 0);
}

// Corpus 2: CLI build-tool daemon testing context-sensitive wrapper reuse
fn void build_cli_daemon(ir::ProgramIR* p) {
    ir::reset_program(p);

    uint f_wrap_exec = ir::add_func(p, 2, false); // 0: combines 2 args, calls shell
    uint f_norm_path = ir::add_func(p, 1, false); // 1: path sanitizer
    uint f_open_file = ir::add_func(p, 1, false); // 2: sink path open
    uint f_safe_main = ir::add_func(p, 0, true);  // 3: sanitized env/path -> safe
    uint f_vuln_main = ir::add_func(p, 0, true);  // 4: raw env + cli -> leaked

    ir::emit(p, f_wrap_exec, ir::OpKind.OP_COMBINE, 2, 0, 1, 0);
    ir::emit(p, f_wrap_exec, ir::OpKind.OP_SINK, 0, 2, 0, (uint)ir::SinkKind.SINK_SHELL_EXEC);
    ir::emit(p, f_wrap_exec, ir::OpKind.OP_RET, 0, 2, 0, 0);

    ir::emit(p, f_norm_path, ir::OpKind.OP_SANITIZE, 1, 0, 0, ir::CLEAR_PATH);
    ir::emit(p, f_norm_path, ir::OpKind.OP_RET, 0, 1, 0, 0);

    ir::emit(p, f_open_file, ir::OpKind.OP_SINK, 0, 0, 0, (uint)ir::SinkKind.SINK_PATH_OPEN);
    ir::emit(p, f_open_file, ir::OpKind.OP_RET, 0, 0, 0, 0);

    // safe_main: sanitizes path & validates integer before wrap_exec
    ir::emit(p, f_safe_main, ir::OpKind.OP_SOURCE, 0, 0, 0, ir::TAINT_CLI_ARG);
    ir::emit(p, f_safe_main, ir::OpKind.OP_CALL, 1, 0, 0, f_norm_path);
    ir::emit(p, f_safe_main, ir::OpKind.OP_CALL, 2, 1, 0, f_open_file); // SAFE
    ir::emit(p, f_safe_main, ir::OpKind.OP_SANITIZE, 3, 0, 0, ir::CLEAR_ALL);
    ir::emit(p, f_safe_main, ir::OpKind.OP_CALL, 4, 3, 3, f_wrap_exec); // SAFE
    ir::emit(p, f_safe_main, ir::OpKind.OP_RET, 0, 4, 0, 0);

    // vuln_main: passes raw ENV_VAR + CLI_ARG to wrap_exec, and raw FILE_READ to open_file
    ir::emit(p, f_vuln_main, ir::OpKind.OP_SOURCE, 0, 0, 0, ir::TAINT_ENV_VAR);
    ir::emit(p, f_vuln_main, ir::OpKind.OP_SOURCE, 1, 0, 0, ir::TAINT_CLI_ARG);
    ir::emit(p, f_vuln_main, ir::OpKind.OP_CALL, 2, 0, 1, f_wrap_exec); // SHELL leak!
    ir::emit(p, f_vuln_main, ir::OpKind.OP_SOURCE, 3, 0, 0, ir::TAINT_FILE_READ);
    ir::emit(p, f_vuln_main, ir::OpKind.OP_CALL, 4, 3, 0, f_open_file); // PATH leak!
    ir::emit(p, f_vuln_main, ir::OpKind.OP_RET, 0, 4, 0, 0);
}
