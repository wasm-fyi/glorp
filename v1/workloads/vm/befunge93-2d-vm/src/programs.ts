import { loadLine, loadAt, setInput, setInputInt } from "./vm";

export function loadHelloWorldExact(): void {
  loadLine(0, ">              v");
  loadLine(1, 'v  ,,,,,"Hello"<');
  loadLine(2, ">48*,          v");
  loadLine(3, 'v,,,,,,"World!"<');
  loadLine(4, ">25*,@");
}

export function loadFactorial(inputNum: i32): void {
  setInputInt(inputNum);
  loadLine(0, "&>:1-:v v *_$.@");
  loadLine(1, " ^    _$>\\:^");
}

export function loadSelfModifyingSquares(): void {
  loadLine(0, "1>:88+-!v");
  loadLine(1, "    v10$_:::*\\91+p1+v");
  loadLine(2, " ^                  <");
  loadLine(3, "    >092+p>092+g:88+-!v");
  loadLine(4, "             vp63*88.$_91+g+092+g1+092+pv");
  loadLine(5, "          ^                             <");
  loadLine(6, "             <");
}

export function loadToroidalAndEdgeProgram(inputStr: string): void {
  setInput(inputStr);
  loadLine(0, ">50/50%+73`+37`+0!+5!+#9.v");
  loadAt(1, 25, "<");
  loadAt(1, 78, "v");
  loadAt(24, 65, "v,~,~,~,~,~,~<");
  loadAt(0, 65, "v >7v");
  loadAt(1, 65, ">5?8v");
  loadAt(2, 67, ">9>.@");
}

export function loadCollatzSeq(startN: i32): void {
  setInputInt(startN);
  loadLine(0, "&>    :.:1-v");
  loadLine(1, "       v%2:_@");
  loadLine(2, "  v+1*3_2/v");
  loadLine(3, " ^<       <");
}
