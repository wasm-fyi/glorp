#!/usr/bin/env python3
from pathlib import Path
import os
import re
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parent
clang = Path(os.environ["WASI_SDK33"]) / "bin/clang"
source = root / "WasiHttpWorld_component_type.wit"
args = sys.argv[1:]
with tempfile.TemporaryDirectory(dir=root) as scratch:
    for index, arg in enumerate(args):
        if arg.startswith("@"):
            response = Path(arg[1:])
            body = response.read_text()
            updated = re.sub(r'[^"\s]+/WasiHttpWorld_component_type\.wit', str(source), body)
            if updated != body:
                path = Path(scratch) / response.name
                path.write_text(updated)
                args[index] = "@" + str(path)
    sys.exit(subprocess.run([clang, *args]).returncode)
