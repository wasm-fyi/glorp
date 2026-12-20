module pop3;

const uint MAX_MSGS = 64;
const uint MAX_MSG_BYTES = 512;
const uint MAX_UIDL_LEN = 24;
const uint RESP_BUF_SIZE = 8192;

enum Pop3State : int {
    AUTH_USER,
    AUTH_PASS,
    TRANSACTION,
    UPDATE,
    CLOSED,
}

struct MailMsg {
    bool active;
    uint size;
    uint content_len;
    uint header_end;
    uint uidl_len;
    ulong uidl_hash;
    char[MAX_UIDL_LEN] uidl;
    char[MAX_MSG_BYTES] content;
}

struct UidlSlot {
    ulong hash;
    uint msg_idx;
}

struct Maildrop {
    uint count;
    MailMsg[MAX_MSGS] msgs;
    UidlSlot[MAX_MSGS] uidl_index;
}

struct Pop3Session {
    Pop3State state;
    bool locked;
    ulong deleted_mask;
    uint user_len;
    char[32] pending_user;
    Maildrop* drop;
    uint ok_count;
    uint err_count;
    uint committed_deletes;
    uint resp_len;
    char[RESP_BUF_SIZE] resp;
}

fn ulong hash_bytes(char* p, uint n) {
    ulong h = 14695981039346656037;
    for (uint i = 0; i < n; i++) {
        h ^= (ulong)p[i];
        h *= 1099511628211;
    }
    return h;
}

fn bool eq_ci(char* a, char* b, uint n) {
    for (uint i = 0; i < n; i++) {
        char ca = a[i];
        char cb = b[i];
        if (ca >= 'a' && ca <= 'z') ca -= 32;
        if (cb >= 'a' && cb <= 'z') cb -= 32;
        if (ca != cb) return false;
    }
    return true;
}

fn bool eq_exact(char* a, uint alen, char* b, uint blen) {
    if (alen != blen) return false;
    for (uint i = 0; i < alen; i++) {
        if (a[i] != b[i]) return false;
    }
    return true;
}

fn void Maildrop.init(&self) {
    self.count = 0;
    for (uint i = 0; i < MAX_MSGS; i++) {
        self.msgs[i].active = false;
    }
}

fn void Maildrop.rebuild_uidl_index(&self) {
    for (uint i = 0; i < self.count; i++) {
        self.uidl_index[i].hash = self.msgs[i].uidl_hash;
        self.uidl_index[i].msg_idx = i;
    }
    // Insertion sort by hash for deterministic binary lookup
    for (uint i = 1; i < self.count; i++) {
        UidlSlot key = self.uidl_index[i];
        int j = (int)i - 1;
        while (j >= 0 && self.uidl_index[j].hash > key.hash) {
            self.uidl_index[j + 1] = self.uidl_index[j];
            j--;
        }
        self.uidl_index[j + 1] = key;
    }
}

fn int Maildrop.find_by_uidl_hash(&self, ulong h) {
    int lo = 0;
    int hi = (int)self.count - 1;
    while (lo <= hi) {
        int mid = lo + (hi - lo) / 2;
        ulong mh = self.uidl_index[mid].hash;
        if (mh == h) return (int)self.uidl_index[mid].msg_idx;
        if (mh < h) {
            lo = mid + 1;
        } else {
            hi = mid - 1;
        }
    }
    return -1;
}

fn bool Maildrop.add_msg(&self, char* uidl, uint ulen, char* hdr, uint hlen, char* body, uint blen) {
    if (self.count >= MAX_MSGS || ulen > MAX_UIDL_LEN) return false;
    if (hlen + 2 + blen > MAX_MSG_BYTES) return false;
    uint idx = self.count;
    MailMsg* m = &self.msgs[idx];
    m.active = true;
    m.uidl_len = ulen;
    for (uint i = 0; i < ulen; i++) m.uidl[i] = uidl[i];
    m.uidl_hash = hash_bytes(uidl, ulen);

    uint pos = 0;
    for (uint i = 0; i < hlen; i++) m.content[pos++] = hdr[i];
    m.content[pos++] = '\r';
    m.content[pos++] = '\n';
    m.header_end = pos;
    for (uint i = 0; i < blen; i++) m.content[pos++] = body[i];
    m.content_len = pos;
    m.size = pos;
    self.count++;
    return true;
}

