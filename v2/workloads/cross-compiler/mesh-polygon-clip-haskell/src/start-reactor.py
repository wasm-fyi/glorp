"""Install the stock Go reactor initializer as the core start function."""

import re
from pathlib import Path

module = Path("linked.wat").read_text()
if "\n  (start " in module or "\n  (import " in module:
    raise ValueError("Expected a fully linked reactor without a start section")

initializer = re.search(r'^  \(export "_initialize" \(func (\d+)\)\)$', module, re.M)
if initializer is None:
    raise ValueError("Stock Go did not export _initialize")

offset = initializer.end()
module = module[:offset] + f"\n  (start {initializer[1]})" + module[offset:]
Path("initialized.wat").write_text(module)
