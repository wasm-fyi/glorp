package main

type TargetKind uint8

const (
	VarRequestMethod TargetKind = iota
	VarRequestProtocol
	VarRequestURI
	VarRequestURIRaw
	VarRequestFilename
	VarArgs
	VarArgsNames
	VarRequestHeaders
	VarRequestHeadersNames
	VarRequestCookies
	VarRequestBody
	VarRemoteAddr
	VarResponseStatus
	VarResponseHeaders
	VarResponseBody
	VarTxInboundScore
	VarTxOutboundScore
	VarTxPL1Score
	VarTxPL2Score
	VarTxPL3Score
	VarTxPL4Score
)

type ActionKind uint8

const (
	ActPass ActionKind = iota
	ActBlock
	ActDeny
	ActAllow
)

type Severity uint8

const (
	SevNotice   Severity = 2
	SevWarning  Severity = 3
	SevError    Severity = 4
	SevCritical Severity = 5
)

type Rule struct {
	ID             int32
	Phase          uint8 // 1=ReqHeaders, 2=ReqBody, 3=RespHeaders, 4=RespBody
	ParanoiaLevel  uint8 // 1..4
	Severity       Severity
	Targets        []TargetKind
	Transforms     []TransformID
	OpKind         OperatorKind
	Negated        bool
	PatternStr     string
	IntArg         int64
	ByteLo         byte
	ByteHi         byte
	RegexIdx       int16 // index into compiled regex table
	ACIdx          int16 // index into compiled AC table
	CIDRIdx        int16 // index into CIDR table
	Action         ActionKind
	ScoreDelta     int16  // anomaly score increment (inbound if phase<=2, outbound if phase>=3)
	SetTag         uint16 // bitmask of OWASP attack category tags
	Chain          *Rule  // ModSecurity chained sub-rule
	SkipAfterRule  int32  // skip forward to rule ID if matched
}

const (
	TagProtocol   uint16 = 1 << 0
	TagLFI        uint16 = 1 << 1
	TagRFI        uint16 = 1 << 2
	TagRCE        uint16 = 1 << 3
	TagPHP        uint16 = 1 << 4
	TagNodeJS     uint16 = 1 << 5
	TagJava       uint16 = 1 << 6
	TagXSS        uint16 = 1 << 7
	TagSQLi       uint16 = 1 << 8
	TagSmuggling  uint16 = 1 << 9
	TagInfoLeak   uint16 = 1 << 10
	TagBlocked    uint16 = 1 << 11
)

type CompiledRuleSet struct {
	Phases  [5][]Rule // indexed 1..4
	Regexes []CompiledRegex
	ACs     []AhoCorasick
	CIDRs   [][]CIDRRange
}