fn uint Maildrop.commit_deletes(&self, ulong deleted_mask) {
    uint write_idx = 0;
    uint purged = 0;
    for (uint i = 0; i < self.count; i++) {
        if ((deleted_mask & (1UL << i)) != 0) {
            purged++;
            continue;
        }
        if (write_idx != i) {
            self.msgs[write_idx] = self.msgs[i];
        }
        write_idx++;
    }
    for (uint i = write_idx; i < self.count; i++) {
        self.msgs[i].active = false;
    }
    self.count = write_idx;
    self.rebuild_uidl_index();
    return purged;
}

fn void Pop3Session.init(&self, Maildrop* drop) {
    self.state = Pop3State.AUTH_USER;
    self.locked = false;
    self.deleted_mask = 0;
    self.user_len = 0;
    self.drop = drop;
    self.ok_count = 0;
    self.err_count = 0;
    self.committed_deletes = 0;
    self.resp_len = 0;
}

fn void Pop3Session.put_cstr(&self, char* s, uint n) {
    for (uint i = 0; i < n && self.resp_len < RESP_BUF_SIZE; i++) {
        self.resp[self.resp_len++] = s[i];
    }
}

fn void Pop3Session.put_uint(&self, uint v) {
    char[12] tmp;
    uint k = 0;
    if (v == 0) {
        tmp[k++] = '0';
    } else {
        while (v > 0) {
            tmp[k++] = (char)('0' + (v % 10));
            v /= 10;
        }
    }
    while (k > 0 && self.resp_len < RESP_BUF_SIZE) {
        self.resp[self.resp_len++] = tmp[--k];
    }
}

fn void Pop3Session.emit_ok(&self, char* msg, uint n) {
    self.ok_count++;
    self.put_cstr("+OK ", 4);
    self.put_cstr(msg, n);
    self.put_cstr("\r\n", 2);
}

fn void Pop3Session.emit_err(&self, char* msg, uint n) {
    self.err_count++;
    self.put_cstr("-ERR ", 5);
    self.put_cstr(msg, n);
    self.put_cstr("\r\n", 2);
}

fn bool parse_uint_arg(char* p, uint len, uint* out) {
    if (len == 0) return false;
    uint v = 0;
    for (uint i = 0; i < len; i++) {
        if (p[i] < '0' || p[i] > '9') return false;
        v = v * 10 + (uint)(p[i] - '0');
    }
    *out = v;
    return true;
}

fn void Pop3Session.emit_dot_stuffed(&self, char* data, uint start, uint end) {
    bool at_line_start = true;
    for (uint i = start; i < end && self.resp_len < RESP_BUF_SIZE; i++) {
        char c = data[i];
        if (at_line_start && c == '.') {
            self.put_cstr(".", 1);
        }
        self.resp[self.resp_len++] = c;
        at_line_start = (c == '\n');
    }
    if (!at_line_start) {
        self.put_cstr("\r\n", 2);
    }
    self.put_cstr(".\r\n", 3);
}

