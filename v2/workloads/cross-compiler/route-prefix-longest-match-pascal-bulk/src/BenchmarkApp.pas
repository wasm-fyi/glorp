library BenchmarkApp;

{$mode objfpc}

var
  v_branch_zero: array[0..8191] of LongInt;
  v_branch_one: array[0..8191] of LongInt;
  v_gateway: array[0..8191] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_zone, v_index, v_next_node, v_entry_id, v_address, v_length, v_cursor, v_power, v_depth, v_bit, v_child, v_query_id, v_selected, v_longest: LongInt;
begin
  FillChar(v_branch_zero, SizeOf(v_branch_zero), 0);
  FillChar(v_branch_one, SizeOf(v_branch_one), 0);
  FillChar(v_gateway, SizeOf(v_gateway), 0);
    v_digest := 17;
    v_zone := 0;
    while (v_zone < 32) do begin
      v_index := 0;
      while (v_index < 8192) do begin
        v_branch_zero[v_index] := 0;
        v_branch_one[v_index] := 0;
        v_gateway[v_index] := 0;
        v_index := (v_index + 1);
      end;
      v_next_node := 2;
      v_entry_id := 0;
      while (v_entry_id < 432) do begin
        v_address := ((((v_entry_id * 9337) + ((v_entry_id div 17) * 9871)) + (v_zone * 9677)) mod 65536);
        v_length := (3 + ((((v_entry_id * 37) + ((v_entry_id div 23) * 19)) + (v_zone * 13)) mod 14));
        v_cursor := 1;
        v_power := 32768;
        v_depth := 0;
        while (v_depth < v_length) do begin
          v_bit := ((v_address div v_power) mod 2);
          v_child := v_branch_zero[v_cursor];
          if (v_bit = 1) then begin
            v_child := v_branch_one[v_cursor];
          end;
          if (v_child = 0) then begin
            v_child := v_next_node;
            v_next_node := (v_next_node + 1);
            if (v_bit = 0) then begin
              v_branch_zero[v_cursor] := v_child;
            end else begin
              v_branch_one[v_cursor] := v_child;
            end;
          end;
          v_cursor := v_child;
          v_power := (v_power div 2);
          v_depth := (v_depth + 1);
        end;
        v_gateway[v_cursor] := (1 + (((v_entry_id * 113) + (v_zone * 71)) mod 251));
        v_entry_id := (v_entry_id + 1);
      end;
      v_query_id := 0;
      while (v_query_id < 3072) do begin
        v_address := ((((v_query_id * 9311) + ((v_query_id div 19) * 673)) + (v_zone * 397)) mod 65536);
        v_depth := 0;
        v_cursor := 1;
        v_power := 32768;
        v_selected := 0;
        v_longest := 0;
        while ((v_cursor > 0) and (v_depth < 16)) do begin
          v_bit := ((v_address div v_power) mod 2);
          if (v_bit = 0) then begin
            v_cursor := v_branch_zero[v_cursor];
          end else begin
            v_cursor := v_branch_one[v_cursor];
          end;
          v_depth := (v_depth + 1);
          if (v_cursor > 0) then begin
            if (v_gateway[v_cursor] > 0) then begin
              v_selected := v_gateway[v_cursor];
              v_longest := v_depth;
            end;
          end;
          v_power := (v_power div 2);
        end;
        v_digest := v_mix(v_digest, ((v_selected * 32) + v_longest));
        v_query_id := (v_query_id + 1);
      end;
      v_zone := (v_zone + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
