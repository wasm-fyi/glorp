package main

// Boyer-Moore-Horspool byte pattern scanner for streaming multipart boundary detection.

type BMHMatcher struct {
	pattern [96]byte
	patLen  int
	shift   [256]int
}

func (m *BMHMatcher) Init(pat []byte) bool {
	n := len(pat)
	if n == 0 || n > len(m.pattern) {
		return false
	}
	copy(m.pattern[:n], pat)
	m.patLen = n
	for i := 0; i < 256; i++ {
		m.shift[i] = n
	}
	for i := 0; i < n-1; i++ {
		m.shift[m.pattern[i]] = n - 1 - i
	}
	return true
}

// Search returns the index of the first occurrence of pattern in haystack, or -1 if absent.
func (m *BMHMatcher) Search(haystack []byte) int {
	n := m.patLen
	hLen := len(haystack)
	if n == 0 || hLen < n {
		return -1
	}
	last := n - 1
	i := 0
	for i <= hLen-n {
		j := last
		for j >= 0 && haystack[i+j] == m.pattern[j] {
			j--
		}
		if j < 0 {
			return i
		}
		step := m.shift[haystack[i+last]]
		if step < 1 {
			step = 1
		}
		i += step
	}
	return -1
}