fn void Pop3Session.exec_line(&self, char* line, uint len) {
    self.resp_len = 0;
    // Strip trailing CR/LF
    while (len > 0 && (line[len - 1] == '\n' || line[len - 1] == '\r')) {
        len--;
    }
    if (len == 0 || self.state == Pop3State.CLOSED || self.state == Pop3State.UPDATE) {
        self.emit_err("invalid state", 13);
        return;
    }

    // Split command verb and first/second args
    uint cmd_end = 0;
    while (cmd_end < len && line[cmd_end] != ' ') cmd_end++;

    uint arg1_start = cmd_end;
    while (arg1_start < len && line[arg1_start] == ' ') arg1_start++;
    uint arg1_end = arg1_start;
    while (arg1_end < len && line[arg1_end] != ' ') arg1_end++;

    uint arg2_start = arg1_end;
    while (arg2_start < len && line[arg2_start] == ' ') arg2_start++;
    uint arg2_end = arg2_start;
    while (arg2_end < len && line[arg2_end] != ' ') arg2_end++;

    uint arg1_len = arg1_end - arg1_start;
    uint arg2_len = arg2_end - arg2_start;

    if (cmd_end == 4 && eq_ci(line, "QUIT", 4)) {
        if (self.state == Pop3State.TRANSACTION) {
            self.state = Pop3State.UPDATE;
            self.committed_deletes += self.drop.commit_deletes(self.deleted_mask);
            self.deleted_mask = 0;
            self.locked = false;
            self.state = Pop3State.CLOSED;
            self.emit_ok("POP3 server signing off", 23);
        } else {
            self.state = Pop3State.CLOSED;
            self.emit_ok("bye", 3);
        }
        return;
    }

    if (self.state == Pop3State.AUTH_USER || self.state == Pop3State.AUTH_PASS) {
        if (cmd_end == 4 && eq_ci(line, "USER", 4)) {
            if (arg1_len == 0 || arg1_len > 32) {
                self.emit_err("missing user", 12);
                return;
            }
            for (uint i = 0; i < arg1_len; i++) self.pending_user[i] = line[arg1_start + i];
            self.user_len = arg1_len;
            self.state = Pop3State.AUTH_PASS;
            self.emit_ok("user accepted", 13);
            return;
        }
        if (cmd_end == 4 && eq_ci(line, "PASS", 4)) {
            if (self.state != Pop3State.AUTH_PASS || arg1_len == 0) {
                self.emit_err("USER required", 13);
                return;
            }
            if (eq_exact(&self.pending_user[0], self.user_len, "alice", 5) &&
                eq_exact(&line[arg1_start], arg1_len, "secret99", 8)) {
                self.state = Pop3State.TRANSACTION;
                self.locked = true;
                self.deleted_mask = 0;
                self.emit_ok("maildrop locked", 15);
            } else {
                self.state = Pop3State.AUTH_USER;
                self.emit_err("invalid credentials", 19);
            }
            return;
        }
        self.emit_err("auth required", 13);
        return;
    }

    // TRANSACTION state commands
    if (cmd_end == 4 && eq_ci(line, "NOOP", 4)) {
        self.emit_ok("", 0);
        return;
    }

    if (cmd_end == 4 && eq_ci(line, "STAT", 4)) {
        uint active_cnt = 0;
        uint total_octets = 0;
        for (uint i = 0; i < self.drop.count; i++) {
            if ((self.deleted_mask & (1UL << i)) == 0) {
                active_cnt++;
                total_octets += self.drop.msgs[i].size;
            }
        }
        self.ok_count++;
        self.put_cstr("+OK ", 4);
        self.put_uint(active_cnt);
        self.put_cstr(" ", 1);
        self.put_uint(total_octets);
        self.put_cstr("\r\n", 2);
        return;
    }

    if (cmd_end == 4 && eq_ci(line, "LIST", 4)) {
        if (arg1_len > 0) {
            uint msg_num = 0;
            if (!parse_uint_arg(&line[arg1_start], arg1_len, &msg_num) ||
                msg_num == 0 || msg_num > self.drop.count) {
                self.emit_err("no such message", 15);
                return;
            }
            uint idx = msg_num - 1;
            if ((self.deleted_mask & (1UL << idx)) != 0) {
                self.emit_err("message deleted", 15);
                return;
            }
            self.ok_count++;
            self.put_cstr("+OK ", 4);
            self.put_uint(msg_num);
            self.put_cstr(" ", 1);
            self.put_uint(self.drop.msgs[idx].size);
            self.put_cstr("\r\n", 2);
            return;
        }
        self.emit_ok("scan listing follows", 20);
        for (uint i = 0; i < self.drop.count; i++) {
            if ((self.deleted_mask & (1UL << i)) == 0) {
                self.put_uint(i + 1);
                self.put_cstr(" ", 1);
                self.put_uint(self.drop.msgs[i].size);
                self.put_cstr("\r\n", 2);
            }
        }
        self.put_cstr(".\r\n", 3);
        return;
    }

    if (cmd_end == 4 && eq_ci(line, "UIDL", 4)) {
        if (arg1_len > 0) {
            uint msg_num = 0;
            if (!parse_uint_arg(&line[arg1_start], arg1_len, &msg_num) ||
                msg_num == 0 || msg_num > self.drop.count) {
                self.emit_err("no such message", 15);
                return;
            }
            uint idx = msg_num - 1;
            if ((self.deleted_mask & (1UL << idx)) != 0) {
                self.emit_err("message deleted", 15);
                return;
            }
            self.ok_count++;
            self.put_cstr("+OK ", 4);
            self.put_uint(msg_num);
            self.put_cstr(" ", 1);
            self.put_cstr(&self.drop.msgs[idx].uidl[0], self.drop.msgs[idx].uidl_len);
            self.put_cstr("\r\n", 2);
            return;
        }
        self.emit_ok("uidl listing follows", 20);
        for (uint i = 0; i < self.drop.count; i++) {
            if ((self.deleted_mask & (1UL << i)) == 0) {
                self.put_uint(i + 1);
                self.put_cstr(" ", 1);
                self.put_cstr(&self.drop.msgs[i].uidl[0], self.drop.msgs[i].uidl_len);
                self.put_cstr("\r\n", 2);
            }
        }
        self.put_cstr(".\r\n", 3);
        return;
    }

    if (cmd_end == 4 && eq_ci(line, "RETR", 4)) {
        uint msg_num = 0;
        if (!parse_uint_arg(&line[arg1_start], arg1_len, &msg_num) ||
            msg_num == 0 || msg_num > self.drop.count) {
            self.emit_err("no such message", 15);
            return;
        }
        uint idx = msg_num - 1;
        if ((self.deleted_mask & (1UL << idx)) != 0) {
            self.emit_err("message deleted", 15);
            return;
        }
        MailMsg* m = &self.drop.msgs[idx];
        self.ok_count++;
        self.put_cstr("+OK ", 4);
        self.put_uint(m.size);
        self.put_cstr(" octets\r\n", 9);
        self.emit_dot_stuffed(&m.content[0], 0, m.content_len);
        return;
    }

    if (cmd_end == 4 && eq_ci(line, "DELE", 4)) {
        uint msg_num = 0;
        if (!parse_uint_arg(&line[arg1_start], arg1_len, &msg_num) ||
            msg_num == 0 || msg_num > self.drop.count) {
            self.emit_err("no such message", 15);
            return;
        }
        uint idx = msg_num - 1;
        if ((self.deleted_mask & (1UL << idx)) != 0) {
            self.emit_err("already deleted", 15);
            return;
        }
        self.deleted_mask |= (1UL << idx);
        self.emit_ok("marked deleted", 14);
        return;
    }

    if (cmd_end == 4 && eq_ci(line, "RSET", 4)) {
        self.deleted_mask = 0;
        self.emit_ok("maildrop reset", 14);
        return;
    }

    if (cmd_end == 3 && eq_ci(line, "TOP", 3)) {
        uint msg_num = 0;
        uint nlines = 0;
        if (!parse_uint_arg(&line[arg1_start], arg1_len, &msg_num) ||
            !parse_uint_arg(&line[arg2_start], arg2_len, &nlines) ||
            msg_num == 0 || msg_num > self.drop.count) {
            self.emit_err("bad TOP args", 12);
            return;
        }
        uint idx = msg_num - 1;
        if ((self.deleted_mask & (1UL << idx)) != 0) {
            self.emit_err("message deleted", 15);
            return;
        }
        MailMsg* m = &self.drop.msgs[idx];
        uint end = m.header_end;
        uint lines_seen = 0;
        while (end < m.content_len && lines_seen < nlines) {
            if (m.content[end] == '\n') lines_seen++;
            end++;
        }
        self.emit_ok("top of message follows", 22);
        self.emit_dot_stuffed(&m.content[0], 0, end);
        return;
    }

    self.emit_err("unknown command", 15);
}
