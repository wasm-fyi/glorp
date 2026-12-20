library BenchmarkApp;

{$mode objfpc}

var
  v_tags: array[0..255] of LongInt;
  v_dirty: array[0..255] of LongInt;
  v_ages: array[0..63] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_trace_id, v_line, v_set_id, v_misses, v_flushes, v_request, v_row, v_col, v_address, v_block, v_tag, v_based, v_selected, v_way, v_state, v_root_bit, v_left_bit, v_right_bit: LongInt;
begin
  FillChar(v_tags, SizeOf(v_tags), 0);
  FillChar(v_dirty, SizeOf(v_dirty), 0);
  FillChar(v_ages, SizeOf(v_ages), 0);
    v_digest := 17;
    v_trace_id := 0;
    while (v_trace_id < 32) do begin
      v_line := 0;
      while (v_line < 256) do begin
        v_tags[v_line] := (-1);
        v_dirty[v_line] := 0;
        v_line := (v_line + 1);
      end;
      v_set_id := 0;
      while (v_set_id < 64) do begin
        v_ages[v_set_id] := 0;
        v_set_id := (v_set_id + 1);
      end;
      v_misses := 0;
      v_flushes := 0;
      v_request := 0;
      while (v_request < 12288) do begin
        v_row := (v_request div 192);
        v_col := (v_request mod 192);
        v_address := (((((v_row mod 12) * 193) + ((v_col div 24) * 31)) + (v_trace_id * 17)) * 64);
        if ((v_col mod 7) < 3) then begin
          v_address := (((((v_row * 97) + (v_col * 83)) + (v_trace_id * 61)) mod 4096) * 64);
        end;
        v_block := (v_address div 64);
        v_set_id := (v_block mod 64);
        v_tag := (v_block div 64);
        v_based := (4 * v_set_id);
        v_selected := 4;
        v_way := 0;
        while (v_way < 4) do begin
          if (v_tags[(v_based + v_way)] = v_tag) then begin
            v_selected := v_way;
          end;
          v_way := (v_way + 1);
        end;
        v_state := v_ages[v_set_id];
        v_root_bit := (v_state mod 2);
        v_left_bit := ((v_state div 2) mod 2);
        v_right_bit := (v_state div 4);
        if (v_selected = 4) then begin
          v_misses := (v_misses + 1);
          v_selected := v_left_bit;
          if (v_root_bit = 1) then begin
            v_selected := (2 + v_right_bit);
          end;
          v_way := 4;
          while (v_way > 0) do begin
            v_way := (v_way - 1);
            if (v_tags[(v_based + v_way)] < 0) then begin
              v_selected := v_way;
            end;
          end;
          v_line := (v_based + v_selected);
          v_flushes := (v_flushes + v_dirty[v_line]);
          v_tags[v_line] := v_tag;
          v_dirty[v_line] := 0;
        end;
        v_line := (v_based + v_selected);
        if ((((v_row + (3 * v_col)) + v_trace_id) mod 13) < 4) then begin
          v_dirty[v_line] := 1;
        end;
        if (v_selected < 2) then begin
          v_root_bit := 1;
          v_left_bit := (1 - v_selected);
        end else begin
          v_root_bit := 0;
          v_right_bit := (3 - v_selected);
        end;
        v_ages[v_set_id] := ((v_root_bit + (2 * v_left_bit)) + (4 * v_right_bit));
        if ((v_request mod 199) = 0) then begin
          v_digest := v_mix(v_digest, v_misses);
          v_digest := v_mix(v_digest, v_flushes);
        end;
        v_request := (v_request + 1);
      end;
      v_digest := v_mix(v_digest, v_misses);
      v_digest := v_mix(v_digest, v_flushes);
      v_trace_id := (v_trace_id + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
