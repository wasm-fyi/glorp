module fsm;

const uint HEADER_RING_CAP = 16;

enum HttpState : int
{
	REQ_METHOD,
	REQ_SP1,
	REQ_TARGET,
	REQ_SP2,
	REQ_VERSION,
	REQ_CR,
	REQ_LF,
	HDR_LINE_START,
	HDR_NAME,
	HDR_OWS_BEFORE,
	HDR_VALUE,
	HDR_CR,
	HDR_LF,
	BODY_CONTENT_LENGTH,
	BODY_CHUNK_SIZE,
	BODY_CHUNK_EXT,
	BODY_CHUNK_SIZE_LF,
	BODY_CHUNK_DATA,
	BODY_CHUNK_DATA_CR,
	BODY_CHUNK_DATA_LF,
	TRAILER_START,
	TRAILER_NAME,
	TRAILER_OWS,
	TRAILER_VALUE,
	TRAILER_CR,
	TRAILER_LF,
	MSG_DONE,
	MSG_ERROR,
}

enum HttpError : int
{
	ERR_NONE,
	ERR_BAD_TOKEN,
	ERR_BAD_TARGET,
	ERR_BAD_VERSION,
	ERR_BARE_LF,
	ERR_BARE_CR,
	ERR_OBS_FOLD,
	ERR_HEADER_SPACE,
	ERR_BAD_HEADER_VAL,
	ERR_BAD_CL,
	ERR_CONFLICT_CL,
	ERR_CL_TE_SMUGGLE,
	ERR_BAD_TE,
	ERR_BAD_CHUNK_HEX,
	ERR_BAD_CHUNK_CRLF,
}

struct Span
{
	uint off;
	uint len;
}

struct HeaderSpan
{
	Span name;
	Span value;
}

struct HttpFsm
{
	HttpState state;
	HttpError err;
	Span method;
	Span target;
	Span version;
	HeaderSpan[HEADER_RING_CAP] hdr_ring;
	uint hdr_head;
	uint hdr_total;
	uint trailer_total;

	bool has_cl;
	bool has_te_chunked;
	ulong content_length;
	ulong body_remaining;
	ulong chunk_size;
	uint chunk_count;
	uint chunk_hex_digits;
	ulong body_hash;

	Span cur_hdr_name;
	Span cur_hdr_val;
	uint cur_val_last_non_ows;
	uint minor_version;
}

fn bool is_tchar(char c) @inline
{
	if ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9')) return true;
	switch (c)
	{
		case '!': case '#': case '$': case '%': case '&': case '\'': case '*':
		case '+': case '-': case '.': case '^': case '_': case '`': case '|': case '~':
			return true;
		default:
			return false;
	}
}

fn bool is_vchar_or_obs(char c) @inline
{
	return (c >= 0x21 && c <= 0x7E) || c >= 0x80;
}

fn bool is_target_char(char c) @inline
{
	return c >= 0x21 && c <= 0x7E;
}

fn char to_lower_ascii(char c) @inline
{
	return (c >= 'A' && c <= 'Z') ? (char)(c + 32) : c;
}

fn bool span_ieq(char* buf, Span sp, char* lit, uint lit_len)
{
	if (sp.len != lit_len) return false;
	for (uint i = 0; i < lit_len; i++)
	{
		if (to_lower_ascii(buf[sp.off + i]) != to_lower_ascii(lit[i])) return false;
	}
	return true;
}

fn int hex_val(char c) @inline
{
	if (c >= '0' && c <= '9') return (int)(c - '0');
	if (c >= 'a' && c <= 'f') return (int)(c - 'a' + 10);
	if (c >= 'A' && c <= 'F') return (int)(c - 'A' + 10);
	return -1;
}

fn void fsm_reset_message(HttpFsm* f)
{
	f.state = HttpState.REQ_METHOD;
	f.err = HttpError.ERR_NONE;
	f.method = { 0, 0 };
	f.target = { 0, 0 };
	f.version = { 0, 0 };
	f.hdr_head = 0;
	f.hdr_total = 0;
	f.trailer_total = 0;
	f.has_cl = false;
	f.has_te_chunked = false;
	f.content_length = 0;
	f.body_remaining = 0;
	f.chunk_size = 0;
	f.chunk_count = 0;
	f.chunk_hex_digits = 0;
	f.body_hash = 14695981039346656037;
	f.cur_hdr_name = { 0, 0 };
	f.cur_hdr_val = { 0, 0 };
	f.cur_val_last_non_ows = 0;
	f.minor_version = 1;
}

