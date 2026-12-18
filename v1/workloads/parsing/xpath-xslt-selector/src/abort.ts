// Zero-import trap abort handler for ReleaseSafe builds (keeps bounds/assert checks active).
export function abort(
  _message: usize,
  _fileName: usize,
  _lineNumber: u32,
  _columnNumber: u32
): void {
  unreachable();
}
