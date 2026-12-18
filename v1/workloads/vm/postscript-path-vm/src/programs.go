package main

func getProgram(idx int) string {
	switch idx {
	case 0:
		return `
		/koch {
			/lvl exch def
			/len exch def
			lvl 0 eq {
				len 0 rlineto
			} {
				/slen len 3 div def
				/nlvl lvl 1 sub def
				slen nlvl koch
				60 rotate
				slen nlvl koch
				-120 rotate
				slen nlvl koch
				60 rotate
				slen nlvl koch
			} ifelse
		} def
		newpath
		100 100 translate
		0 0 moveto
		3 {
			243 3 koch
			-120 rotate
			243 0 translate
		} repeat
		closepath
		pathbbox
		`
	case 1:
		return `
		16 dict begin
		/petal {
			gsave
			0 0 moveto
			25 65 75 85 110 0 curveto
			75 -85 25 -65 0 0 curveto
			closepath
			grestore
		} def
		newpath
		300 300 translate
		0 1 11 {
			/i exch def
			gsave
			i 30 mul rotate
			1.0 i 0.03 mul add 0.85 scale
			petal
			grestore
		} for
		0 0 42 0 360 arc
		closepath
		end
		pathbbox
		`
	case 2:
		return `
		/branch {
			/depth exch def
			/len exch def
			depth 0 gt {
				0 0 moveto
				0 len lineto
				gsave
				0 len translate
				28 rotate
				len 0.72 mul depth 1 sub branch
				grestore
				gsave
				0 len translate
				-32 rotate
				len 0.68 mul depth 1 sub branch
				grestore
			} {
				0 0 moveto
				6 10 -6 10 0 0 curveto
			} ifelse
		} def
		newpath
		250 50 translate
		120 4 branch
		pathbbox
		`
	default:
		return `
		/teeth 16 def
		/r1 80 def
		/r2 98 def
		/step 360 teeth div def
		newpath
		200 200 translate
		0 1 teeth 1 sub {
			/k exch def
			/a0 k step mul def
			/a1 a0 step 0.25 mul add def
			/a2 a0 step 0.55 mul add def
			/a3 a0 step 0.80 mul add def
			k 0 eq {
				r1 a0 cos mul r1 a0 sin mul moveto
			} {
				r1 a0 cos mul r1 a0 sin mul lineto
			} ifelse
			r2 a1 cos mul r2 a1 sin mul
			r2 a2 cos mul r2 a2 sin mul
			r1 a3 cos mul r1 a3 sin mul curveto
		} for
		closepath
		pathbbox
		`
	}
}
