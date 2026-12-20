library BenchmarkApp;

{$mode objfpc}

var
  v_offsets: array[0..768] of LongInt;
  v_links: array[0..6911] of LongInt;
  v_rank_scores: array[0..767] of LongInt;
  v_next_scores: array[0..767] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_crawl, v_page, v_used, v_degree, v_j, v_neighbor, v_round, v_dangling, v_edge_end, v_current_rank, v_share: LongInt;
begin
  FillChar(v_offsets, SizeOf(v_offsets), 0);
  FillChar(v_links, SizeOf(v_links), 0);
  FillChar(v_rank_scores, SizeOf(v_rank_scores), 0);
  FillChar(v_next_scores, SizeOf(v_next_scores), 0);
    v_digest := 17;
    v_crawl := 0;
    while (v_crawl < 8) do begin
      v_page := 0;
      v_used := 0;
      while (v_page < 768) do begin
        v_offsets[v_page] := v_used;
        v_degree := ((((v_page * 7) + (v_page div 11)) + (v_crawl * 3)) mod 10);
        v_j := 0;
        while (v_j < v_degree) do begin
          v_neighbor := (((((v_page * 13) + ((v_j * v_j) * 31)) + (v_j * (v_crawl + 47))) + (v_crawl * 11)) mod 768);
          if (v_j < 3) then begin
            v_neighbor := (((v_page div 24) * 24) + ((((v_page * 7) + (v_j * 5)) + v_crawl) mod 24));
          end;
          v_links[v_used] := v_neighbor;
          v_used := (v_used + 1);
          v_j := (v_j + 1);
        end;
        v_rank_scores[v_page] := 10000;
        v_page := (v_page + 1);
      end;
      v_offsets[768] := v_used;
      v_round := 0;
      while (v_round < 36) do begin
        v_dangling := 0;
        v_page := 0;
        while (v_page < 768) do begin
          v_next_scores[v_page] := 0;
          v_page := (v_page + 1);
        end;
        v_page := 0;
        while (v_page < 768) do begin
          v_j := v_offsets[v_page];
          v_edge_end := v_offsets[(v_page + 1)];
          if (v_j = v_edge_end) then begin
            v_dangling := (v_dangling + v_rank_scores[v_page]);
          end else begin
            v_current_rank := v_rank_scores[v_page];
            v_share := (v_current_rank div (v_edge_end - v_j));
            while (v_j < v_edge_end) do begin
              v_neighbor := v_links[v_j];
              v_next_scores[v_neighbor] := (v_next_scores[v_neighbor] + v_share);
              v_j := (v_j + 1);
            end;
          end;
          v_page := (v_page + 1);
        end;
        v_page := 0;
        while (v_page < 768) do begin
          v_rank_scores[v_page] := (1300 + (((v_next_scores[v_page] + (v_dangling div 768)) * 87) div 100));
          v_page := (v_page + 1);
        end;
        v_digest := v_mix(v_digest, v_dangling);
        v_round := (v_round + 1);
      end;
      v_page := 0;
      while (v_page < 768) do begin
        v_digest := v_mix(v_digest, v_rank_scores[v_page]);
        v_page := (v_page + 1);
      end;
      v_crawl := (v_crawl + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
