module corpus;

// Pipelined HTTP/1.1 stream: GET, POST (Content-Length), chunked POST with extensions & trailers, DELETE
const char* PIPELINED_STREAM =
	"GET /api/v1/items?limit=20&sort=asc HTTP/1.1\r\n"
	"Host: api.example.org:8443\r\n"
	"User-Agent: glorp-client/1.0\r\n"
	"Accept: application/json\r\n"
	"Connection: keep-alive\r\n"
	"\r\n"
	"POST /api/v1/events HTTP/1.1\r\n"
	"Host: api.example.org:8443\r\n"
	"Content-Type: application/json\r\n"
	"Content-Length: 28\r\n"
	"Content-Length: 28\r\n"
	"\r\n"
	"{\"ok\":true,\"count\":42,\"n\":1}"
	"POST /api/v1/upload HTTP/1.1\r\n"
	"Host: upload.example.org\r\n"
	"Transfer-Encoding: chunked\r\n"
	"\r\n"
	"5;ext=1\r\n"
	"Hello\r\n"
	"a;name=\"val\"\r\n"
	", Wasmfyi!\r\n"
	"0\r\n"
	"X-Checksum: 9f8e7d\r\n"
	"X-Trailer-Flag: yes\r\n"
	"\r\n"
	"DELETE /api/v1/sessions/current HTTP/1.0\r\n"
	"Host: api.example.org\r\n"
	"X-Trace-Id: abc-123-xyz\r\n"
	"\r\n";

const uint PIPELINED_LEN = 544;

// Negative / smuggling / RFC 9112 violation cases
const char* BAD_OBS_FOLD =
	"GET / HTTP/1.1\r\n"
	"Host: example.com\r\n"
	"X-Folded: line1\r\n"
	" line2\r\n"
	"\r\n";

const char* BAD_CL_TE =
	"POST /submit HTTP/1.1\r\n"
	"Host: victim.internal\r\n"
	"Content-Length: 10\r\n"
	"Transfer-Encoding: chunked\r\n"
	"\r\n"
	"0\r\n\r\n";

const char* BAD_CONFLICT_CL =
	"POST /pay HTTP/1.1\r\n"
	"Host: bank.internal\r\n"
	"Content-Length: 5\r\n"
	"Content-Length: 12\r\n"
	"\r\n"
	"hello";

const char* BAD_HDR_SPACE =
	"GET /admin HTTP/1.1\r\n"
	"Host : evil.com\r\n"
	"\r\n";

const char* BAD_BARE_LF =
	"GET / HTTP/1.1\n"
	"Host: a.com\r\n\r\n";

const char* BAD_CHUNK_CRLF =
	"POST /c HTTP/1.1\r\n"
	"Host: a.com\r\n"
	"Transfer-Encoding: chunked\r\n\r\n"
	"3\r\n"
	"abXX\r\n"
	"0\r\n\r\n";

fn uint cstrlen(char* s)
{
	uint n = 0;
	while (s[n] != 0) n++;
	return n;
}