fn HttpError commit_header(HttpFsm* f, char* buf)
{
	// Trim trailing OWS from value
	if (f.cur_hdr_val.len > 0)
	{
		f.cur_hdr_val.len = f.cur_val_last_non_ows - f.cur_hdr_val.off;
	}

	uint slot = f.hdr_head % HEADER_RING_CAP;
	f.hdr_ring[slot].name = f.cur_hdr_name;
	f.hdr_ring[slot].value = f.cur_hdr_val;
	f.hdr_head++;
	f.hdr_total++;

	if (span_ieq(buf, f.cur_hdr_name, "content-length", 14))
	{
		if (f.has_te_chunked) return HttpError.ERR_CL_TE_SMUGGLE;
		if (f.cur_hdr_val.len == 0) return HttpError.ERR_BAD_CL;
		ulong val = 0;
		for (uint i = 0; i < f.cur_hdr_val.len; i++)
		{
			char d = buf[f.cur_hdr_val.off + i];
			if (d < '0' || d > '9') return HttpError.ERR_BAD_CL;
			if (val > 0x0FFFFFFFFFFFFFFF) return HttpError.ERR_BAD_CL;
			val = val * 10 + (ulong)(d - '0');
		}
		if (f.has_cl && f.content_length != val)
		{
			return HttpError.ERR_CONFLICT_CL;
		}
		f.has_cl = true;
		f.content_length = val;
	}
	else if (span_ieq(buf, f.cur_hdr_name, "transfer-encoding", 17))
	{
		if (f.has_cl) return HttpError.ERR_CL_TE_SMUGGLE;
		if (span_ieq(buf, f.cur_hdr_val, "chunked", 7))
		{
			f.has_te_chunked = true;
		}
		else
		{
			return HttpError.ERR_BAD_TE;
		}
	}
	return HttpError.ERR_NONE;
}

fn HttpError validate_version(HttpFsm* f, char* buf)
{
	Span v = f.version;
	if (v.len != 8) return HttpError.ERR_BAD_VERSION;
	if (buf[v.off] != 'H' || buf[v.off + 1] != 'T' || buf[v.off + 2] != 'T' ||
	    buf[v.off + 3] != 'P' || buf[v.off + 4] != '/' || buf[v.off + 5] != '1' ||
	    buf[v.off + 6] != '.')
	{
		return HttpError.ERR_BAD_VERSION;
	}
	char m = buf[v.off + 7];
	if (m != '0' && m != '1') return HttpError.ERR_BAD_VERSION;
	f.minor_version = (uint)(m - '0');
	return HttpError.ERR_NONE;
}

