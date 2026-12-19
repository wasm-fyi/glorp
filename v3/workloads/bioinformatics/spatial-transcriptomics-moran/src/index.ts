import "./abort";
import {
  buildDelaunaySpatialCsr,
  numCsrEdges,
  numDelaunayTris,
  s0Total,
} from "./delaunay_csr";
import {
  computeMoranAndHotspots,
  gearyC,
  hotspotCount,
  moranI,
  moranZ,
  rankedGeneIdx,
} from "./moran";
import { N_GENES, synthesizeVisiumTissue } from "./tissue";

@inline
function mix64(h: u64, v: u64): u64 {
  return (h ^ v) * 1099511628211;
}

export function benchmark(): u64 {
  let digest: u64 = 14695981039346656037;

  const seeds = [u64(0x59A71A12026001), u64(0x59A71A12026002)];
  const jitters = [0.22, 0.34];
  const kernelScales = [1.15, 1.45];

  for (let run = 0; run < 2; run++) {
    synthesizeVisiumTissue(seeds[run], jitters[run]);
    buildDelaunaySpatialCsr(1.85, kernelScales[run]);
    computeMoranAndHotspots();

    digest = mix64(digest, u64(numDelaunayTris));
    digest = mix64(digest, u64(numCsrEdges));
    digest = mix64(digest, u64(i64(Math.trunc(s0Total * 1000.0))));

    for (let rank = 0; rank < N_GENES; rank++) {
      const g = rankedGeneIdx[rank];
      digest = mix64(digest, u64(g));
      digest = mix64(digest, u64(hotspotCount[g]));
      digest = mix64(digest, u64(i64(Math.trunc(moranI[g] * 1000000.0))));
      digest = mix64(digest, u64(i64(Math.trunc(moranZ[g] * 10000.0))));
      digest = mix64(digest, u64(i64(Math.trunc(gearyC[g] * 1000000.0))));
    }
  }

  return digest;
}
