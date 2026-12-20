library BenchmarkApp;

{$mode objfpc}

var
  v_run_key: array[0..4095] of LongInt;
  v_run_amount: array[0..4095] of LongInt;
  v_cursors: array[0..15] of LongInt;
  v_winners: array[0..31] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_day, v_run_id, v_timestamp, v_index, v_offset, v_node_id, v_left, v_right, v_candidate, v_last_key, v_quantity, v_input_count, v_cursor, v_key, v_left_key, v_right_key, v_front: LongInt;
begin
  FillChar(v_run_key, SizeOf(v_run_key), 0);
  FillChar(v_run_amount, SizeOf(v_run_amount), 0);
  FillChar(v_cursors, SizeOf(v_cursors), 0);
  FillChar(v_winners, SizeOf(v_winners), 0);
    v_digest := 17;
    v_day := 0;
    while (v_day < 24) do begin
      v_run_id := 0;
      while (v_run_id < 16) do begin
        v_timestamp := (((v_run_id * 19) + (v_day * 13)) mod 59);
        v_index := 0;
        while (v_index < 256) do begin
          v_timestamp := (v_timestamp + (((((v_run_id * 37) + (v_index * 97)) + (v_day * 71)) + ((v_index div 19) * 13)) mod 9));
          v_offset := ((v_run_id * 256) + v_index);
          v_run_key[v_offset] := v_timestamp;
          v_run_amount[v_offset] := (((((v_run_id * 19) + (v_index * 23)) + (v_day * 17)) mod 101) + 1);
          v_index := (v_index + 1);
        end;
        v_cursors[v_run_id] := 0;
        v_winners[(16 + v_run_id)] := v_run_id;
        v_run_id := (v_run_id + 1);
      end;
      v_node_id := 15;
      while (v_node_id > 0) do begin
        v_left := v_winners[(2 * v_node_id)];
        v_right := v_winners[((2 * v_node_id) + 1)];
        v_candidate := v_right;
        if (v_run_key[(256 * v_left)] <= v_run_key[(256 * v_right)]) then begin
          v_candidate := v_left;
        end;
        v_winners[v_node_id] := v_candidate;
        v_node_id := (v_node_id - 1);
      end;
      v_last_key := 16384;
      v_quantity := 0;
      v_input_count := 0;
      while (v_input_count < 4096) do begin
        v_run_id := v_winners[1];
        v_cursor := v_cursors[v_run_id];
        v_offset := ((v_run_id * 256) + v_cursor);
        v_key := v_run_key[v_offset];
        if (v_key <> v_last_key) then begin
          if (v_quantity > 0) then begin
            v_digest := v_mix(v_digest, v_last_key);
            v_digest := v_mix(v_digest, v_quantity);
          end;
          v_last_key := v_key;
          v_quantity := 0;
        end;
        v_quantity := (v_quantity + v_run_amount[v_offset]);
        v_digest := v_mix(v_digest, v_run_id);
        v_cursors[v_run_id] := (v_cursor + 1);
        v_node_id := ((16 + v_run_id) div 2);
        while (v_node_id > 0) do begin
          v_left := v_winners[(2 * v_node_id)];
          v_right := v_winners[((2 * v_node_id) + 1)];
          v_left_key := 16384;
          v_right_key := 16384;
          v_front := v_cursors[v_left];
          if (v_front < 256) then begin
            v_left_key := v_run_key[((256 * v_left) + v_front)];
          end;
          v_front := v_cursors[v_right];
          if (v_front < 256) then begin
            v_right_key := v_run_key[((256 * v_right) + v_front)];
          end;
          v_candidate := v_right;
          if (v_left_key <= v_right_key) then begin
            v_candidate := v_left;
          end;
          v_winners[v_node_id] := v_candidate;
          v_node_id := (v_node_id div 2);
        end;
        v_input_count := (v_input_count + 1);
      end;
      v_digest := v_mix(v_digest, v_last_key);
      v_digest := v_mix(v_digest, v_quantity);
      v_day := (v_day + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
