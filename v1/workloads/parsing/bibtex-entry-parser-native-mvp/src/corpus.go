package main

const katBibTeX = `
@comment{This outer comment should be ignored completely}
@preamble{"\providecommand{\noopsort}[1]{}"}

@string{jan = "January"}
@string{feb = "February"}
@string{proc = "Proceedings of the"}
@string{conf = proc # " {PLDI} Symposium"}

@INPROCEEDINGS{smith2025simd,
  Author = {{Barnes and Noble} and Smith, Alice and Bob {van der Waals}},
  Title = "On {\"{O}}ptimal {SIMD} \"Bitmask\" {Parsing} in {WebAssembly}",
  Booktitle = conf # " (2025)",
  Month = feb,
  Year = 2025,
  Pages = {101--124},
}
`

const corpusBibTeX = `
@string{jan = "January"}
@string{feb = "February"}
@string{mar = "March"}
@string{apr = "April"}
@string{may = "May"}
@string{jun = "June"}
@string{jul = "July"}
@string{aug = "August"}
@string{sep = "September"}
@string{oct = "October"}
@string{nov = "November"}
@string{dec = "December"}
@string{acm_sigplan = "{ACM} {SIGPLAN} Notices"}
@string{ieee_tpds = "{IEEE} Trans. Parallel Distrib. Syst."}
@string{vldb = "Proc. {VLDB} Endow."}
@string{osdi_base = "Proceedings of the {USENIX} {OSDI}"}
@string{sosp_base = "Proceedings of the {ACM} {SOSP}"}
@string{mit_press = "{MIT} Press"}

@article{knuth1984literate,
  author = {Donald E. Knuth},
  title = {Literate Programming},
  journal = {The Computer Journal},
  year = 1984,
  volume = {27},
  number = {2},
  pages = {97--111},
  month = may,
}

@article{lamport1978time,
  author = {Leslie Lamport},
  title = {Time, Clocks, and the Ordering of Events in a Distributed System},
  journal = {Commun. {ACM}},
  year = 1978,
  volume = {21},
  number = {7},
  pages = {558--565},
  month = jul,
}

@inproceedings{haas2017webassembly,
  author = {Andreas Haas and Andreas Rossberg and Derek L. Schuff and Ben L. Titzer and Michael Holman and Dan Gohman and Luke Wagner and Alon Zakai and JF Bastien},
  title = {Bringing the Web Up to Speed with {WebAssembly}},
  booktitle = acm_sigplan # " ({PLDI} 2017)",
  year = 2017,
  pages = {185--200},
  month = jun,
}

@inproceedings{langdale2019simdjson,
  author = {Geoff Langdale and Daniel Lemire},
  title = {Parsing Gigabytes of {JSON} per Second},
  booktitle = vldb,
  year = 2019,
  volume = {28},
  number = {6},
  pages = {941--960},
  month = nov,
}

@article{patashnik1988bibtexing,
  author = {Oren Patashnik},
  title = "{BibTeXing}: Documentation for General {BibTeX} Users",
  journal = {CTAN Archive},
  year = 1988,
  month = feb,
}

@book{aho2006compilers,
  author = {Alfred V. Aho and Monica S. Lam and Ravi Sethi and Jeffrey D. Ullman},
  title = {Compilers: Principles, Techniques, and Tools},
  publisher = {Addison-Wesley},
  year = 2006,
  edition = {2nd},
}

@techreport{rossberg2022wasm2,
  author = {Andreas Rossberg},
  title = "{WebAssembly} Core Specification Version 2.0",
  institution = {{W3C} Working Group},
  year = 2022,
  month = apr,
}

@inproceedings(watt2018mechanising,
  author = {Conrad Watt},
  title = {Mechanising and Verifying the {WebAssembly} Specification},
  booktitle = acm_sigplan # " ({CPP} 2018)",
  year = 2018,
  pages = {53--65},
  month = jan,
)

@article{boncz2005monetdb,
  author = {Peter A. Boncz and Marcin Zukowski and Niels Nes},
  title = {{MonetDB/X100}: Hyper-Pipelining Query Execution},
  journal = {CIDR},
  year = 2005,
  pages = {225--237},
}

@inproceedings{jangda2019not,
  author = {Abhinav Jangda and Bobby Powers and Emery D. Berger and Arjun Guha},
  title = {Not So Fast: Analyzing the Performance of {WebAssembly} vs. Native Code},
  booktitle = osdi_base # " / {ATC}",
  year = 2019,
  pages = {107--120},
  month = jul,
}

@article{debray2000compiler,
  author = {Saumya K. Debray and William Evans and Robert Muth and Bjorn De Sutter},
  title = {Compiler Techniques for Code Compaction},
  journal = {{ACM} Trans. Program. Lang. Syst.},
  year = 2000,
  volume = {22},
  number = {2},
  pages = {378--415},
  month = mar,
}

@misc{ietf2005rfc4180,
  author = {Yakov Shafranovich},
  title = {Common Format and {MIME} Type for Comma-Separated Values ({CSV}) Files},
  howpublished = "{RFC} 4180",
  year = 2005,
  month = oct,
}

@article{dean2008mapreduce,
  author = {Jeffrey Dean and Sanjay Ghemawat},
  title = {{MapReduce}: Simplified Data Processing on Large Clusters},
  journal = {Commun. {ACM}},
  year = 2008,
  volume = {51},
  number = {1},
  pages = {107--113},
  month = jan,
}

@inproceedings{zaharia2010spark,
  author = {Matei Zaharia and Mosharaf Chowdhury and Michael J. Franklin and Scott Shenker and Ion Stoica},
  title = {Spark: Cluster Computing with Working Sets},
  booktitle = {HotCloud},
  year = 2010,
  month = jun,
}

@article{corbett2013spanner,
  author = {James C. Corbett and Jeffrey Dean and Michael Epstein and Andrew Fikes and Christopher Frost and JJ Furman and Sanjay Ghemawat and Andrey Gubarev and Christopher Heiser and Peter Hochschild and Wilson Hsieh and Sebastian Kanthak and Eugene Kogan and Hongyi Li and Alexander Lloyd and Sergey Melnik and David Mwaura and David Nagle and Sean Quinlan and Rajesh Rao and Lindsay Rolig and Yasushi Saito and Michal Szymanski and Christopher Taylor and Ruth Wang and Dale Woodford},
  title = {Spanner: {Google}'s Globally Distributed Database},
  journal = {{ACM} Trans. Comput. Syst.},
  year = 2013,
  volume = {31},
  number = {3},
  pages = {8:1--8:22},
  month = aug,
}

@book{okasaki1999purely,
  author = {Chris Okasaki},
  title = {Purely Functional Data Structures},
  publisher = mit_press,
  year = 1999,
}

@inproceedings{morrison1968patricia,
  author = {Donald R. Morrison},
  title = {{PATRICIA}---Practical Algorithm to Retrieve Information Coded in Alphanumeric},
  journal = {J. {ACM}},
  year = 1968,
  volume = {15},
  number = {4},
  pages = {514--534},
  month = oct,
}

@article{drepper2007every,
  author = {Ulrich Drepper},
  title = {What Every Programmer Should Know About Memory},
  journal = ieee_tpds # " Reprint",
  year = 2007,
  month = nov,
}
`
