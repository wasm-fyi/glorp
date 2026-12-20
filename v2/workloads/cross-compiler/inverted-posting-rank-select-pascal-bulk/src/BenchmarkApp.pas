library BenchmarkApp;

{$mode objfpc}

var
  v_posting: array[0..6143] of LongInt;
  v_block_count: array[0..95] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_index_id, v_group, v_total, v_local_pos, v_doc, v_match_id, v_query_id, v_difference, v_wanted, v_advancing, v_earlier, v_rank, v_cursor: LongInt;
begin
  FillChar(v_posting, SizeOf(v_posting), 0);
  FillChar(v_block_count, SizeOf(v_block_count), 0);
    v_digest := 17;
    v_index_id := 0;
    while (v_index_id < 32) do begin
      v_group := 0;
      v_total := 0;
      while (v_group < 96) do begin
        v_block_count[v_group] := 0;
        v_local_pos := 0;
        while (v_local_pos < 64) do begin
          v_doc := ((v_group * 64) + v_local_pos);
          v_match_id := 0;
          if (((((v_doc * 83) + ((v_doc div 17) * 193)) + (v_index_id * 71)) mod 109) < 37) then begin
            v_match_id := 1;
          end;
          v_posting[v_doc] := v_match_id;
          v_block_count[v_group] := (v_block_count[v_group] + v_match_id);
          v_total := (v_total + v_match_id);
          v_local_pos := (v_local_pos + 1);
        end;
        v_group := (v_group + 1);
      end;
      v_query_id := 0;
      while (v_query_id < 3072) do begin
        v_doc := ((((v_query_id * 193) + ((v_query_id div 71) * 83)) + (v_index_id * 137)) mod 6144);
        v_group := (v_doc div 64);
        if ((v_query_id mod 4) = 1) then begin
          v_difference := (1 - (2 * v_posting[v_doc]));
          v_posting[v_doc] := (1 - v_posting[v_doc]);
          v_block_count[v_group] := (v_block_count[v_group] + v_difference);
          v_total := (v_total + v_difference);
        end else if ((v_query_id mod 4) = 2) then begin
          v_wanted := (1 + (((v_query_id * 181) + (v_index_id * 173)) mod v_total));
          v_group := 0;
          v_advancing := 1;
          while (v_advancing > 0) do begin
            if (v_wanted > v_block_count[v_group]) then begin
              v_wanted := (v_wanted - v_block_count[v_group]);
              v_group := (v_group + 1);
            end else begin
              v_advancing := 0;
            end;
          end;
          v_doc := (v_group * 64);
          while (v_wanted > 0) do begin
            v_wanted := (v_wanted - v_posting[v_doc]);
            v_doc := (v_doc + 1);
          end;
          v_digest := v_mix(v_digest, (v_doc - 1));
        end else begin
          v_earlier := 0;
          v_rank := 0;
          while (v_earlier < v_group) do begin
            v_rank := (v_rank + v_block_count[v_earlier]);
            v_earlier := (v_earlier + 1);
          end;
          v_cursor := (v_group * 64);
          while (v_cursor < v_doc) do begin
            v_rank := (v_rank + v_posting[v_cursor]);
            v_cursor := (v_cursor + 1);
          end;
          v_digest := v_mix(v_digest, v_rank);
        end;
        v_query_id := (v_query_id + 1);
      end;
      v_digest := v_mix(v_digest, v_total);
      v_index_id := (v_index_id + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
