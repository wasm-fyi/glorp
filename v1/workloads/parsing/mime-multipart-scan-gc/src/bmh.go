package main

// Boyer-Moore-Horspool boundary matcher for RFC 2046 "--boundary" markers.

type BMHMatcher struct {
	Pat     [128]byte
	PatLen  int
	BadChar [256]int
}

func (m *BMHMatcher) Init(boundary []byte) bool {
	if len(boundary) == 0 || len(boundary)+2 > len(m.Pat) {
		return false
	}
	m.Pat[0] = '-'
	m.Pat[1] = '-'
	copy(m.Pat[2:], boundary)
	m.PatLen = len(boundary) + 2

	for i := 0; i < 256; i++ {
		m.BadChar[i] = m.PatLen
	}
	for i := 0; i < m.PatLen-1; i++ {
		m.BadChar[m.Pat[i]] = m.PatLen - 1 - i
	}
	return true
}

// Search returns index in data[start:] of the next "--boundary" pattern, or -1.
func (m *BMHMatcher) Search(data []byte, start int) int {
	n := len(data)
	plen := m.PatLen
	if plen <= 0 || start+plen > n {
		return -1
	}
	i := start
	for i <= n-plen {
		j := plen - 1
		for j >= 0 && data[i+j] == m.Pat[j] {
			j--
		}
		if j < 0 {
			return i
		}
		shift := m.BadChar[data[i+plen-1]]
		if shift <= 0 {
			shift = 1
		}
		i += shift
	}
	return -1
}

// NextBoundary finds the next valid RFC 2046 boundary line starting at or after pos.
// Returns: lineStart (start of optional preceding \r\n or of --boundary if at pos==0),
// afterLine (index of first byte of next part or epilogue), isClose (true if --boundary--), found.
func (m *BMHMatcher) NextBoundary(data []byte, pos int) (lineStart int, afterLine int, isClose bool, found bool) {
	cur := pos
	n := len(data)
	for cur < n {
		idx := m.Search(data, cur)
		if idx < 0 {
			return -1, -1, false, false
		}
		// Must be at start of buffer or immediately preceded by \n (or \r\n)
		ls := idx
		validBOL := false
		if idx == 0 {
			validBOL = true
		} else if data[idx-1] == '\n' {
			validBOL = true
			if idx >= 2 && data[idx-2] == '\r' {
				ls = idx - 2
			} else {
				ls = idx - 1
			}
		} else if data[idx-1] == '\r' {
			validBOL = true
			ls = idx - 1
		}

		if !validBOL {
			cur = idx + 1
			continue
		}
		if ls < pos {
			ls = pos
		}

		after := idx + m.PatLen
		closeFlag := false
		if after+1 < n && data[after] == '-' && data[after+1] == '-' {
			closeFlag = true
			after += 2
		}
		// Skip optional transport padding (SP / HTAB) per RFC 2046 5.1.1
		for after < n && (data[after] == ' ' || data[after] == '\t') {
			after++
		}
		// Must end with CRLF, LF, or EOF
		if after == n {
			return ls, after, closeFlag, true
		}
		if data[after] == '\r' && after+1 < n && data[after+1] == '\n' {
			return ls, after + 2, closeFlag, true
		}
		if data[after] == '\n' {
			return ls, after + 1, closeFlag, true
		}

		cur = idx + 1
	}
	return -1, -1, false, false
}
