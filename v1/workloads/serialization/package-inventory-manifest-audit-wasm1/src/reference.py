"""Independent fixture model for the package inventory compression pipeline."""

import json
import zlib
from collections import defaultdict


def fixture(chunk):
    for entry in range(192):
        project = (137 * entry + 23 * chunk + 113 * (entry // 7)) % 1024
        asset = (37 * project + 11 * chunk + 67 * entry) % 2048
        yield {
            "path": f"packages/{project}/artifacts/{asset}.bin",
            "team": project // 64,
            "class": (asset + project // 19) % 4,
            "revision": 1 + (entry // 23 + 3 * chunk) % 91,
            "bytes": 129 + (311 * asset + 53 * project + 107 * entry) % 45001,
            "obsoleted": (29 * entry + 17 * project + 11 * chunk) % 17 < 3,
            "tags": ["binary", "release", "staged"],
        }


def benchmark():
    digest = 17
    for chunk in range(96):
        wire = json.dumps(list(fixture(chunk))).encode()
        groups = defaultdict(list)
        for record in json.loads(zlib.decompress(zlib.compress(wire, level=1))):
            groups[record["team"], record["class"]].append(record)
        for team in range(16):
            for kind in range(4):
                records = groups[team, kind]
                live = [record for record in records if not record["obsoleted"]]
                latest = sum(record["bytes"] * (1 + record["revision"] % 3) for record in live)
                obsolete = sum(record["bytes"] for record in records if record["obsoleted"])
                for value in len(live), latest, obsolete:
                    digest = (31 * digest + value) % 16777213
    return digest


if __name__ == "__main__":
    print(benchmark())
