var offsets: [769]i32 = @splat(0);
var links: [6912]i32 = @splat(0);
var rank_scores: [768]i32 = @splat(0);
var next_scores: [768]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Builds compressed adjacency for eight site crawls and computes fixed-point link rank.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var crawl: i32 = 0;
  while (crawl < 8) {
    var page: i32 = 0;
    var used: i32 = 0;
    while (page < 768) {
      offsets[@intCast(page)] = used;
      const degree: i32 = @rem((((page * 7) + @divTrunc(page, 11)) + (crawl * 3)), 10);
      var j: i32 = 0;
      while (j < degree) {
        var neighbor: i32 = @rem(((((page * 13) + ((j * j) * 31)) + (j * (crawl + 47))) + (crawl * 11)), 768);
        if (j < 3) {
          neighbor = (@divTrunc(page, 24) * 24) + @rem((((page * 7) + (j * 5)) + crawl), 24);
        }
        links[@intCast(used)] = neighbor;
        used = used + 1;
        j = j + 1;
      }
      rank_scores[@intCast(page)] = 10000;
      page = page + 1;
    }
    offsets[@intCast(768)] = used;
    var round: i32 = 0;
    while (round < 36) {
      var dangling: i32 = 0;
      page = 0;
      while (page < 768) {
        next_scores[@intCast(page)] = 0;
        page = page + 1;
      }
      page = 0;
      while (page < 768) {
        var j: i32 = offsets[@intCast(page)];
        const edge_end: i32 = offsets[@intCast((page + 1))];
        if (j == edge_end) {
          dangling = dangling + rank_scores[@intCast(page)];
        } else {
          const current_rank: i32 = rank_scores[@intCast(page)];
          const share: i32 = @divTrunc(current_rank, (edge_end - j));
          while (j < edge_end) {
            const neighbor: i32 = links[@intCast(j)];
            next_scores[@intCast(neighbor)] = next_scores[@intCast(neighbor)] + share;
            j = j + 1;
          }
        }
        page = page + 1;
      }
      page = 0;
      while (page < 768) {
        rank_scores[@intCast(page)] = 1300 + @divTrunc(((next_scores[@intCast(page)] + @divTrunc(dangling, 768)) * 87), 100);
        page = page + 1;
      }
      digest = mix(digest, dangling);
      round = round + 1;
    }
    page = 0;
    while (page < 768) {
      digest = mix(digest, rank_scores[@intCast(page)]);
      page = page + 1;
    }
    crawl = crawl + 1;
  }
  return digest;
}
