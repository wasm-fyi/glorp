// Zero-import abort handler for freestanding Wasm core ABI.
export function abort(
  _message: usize,
  _fileName: usize,
  _lineNumber: u32,
  _columnNumber: u32
): void {
  unreachable();
}