fn uint fsm_feed(HttpFsm* f, char* full_buf, uint start_off, uint chunk_len)
{
	uint end_off = start_off + chunk_len;
	uint i = start_off;

	while (i < end_off && f.state != HttpState.MSG_DONE && f.state != HttpState.MSG_ERROR)
	{
		char c = full_buf[i];
		switch (f.state)
		{
			case REQ_METHOD:
				if (c == ' ')
				{
					if (f.method.len == 0) { f.err = HttpError.ERR_BAD_TOKEN; f.state = HttpState.MSG_ERROR; break; }
					f.state = HttpState.REQ_TARGET;
					f.target.off = i + 1;
					f.target.len = 0;
				}
				else if (is_tchar(c))
				{
					if (f.method.len == 0) f.method.off = i;
					f.method.len++;
				}
				else
				{
					f.err = HttpError.ERR_BAD_TOKEN;
					f.state = HttpState.MSG_ERROR;
				}
				i++;

			case REQ_SP1:
				f.state = HttpState.REQ_TARGET;

			case REQ_TARGET:
				if (c == ' ')
				{
					if (f.target.len == 0) { f.err = HttpError.ERR_BAD_TARGET; f.state = HttpState.MSG_ERROR; break; }
					f.state = HttpState.REQ_VERSION;
					f.version.off = i + 1;
					f.version.len = 0;
				}
				else if (is_target_char(c))
				{
					f.target.len++;
				}
				else
				{
					f.err = HttpError.ERR_BAD_TARGET;
					f.state = HttpState.MSG_ERROR;
				}
				i++;

			case REQ_SP2:
				f.state = HttpState.REQ_VERSION;

			case REQ_VERSION:
				if (c == '\r')
				{
					HttpError ve = validate_version(f, full_buf);
					if (ve != HttpError.ERR_NONE) { f.err = ve; f.state = HttpState.MSG_ERROR; break; }
					f.state = HttpState.REQ_LF;
				}
				else if (c == '\n')
				{
					f.err = HttpError.ERR_BARE_LF;
					f.state = HttpState.MSG_ERROR;
				}
				else if (is_target_char(c))
				{
					f.version.len++;
				}
				else
				{
					f.err = HttpError.ERR_BAD_VERSION;
					f.state = HttpState.MSG_ERROR;
				}
				i++;

			case REQ_CR:
				f.state = HttpState.REQ_LF;

			case REQ_LF:
				if (c == '\n')
				{
					f.state = HttpState.HDR_LINE_START;
					i++;
				}
				else
				{
					f.err = HttpError.ERR_BARE_CR;
					f.state = HttpState.MSG_ERROR;
				}

			case HDR_LINE_START:
				if (c == '\r')
				{
					f.state = HttpState.HDR_LF;
					i++;
				}
				else if (c == '\n')
				{
					f.err = HttpError.ERR_BARE_LF;
					f.state = HttpState.MSG_ERROR;
				}
				else if (c == ' ' || c == '\t')
				{
					// RFC 9112 §5.2: obs-fold MUST be rejected
					f.err = HttpError.ERR_OBS_FOLD;
					f.state = HttpState.MSG_ERROR;
				}
				else if (is_tchar(c))
				{
					f.cur_hdr_name.off = i;
					f.cur_hdr_name.len = 1;
					f.state = HttpState.HDR_NAME;
					i++;
				}
				else
				{
					f.err = HttpError.ERR_BAD_TOKEN;
					f.state = HttpState.MSG_ERROR;
				}

			case HDR_NAME:
				if (c == ':')
				{
					f.cur_hdr_val.off = i + 1;
					f.cur_hdr_val.len = 0;
					f.state = HttpState.HDR_OWS_BEFORE;
					i++;
				}
				else if (c == ' ' || c == '\t')
				{
					// RFC 9112 §5.1: no whitespace allowed between field-name and colon
					f.err = HttpError.ERR_HEADER_SPACE;
					f.state = HttpState.MSG_ERROR;
				}
				else if (is_tchar(c))
				{
					f.cur_hdr_name.len++;
					i++;
				}
				else
				{
					f.err = HttpError.ERR_BAD_TOKEN;
					f.state = HttpState.MSG_ERROR;
				}

			case HDR_OWS_BEFORE:
				if (c == ' ' || c == '\t')
				{
					f.cur_hdr_val.off = i + 1;
					i++;
				}
				else if (c == '\r')
				{
					f.cur_hdr_val.len = 0;
					f.state = HttpState.HDR_CR;
					i++;
				}
				else if (c == '\n')
				{
					f.err = HttpError.ERR_BARE_LF;
					f.state = HttpState.MSG_ERROR;
				}
				else if (is_vchar_or_obs(c))
				{
					f.cur_hdr_val.off = i;
					f.cur_hdr_val.len = 1;
					f.cur_val_last_non_ows = i + 1;
					f.state = HttpState.HDR_VALUE;
					i++;
				}
				else
				{
					f.err = HttpError.ERR_BAD_HEADER_VAL;
					f.state = HttpState.MSG_ERROR;
				}

			case HDR_VALUE:
				if (c == '\r')
				{
					f.state = HttpState.HDR_CR;
					i++;
				}
				else if (c == '\n')
				{
					f.err = HttpError.ERR_BARE_LF;
					f.state = HttpState.MSG_ERROR;
				}
				else if (c == ' ' || c == '\t')
				{
					f.cur_hdr_val.len++;
					i++;
				}
				else if (is_vchar_or_obs(c))
				{
					f.cur_hdr_val.len++;
					f.cur_val_last_non_ows = i + 1;
					i++;
				}
				else
				{
					f.err = HttpError.ERR_BAD_HEADER_VAL;
					f.state = HttpState.MSG_ERROR;
				}

			case HDR_CR:
				if (c == '\n')
				{
					HttpError ce = commit_header(f, full_buf);
					if (ce != HttpError.ERR_NONE)
					{
						f.err = ce;
						f.state = HttpState.MSG_ERROR;
						break;
					}
					f.state = HttpState.HDR_LINE_START;
					i++;
				}
				else
				{
					f.err = HttpError.ERR_BARE_CR;
					f.state = HttpState.MSG_ERROR;
				}

			case HDR_LF:
				if (c == '\n')
				{
					i++;
					if (f.has_te_chunked)
					{
						f.chunk_size = 0;
						f.chunk_hex_digits = 0;
						f.state = HttpState.BODY_CHUNK_SIZE;
					}
					else if (f.has_cl && f.content_length > 0)
					{
						f.body_remaining = f.content_length;
						f.state = HttpState.BODY_CONTENT_LENGTH;
					}
					else
					{
						f.state = HttpState.MSG_DONE;
					}
				}
				else
				{
					f.err = HttpError.ERR_BARE_CR;
					f.state = HttpState.MSG_ERROR;
				}

			case BODY_CONTENT_LENGTH:
				f.body_hash = (f.body_hash ^ (ulong)c) * 1099511628211;
				f.body_remaining--;
				i++;
				if (f.body_remaining == 0)
				{
					f.state = HttpState.MSG_DONE;
				}

			case BODY_CHUNK_SIZE:
				int hv = hex_val(c);
				if (hv >= 0)
				{
					if (f.chunk_hex_digits >= 12) { f.err = HttpError.ERR_BAD_CHUNK_HEX; f.state = HttpState.MSG_ERROR; break; }
					f.chunk_size = (f.chunk_size << 4) | (ulong)hv;
					f.chunk_hex_digits++;
					i++;
				}
				else if (c == ';')
				{
					if (f.chunk_hex_digits == 0) { f.err = HttpError.ERR_BAD_CHUNK_HEX; f.state = HttpState.MSG_ERROR; break; }
					f.state = HttpState.BODY_CHUNK_EXT;
					i++;
				}
				else if (c == '\r')
				{
					if (f.chunk_hex_digits == 0) { f.err = HttpError.ERR_BAD_CHUNK_HEX; f.state = HttpState.MSG_ERROR; break; }
					f.state = HttpState.BODY_CHUNK_SIZE_LF;
					i++;
				}
				else
				{
					f.err = HttpError.ERR_BAD_CHUNK_HEX;
					f.state = HttpState.MSG_ERROR;
				}

			case BODY_CHUNK_EXT:
				if (c == '\r')
				{
					f.state = HttpState.BODY_CHUNK_SIZE_LF;
					i++;
				}
				else if (c == '\n')
				{
					f.err = HttpError.ERR_BARE_LF;
					f.state = HttpState.MSG_ERROR;
				}
				else if (c >= 0x20 || c == '\t')
				{
					i++;
				}
				else
				{
					f.err = HttpError.ERR_BAD_CHUNK_HEX;
					f.state = HttpState.MSG_ERROR;
				}

			case BODY_CHUNK_SIZE_LF:
				if (c == '\n')
				{
					i++;
					if (f.chunk_size == 0)
					{
						f.state = HttpState.TRAILER_START;
					}
					else
					{
						f.body_remaining = f.chunk_size;
						f.chunk_count++;
						f.state = HttpState.BODY_CHUNK_DATA;
					}
				}
				else
				{
					f.err = HttpError.ERR_BAD_CHUNK_CRLF;
					f.state = HttpState.MSG_ERROR;
				}

			case BODY_CHUNK_DATA:
				f.body_hash = (f.body_hash ^ (ulong)c) * 1099511628211;
				f.body_remaining--;
				i++;
				if (f.body_remaining == 0)
				{
					f.state = HttpState.BODY_CHUNK_DATA_CR;
				}

			case BODY_CHUNK_DATA_CR:
				if (c == '\r')
				{
					f.state = HttpState.BODY_CHUNK_DATA_LF;
					i++;
				}
				else
				{
					f.err = HttpError.ERR_BAD_CHUNK_CRLF;
					f.state = HttpState.MSG_ERROR;
				}

			case BODY_CHUNK_DATA_LF:
				if (c == '\n')
				{
					f.chunk_size = 0;
					f.chunk_hex_digits = 0;
					f.state = HttpState.BODY_CHUNK_SIZE;
					i++;
				}
				else
				{
					f.err = HttpError.ERR_BAD_CHUNK_CRLF;
					f.state = HttpState.MSG_ERROR;
				}

			case TRAILER_START:
				if (c == '\r')
				{
					f.state = HttpState.TRAILER_LF;
					i++;
				}
				else if (c == '\n')
				{
					f.err = HttpError.ERR_BARE_LF;
					f.state = HttpState.MSG_ERROR;
				}
				else if (c == ' ' || c == '\t')
				{
					f.err = HttpError.ERR_OBS_FOLD;
					f.state = HttpState.MSG_ERROR;
				}
				else if (is_tchar(c))
				{
					f.cur_hdr_name.off = i;
					f.cur_hdr_name.len = 1;
					f.state = HttpState.TRAILER_NAME;
					i++;
				}
				else
				{
					f.err = HttpError.ERR_BAD_TOKEN;
					f.state = HttpState.MSG_ERROR;
				}

			case TRAILER_NAME:
				if (c == ':')
				{
					f.cur_hdr_val.off = i + 1;
					f.cur_hdr_val.len = 0;
					f.state = HttpState.TRAILER_OWS;
					i++;
				}
				else if (is_tchar(c))
				{
					f.cur_hdr_name.len++;
					i++;
				}
				else
				{
					f.err = HttpError.ERR_HEADER_SPACE;
					f.state = HttpState.MSG_ERROR;
				}

			case TRAILER_OWS:
				if (c == ' ' || c == '\t')
				{
					f.cur_hdr_val.off = i + 1;
					i++;
				}
				else if (c == '\r')
				{
					f.state = HttpState.TRAILER_CR;
					i++;
				}
				else if (is_vchar_or_obs(c))
				{
					f.cur_hdr_val.off = i;
					f.cur_hdr_val.len = 1;
					f.state = HttpState.TRAILER_VALUE;
					i++;
				}
				else
				{
					f.err = HttpError.ERR_BAD_HEADER_VAL;
					f.state = HttpState.MSG_ERROR;
				}

			case TRAILER_VALUE:
				if (c == '\r')
				{
					f.state = HttpState.TRAILER_CR;
					i++;
				}
				else if (c == '\n')
				{
					f.err = HttpError.ERR_BARE_LF;
					f.state = HttpState.MSG_ERROR;
				}
				else if (c == ' ' || c == '\t' || is_vchar_or_obs(c))
				{
					f.cur_hdr_val.len++;
					i++;
				}
				else
				{
					f.err = HttpError.ERR_BAD_HEADER_VAL;
					f.state = HttpState.MSG_ERROR;
				}

			case TRAILER_CR:
				if (c == '\n')
				{
					f.trailer_total++;
					f.state = HttpState.TRAILER_START;
					i++;
				}
				else
				{
					f.err = HttpError.ERR_BARE_CR;
					f.state = HttpState.MSG_ERROR;
				}

			case TRAILER_LF:
				if (c == '\n')
				{
					f.state = HttpState.MSG_DONE;
					i++;
				}
				else
				{
					f.err = HttpError.ERR_BARE_CR;
					f.state = HttpState.MSG_ERROR;
				}

			case MSG_DONE:
				break;

			case MSG_ERROR:
				break;
		}
	}
	return i - start_off;
}