func compileCRSRuleSet() CompiledRuleSet {
	initACCharMap()
	rs := CompiledRuleSet{}

	addRx := func(pat string) int16 {
		id := int16(len(rs.Regexes))
		rs.Regexes = append(rs.Regexes, compileRegex(pat))
		return id
	}
	addAC := func(pats []string) int16 {
		id := int16(len(rs.ACs))
		rs.ACs = append(rs.ACs, buildAhoCorasick(pats))
		return id
	}
	addCIDR := func(list []CIDRRange) int16 {
		id := int16(len(rs.CIDRs))
		rs.CIDRs = append(rs.CIDRs, list)
		return id
	}

	// Precompile Aho-Corasick multi-pattern dictionaries (OWASP CRS *.data files)
	acLfiFiles := addAC([]string{
		"/etc/passwd", "/etc/shadow", "/etc/hosts", "/proc/self/environ",
		"/proc/version", "win.ini", "boot.ini", "system32/cmd.exe",
		"web.config", ".htaccess", ".git/config", ".env", "wp-config.php",
		"id_rsa", "authorized_keys",
	})
	acUnixCmds := addAC([]string{
		"/bin/sh", "/bin/bash", "/bin/dash", "/usr/bin/curl", "/usr/bin/wget",
		"nc -e", "ncat ", "bash -i", "python -c", "perl -e", "ruby -e",
		"chmod 777", "chown ", "whoami", "uname -a", "cat /etc", "id;uname",
		"mkfifo", "base64 -d", "eval(", "exec(",
	})
	acWinCmds := addAC([]string{
		"cmd.exe", "powershell", "pwsh", "certutil", "bitsadmin", "mshta",
		"regsvr32", "rundll32", "wscript", "cscript", "net user", "net localgroup",
		"tasklist", "ipconfig", "systeminfo", "schtasks", "wmic ",
	})
	acSqliTokens := addAC([]string{
		"union select", "union all select", "information_schema", "load_file(",
		"into outfile", "into dumpfile", "waitfor delay", "pg_sleep(",
		"benchmark(", "xp_cmdshell", "extractvalue(", "updatexml(",
		"group_concat(", "char(0x", "having 1=1", "order by 1--",
	})
	acXssVectors := addAC([]string{
		"<script", "javascript:", "onerror=", "onload=", "onmouseover=",
		"onfocus=", "document.cookie", "document.domain", "window.location",
		"eval(", "fromcharcode", "<iframe", "<svg/onload", "srcdoc=",
		"alert(", "prompt(", "confirm(",
	})
	acJavaSsti := addAC([]string{
		"${jndi:ldap://", "${jndi:rmi://", "${jndi:dns://", "${jndi:iiop://",
		"java.lang.runtime", "processbuilder", "getruntime().exec",
		"__class__", "__mro__", "__subclasses__", "__globals__",
		"constructor.constructor", "child_process", "require('fs')",
	})
	acRespLeaks := addAC([]string{
		"sql syntax", "mysql_fetch", "ora-01756", "pg_query():",
		"sqlite3::query", "stack trace:", "exception in thread",
		"fatal error:", "warning: include(", "root:x:0:0:",
		"microsoft ole db provider", "unclosed quotation mark",
	})
	acScanners := addAC([]string{
		"sqlmap", "nikto", "nessus", "acunetix", "masscan", "zgrab",
		"gobuster", "ffuf", "nuclei", "wpscan", "burpsuite",
	})

	// Internal/blocked IP ranges (10.0.0.0/8, 192.168.0.0/16, 198.51.100.0/24 threat feed)
	cidrThreat := addCIDR([]CIDRRange{
		{net: (198 << 24) | (51 << 16) | (100 << 8), mask: 0xFFFFFF00},
		{net: (203 << 24) | (0 << 16) | (113 << 8), mask: 0xFFFFFF00},
		{net: (185 << 24) | (220 << 16) | (101 << 8), mask: 0xFFFFFF00},
	})

	// ========================================================================
	// PHASE 1: Request Headers (911xxx, 913xxx, 920xxx, 921xxx)
	// ========================================================================
	rs.Phases[1] = []Rule{
		// 911100: Method enforcement (chained with protocol check)
		{
			ID: 911100, Phase: 1, ParanoiaLevel: 1, Severity: SevCritical,
			Targets:    []TargetKind{VarRequestMethod},
			Transforms: []TransformID{TNone},
			OpKind:     OpRx, Negated: true,
			RegexIdx:   addRx(`^(?:GET|HEAD|POST|PUT|DELETE|PATCH|OPTIONS)$`),
			Action:     ActBlock, ScoreDelta: 5, SetTag: TagProtocol,
		},
		// 913100: Known security scanner User-Agent / headers
		{
			ID: 913100, Phase: 1, ParanoiaLevel: 1, Severity: SevCritical,
			Targets:    []TargetKind{VarRequestHeaders},
			Transforms: []TransformID{TLowercase},
			OpKind:     OpPm, ACIdx: acScanners,
			Action:     ActBlock, ScoreDelta: 5, SetTag: TagProtocol,
		},
		// 913110: Threat-intel CIDR match (PL2)
		{
			ID: 913110, Phase: 1, ParanoiaLevel: 2, Severity: SevWarning,
			Targets:    []TargetKind{VarRemoteAddr},
			Transforms: []TransformID{TNone},
			OpKind:     OpIpMatch, CIDRIdx: cidrThreat,
			Action:     ActBlock, ScoreDelta: 3, SetTag: TagProtocol,
		},
		// 920100: Invalid HTTP protocol version
		{
			ID: 920100, Phase: 1, ParanoiaLevel: 1, Severity: SevWarning,
			Targets:    []TargetKind{VarRequestProtocol},
			Transforms: []TransformID{TNone},
			OpKind:     OpRx, Negated: true,
			RegexIdx:   addRx(`^HTTP/(?:1\.0|1\.1|2|2\.0|3)$`),
			Action:     ActBlock, ScoreDelta: 3, SetTag: TagProtocol,
		},
		// 920170: GET or HEAD with non-empty Request Body (chained rule!)
		{
			ID: 920170, Phase: 1, ParanoiaLevel: 1, Severity: SevCritical,
			Targets:    []TargetKind{VarRequestMethod},
			Transforms: []TransformID{TNone},
			OpKind:     OpRx, RegexIdx: addRx(`^(?:GET|HEAD)$`),
			Action:     ActBlock, ScoreDelta: 5, SetTag: TagProtocol,
			Chain: &Rule{
				ID: 920171, Phase: 1, ParanoiaLevel: 1,
				Targets:    []TargetKind{VarRequestHeaders},
				Transforms: []TransformID{TLowercase},
				OpKind:     OpRx, RegexIdx: addRx(`content-length:\s*[1-9]`),
			},
		},
		// 920220: URL encoding abuse (invalid %xx sequence in raw URI)
		{
			ID: 920220, Phase: 1, ParanoiaLevel: 1, Severity: SevWarning,
			Targets:    []TargetKind{VarRequestURIRaw},
			Transforms: []TransformID{TNone},
			OpKind:     OpRx, RegexIdx: addRx(`%(?:[^0-9a-fA-FuU]|[0-9a-fA-F][^0-9a-fA-F])`),
			Action:     ActBlock, ScoreDelta: 3, SetTag: TagProtocol,
		},
		// 920230: Multiple URL encoding detection (%25xx) (PL2)
		{
			ID: 920230, Phase: 1, ParanoiaLevel: 2, Severity: SevWarning,
			Targets:    []TargetKind{VarRequestURIRaw},
			Transforms: []TransformID{TNone},
			OpKind:     OpRx, RegexIdx: addRx(`%25[0-9a-fA-F]{2}`),
			Action:     ActBlock, ScoreDelta: 3, SetTag: TagProtocol,
		},
		// 920250: UTF-8 encoding validation on URI & headers
		{
			ID: 920250, Phase: 1, ParanoiaLevel: 1, Severity: SevError,
			Targets:    []TargetKind{VarRequestURI, VarRequestHeaders},
			Transforms: []TransformID{TUrlDecodeUni},
			OpKind:     OpValidateUtf8,
			Action:     ActBlock, ScoreDelta: 4, SetTag: TagProtocol,
		},
		// 920270: Validate printable ASCII byte range on URI (PL2)
		{
			ID: 920270, Phase: 1, ParanoiaLevel: 2, Severity: SevCritical,
			Targets:    []TargetKind{VarRequestURI},
			Transforms: []TransformID{TUrlDecodeUni},
			OpKind:     OpValidateByteRange, ByteLo: 0x20, ByteHi: 0x7E,
			Action:     ActBlock, ScoreDelta: 5, SetTag: TagProtocol,
		},
		// 921110: HTTP Request Smuggling (CL.TE / TE.CL conflict in headers)
		{
			ID: 921110, Phase: 1, ParanoiaLevel: 1, Severity: SevCritical,
			Targets:    []TargetKind{VarRequestHeaders},
			Transforms: []TransformID{TLowercase},
			OpKind:     OpContains, PatternStr: "transfer-encoding:",
			Action:     ActBlock, ScoreDelta: 5, SetTag: TagSmuggling,
			Chain: &Rule{
				ID: 921111, Phase: 1, ParanoiaLevel: 1,
				Targets:    []TargetKind{VarRequestHeaders},
				Transforms: []TransformID{TLowercase},
				OpKind:     OpContains, PatternStr: "content-length:",
			},
		},
		// 921120: HTTP Response Splitting / CRLF Injection
		{
			ID: 921120, Phase: 1, ParanoiaLevel: 1, Severity: SevCritical,
			Targets:    []TargetKind{VarRequestURIRaw, VarRequestHeaders, VarRequestCookies},
			Transforms: []TransformID{TUrlDecodeUni},
			OpKind:     OpRx, RegexIdx: addRx(`(?i)(?:\r|\n)\s*(?:set-cookie|location|content-type|http/1\.)`),
			Action:     ActBlock, ScoreDelta: 5, SetTag: TagSmuggling,
		},
		// 930100: Path Traversal Attack (/../) in URI & filename
		{
			ID: 930100, Phase: 1, ParanoiaLevel: 1, Severity: SevCritical,
			Targets:    []TargetKind{VarRequestURIRaw, VarRequestFilename},
			Transforms: []TransformID{TUrlDecodeUni, TRemoveNulls, TLowercase},
			OpKind:     OpRx, RegexIdx: addRx(`(?:\.\./|\.\.\\|%2e%2e)`),
			Action:     ActBlock, ScoreDelta: 5, SetTag: TagLFI,
		},
		// 930120: OS File Access Attempt via Aho-Corasick after path normalization
		{
			ID: 930120, Phase: 1, ParanoiaLevel: 1, Severity: SevCritical,
			Targets:    []TargetKind{VarRequestURI, VarRequestFilename, VarRequestHeaders},
			Transforms: []TransformID{TUrlDecodeUni, TNormalizePathWin, TRemoveNulls, TLowercase},
			OpKind:     OpPm, ACIdx: acLfiFiles,
			Action:     ActBlock, ScoreDelta: 5, SetTag: TagLFI,
		},
	}

	// ========================================================================
	// PHASE 2: Request Body & Arguments (930xxx-949xxx)
	// ========================================================================
	rs.Phases[2] = []Rule{
		// 930110: Path traversal in ARGS & BODY (double-decoded + normalized)
		{
			ID: 930110, Phase: 2, ParanoiaLevel: 1, Severity: SevCritical,
			Targets:    []TargetKind{VarArgs, VarRequestBody},
			Transforms: []TransformID{TUrlDecodeUni, TUrlDecodeUni, TNormalizePathWin, TRemoveNulls},
			OpKind:     OpPm, ACIdx: acLfiFiles,
			Action:     ActBlock, ScoreDelta: 5, SetTag: TagLFI,
		},
		// 931100: Remote File Inclusion (RFI) via URL/wrapper schemes
		{
			ID: 931100, Phase: 2, ParanoiaLevel: 1, Severity: SevCritical,
			Targets:    []TargetKind{VarArgs, VarRequestBody},
			Transforms: []TransformID{TUrlDecodeUni, THtmlEntityDecode, TLowercase},
			OpKind:     OpRx, RegexIdx: addRx(`(?:php://|expect://|phar://|zip://|data://|file:///|gopher://|dict://)`),
			Action:     ActBlock, ScoreDelta: 5, SetTag: TagRFI | TagPHP,
		},
		// 932100: Unix Remote Command Execution (chained urlDecodeUni + cmdLine + AC)
		{
			ID: 932100, Phase: 2, ParanoiaLevel: 1, Severity: SevCritical,
			Targets:    []TargetKind{VarArgs, VarArgsNames, VarRequestBody, VarRequestCookies},
			Transforms: []TransformID{TUrlDecodeUni, THtmlEntityDecode, TCmdLine},
			OpKind:     OpPm, ACIdx: acUnixCmds,
			Action:     ActBlock, ScoreDelta: 5, SetTag: TagRCE,
		},
		// 932105: Unix Shell Metacharacter & Subshell Command Injection
		{
			ID: 932105, Phase: 2, ParanoiaLevel: 1, Severity: SevCritical,
			Targets:    []TargetKind{VarArgs, VarRequestBody},
			Transforms: []TransformID{TUrlDecodeUni, TCmdLine},
			OpKind:     OpRx, RegexIdx: addRx(`(?:;|\||&&|\$\(|` + "`" + `)\s*(?:cat|ls|id|sh|bash|curl|wget|nc|python|perl|awk|sed|chmod|rm|ping)\b`),
			Action:     ActBlock, ScoreDelta: 5, SetTag: TagRCE,
		},
		// 932110: Windows Command Injection (t:cmdLine defeats c^m"d.e'x^e obfuscation!)
		{
			ID: 932110, Phase: 2, ParanoiaLevel: 1, Severity: SevCritical,
			Targets:    []TargetKind{VarArgs, VarRequestBody, VarRequestHeaders},
			Transforms: []TransformID{TUrlDecodeUni, THtmlEntityDecode, TCmdLine},
			OpKind:     OpPm, ACIdx: acWinCmds,
			Action:     ActBlock, ScoreDelta: 5, SetTag: TagRCE,
		},
		// 932160: Unix Shell $IFS / brace-expansion evasion (PL2)
		{
			ID: 932160, Phase: 2, ParanoiaLevel: 2, Severity: SevCritical,
			Targets:    []TargetKind{VarArgs, VarRequestBody},
			Transforms: []TransformID{TUrlDecodeUni, TRemoveNulls},
			OpKind:     OpRx, RegexIdx: addRx(`(?:\$\{?IFS\}?|\{[a-z]+,/[a-z/]+\})`),
			Action:     ActBlock, ScoreDelta: 5, SetTag: TagRCE,
		},
		// 933100: PHP Injection & Serialization gadgets
		{
			ID: 933100, Phase: 2, ParanoiaLevel: 1, Severity: SevCritical,
			Targets:    []TargetKind{VarArgs, VarRequestBody},
			Transforms: []TransformID{TUrlDecodeUni, TRemoveComments, TLowercase},
			OpKind:     OpRx, RegexIdx: addRx(`(?:<\?php|o:[0-9]+:"[a-z_]+":[0-9]+:\{|system\(|passthru\(|shell_exec\(|proc_open\()`),
			Action:     ActBlock, ScoreDelta: 5, SetTag: TagPHP,
		},
		// 934100: NodeJS / Java / Log4Shell JNDI / Python SSTI Injection
		{
			ID: 934100, Phase: 2, ParanoiaLevel: 1, Severity: SevCritical,
			Targets:    []TargetKind{VarArgs, VarRequestHeaders, VarRequestCookies, VarRequestBody},
			Transforms: []TransformID{TUrlDecodeUni, THtmlEntityDecode, TJsDecode, TLowercase},
			OpKind:     OpPm, ACIdx: acJavaSsti,
			Action:     ActBlock, ScoreDelta: 5, SetTag: TagJava | TagNodeJS,
		},
		// 934110: Log4Shell obfuscated nested lookup ${${lower:j}ndi:...}
		{
			ID: 934110, Phase: 2, ParanoiaLevel: 1, Severity: SevCritical,
			Targets:    []TargetKind{VarRequestURI, VarArgs, VarRequestHeaders, VarRequestBody},
			Transforms: []TransformID{TUrlDecodeUni, TLowercase},
			OpKind:     OpRx, RegexIdx: addRx(`\$\{[^}]*\$\{(?:lower|upper|env|sys|date|ctx):`),
			Action:     ActBlock, ScoreDelta: 5, SetTag: TagJava,
		},
		// 934130: Base64-encoded command / script smuggling in query/body (PL3)
		{
			ID: 934130, Phase: 2, ParanoiaLevel: 3, Severity: SevError,
			Targets:    []TargetKind{VarArgs},
			Transforms: []TransformID{TUrlDecode, TBase64Decode, TCmdLine},
			OpKind:     OpPm, ACIdx: acUnixCmds,
			Action:     ActBlock, ScoreDelta: 4, SetTag: TagRCE,
		},
		// 941100: XSS Detection via libinjection (@detectXSS) with full Coraza transform chain
		{
			ID: 941100, Phase: 2, ParanoiaLevel: 1, Severity: SevCritical,
			Targets:    []TargetKind{VarRequestURI, VarArgs, VarArgsNames, VarRequestCookies, VarRequestBody},
			Transforms: []TransformID{TUrlDecodeUni, THtmlEntityDecode, TJsDecode, TRemoveNulls},
			OpKind:     OpDetectXSS,
			Action:     ActBlock, ScoreDelta: 5, SetTag: TagXSS,
		},
		// 941110: XSS Multi-Pattern Vector Scanner (@pm)
		{
			ID: 941110, Phase: 2, ParanoiaLevel: 1, Severity: SevCritical,
			Targets:    []TargetKind{VarArgs, VarRequestBody, VarRequestHeaders},
			Transforms: []TransformID{TUrlDecodeUni, THtmlEntityDecode, TRemoveComments, TCompressWhitespace, TLowercase},
			OpKind:     OpPm, ACIdx: acXssVectors,
			Action:     ActBlock, ScoreDelta: 5, SetTag: TagXSS,
		},
		// 941160: NoScript / SVG / Event-handler XSS regex with comment stripping
		{
			ID: 941160, Phase: 2, ParanoiaLevel: 2, Severity: SevCritical,
			Targets:    []TargetKind{VarArgs, VarRequestBody},
			Transforms: []TransformID{TUrlDecodeUni, THtmlEntityDecode, TJsDecode, TRemoveComments, TLowercase},
			OpKind:     OpRx, RegexIdx: addRx(`(?:<[^>]+on[a-z]+\s*=|javascript\s*:|document\.(?:cookie|write|location)|window\[)`),
			Action:     ActBlock, ScoreDelta: 5, SetTag: TagXSS,
		},
		// 942100: SQL Injection Detection via libinjection (@detectSQLi)
		{
			ID: 942100, Phase: 2, ParanoiaLevel: 1, Severity: SevCritical,
			Targets:    []TargetKind{VarArgs, VarArgsNames, VarRequestCookies, VarRequestBody},
			Transforms: []TransformID{TUrlDecodeUni, THtmlEntityDecode, TReplaceComments, TCompressWhitespace},
			OpKind:     OpDetectSQLi,
			Action:     ActBlock, ScoreDelta: 5, SetTag: TagSQLi,
		},
		// 942101: SQL Injection raw pass (catches comment-based evasion before comment removal!)
		{
			ID: 942101, Phase: 2, ParanoiaLevel: 1, Severity: SevCritical,
			Targets:    []TargetKind{VarArgs, VarRequestBody},
			Transforms: []TransformID{TUrlDecodeUni, TRemoveNulls},
			OpKind:     OpDetectSQLi,
			Action:     ActBlock, ScoreDelta: 5, SetTag: TagSQLi,
		},
		// 942120: SQL Injection multi-pattern keywords (@pm) after comment stripping
		{
			ID: 942120, Phase: 2, ParanoiaLevel: 1, Severity: SevCritical,
			Targets:    []TargetKind{VarArgs, VarRequestCookies, VarRequestBody},
			Transforms: []TransformID{TUrlDecodeUni, TReplaceComments, TCompressWhitespace, TLowercase},
			OpKind:     OpPm, ACIdx: acSqliTokens,
			Action:     ActBlock, ScoreDelta: 5, SetTag: TagSQLi,
		},
		// 942130: SQL Tautology detection (e.g., ' OR '1'='1, 1=1, 'a'='a)
		{
			ID: 942130, Phase: 2, ParanoiaLevel: 1, Severity: SevCritical,
			Targets:    []TargetKind{VarArgs, VarRequestBody},
			Transforms: []TransformID{TUrlDecodeUni, TRemoveComments, TCompressWhitespace, TLowercase},
			OpKind:     OpRx, RegexIdx: addRx(`(?:'|")\s*(?:or|and|\|\||&&)\s*(?:'?[0-9a-z]+'?\s*=\s*'?[0-9a-z]+'?)`),
			Action:     ActBlock, ScoreDelta: 5, SetTag: TagSQLi,
		},
		// 942180: Blind SQLi time-based / boolean-based regex (PL2)
		{
			ID: 942180, Phase: 2, ParanoiaLevel: 2, Severity: SevCritical,
			Targets:    []TargetKind{VarArgs, VarRequestBody},
			Transforms: []TransformID{TUrlDecodeUni, TRemoveWhitespace, TLowercase},
			OpKind:     OpRx, RegexIdx: addRx(`(?:sleep\([0-9]+\)|benchmark\([0-9]+,|waitfordelay|pg_sleep\([0-9]+\))`),
			Action:     ActBlock, ScoreDelta: 5, SetTag: TagSQLi,
		},
		// 942200: Stacked query / Hex-encoded SQLi probe (PL3)
		{
			ID: 942200, Phase: 2, ParanoiaLevel: 3, Severity: SevError,
			Targets:    []TargetKind{VarArgs, VarRequestBody},
			Transforms: []TransformID{TUrlDecodeUni, TLowercase},
			OpKind:     OpRx, RegexIdx: addRx(`;\s*(?:select|insert|update|delete|drop|alter|exec|declare)\b`),
			Action:     ActBlock, ScoreDelta: 4, SetTag: TagSQLi,
		},
		// 942430: Restricted SQL character anomaly detection (PL4)
		{
			ID: 942430, Phase: 2, ParanoiaLevel: 4, Severity: SevWarning,
			Targets:    []TargetKind{VarArgs},
			Transforms: []TransformID{TUrlDecodeUni},
			OpKind:     OpRx, RegexIdx: addRx(`['";\(\)\-\*]{3,}`),
			Action:     ActBlock, ScoreDelta: 3, SetTag: TagSQLi,
		},
		// 949110: Inbound Anomaly Score Exceeded (Threshold >= 5 -> DENY!)
		{
			ID: 949110, Phase: 2, ParanoiaLevel: 1, Severity: SevCritical,
			Targets:    []TargetKind{VarTxInboundScore},
			Transforms: []TransformID{TNone},
			OpKind:     OpGe, IntArg: 5,
			Action:     ActDeny, ScoreDelta: 0, SetTag: TagBlocked,
		},
	}

	// ========================================================================
	// PHASE 3: Response Headers (950xxx)
	// ========================================================================
	rs.Phases[3] = []Rule{
		// 950100: Missing security headers or server banner leakage (PL2)
		{
			ID: 950100, Phase: 3, ParanoiaLevel: 2, Severity: SevNotice,
			Targets:    []TargetKind{VarResponseHeaders},
			Transforms: []TransformID{TLowercase},
			OpKind:     OpRx, RegexIdx: addRx(`(?:x-powered-by:\s*php/|server:\s*apache/[0-9])`),
			Action:     ActBlock, ScoreDelta: 2, SetTag: TagInfoLeak,
		},
	}

	// ========================================================================
	// PHASE 4: Response Body Data Leakage (951xxx-959xxx)
	// ========================================================================
	rs.Phases[4] = []Rule{
		// 951100: SQL / PHP / Java / /etc/passwd leakage in response body (chained with status check!)
		{
			ID: 951100, Phase: 4, ParanoiaLevel: 1, Severity: SevError,
			Targets:    []TargetKind{VarResponseStatus},
			Transforms: []TransformID{TNone},
			OpKind:     OpGe, IntArg: 200,
			Action:     ActBlock, ScoreDelta: 4, SetTag: TagInfoLeak,
			Chain: &Rule{
				ID: 951101, Phase: 4, ParanoiaLevel: 1,
				Targets:    []TargetKind{VarResponseBody},
				Transforms: []TransformID{TLowercase},
				OpKind:     OpPm, ACIdx: acRespLeaks,
			},
		},
		// 959100: Outbound Anomaly Score Exceeded (Threshold >= 4 -> DENY!)
		{
			ID: 959100, Phase: 4, ParanoiaLevel: 1, Severity: SevCritical,
			Targets:    []TargetKind{VarTxOutboundScore},
			Transforms: []TransformID{TNone},
			OpKind:     OpGe, IntArg: 4,
			Action:     ActDeny, ScoreDelta: 0, SetTag: TagBlocked,
		},
	}

	return rs
}
