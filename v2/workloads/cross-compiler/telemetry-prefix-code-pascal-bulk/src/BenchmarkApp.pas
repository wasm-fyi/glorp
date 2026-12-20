library BenchmarkApp;

{$mode objfpc}

var
  v_weights: array[0..127] of LongInt;
  v_parent_node: array[0..127] of LongInt;
  v_left_child: array[0..127] of LongInt;
  v_right_child: array[0..127] of LongInt;
  v_active: array[0..127] of LongInt;
  v_path_bits: array[0..63] of LongInt;
  v_symbols: array[0..1023] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_segment, v_i, v_symbol, v_used, v_creating, v_root, v_first, v_second, v_first_cost, v_second_cost, v_cost, v_bit_count, v_depth, v_node_id, v_parent, v_branch: LongInt;
begin
  FillChar(v_weights, SizeOf(v_weights), 0);
  FillChar(v_parent_node, SizeOf(v_parent_node), 0);
  FillChar(v_left_child, SizeOf(v_left_child), 0);
  FillChar(v_right_child, SizeOf(v_right_child), 0);
  FillChar(v_active, SizeOf(v_active), 0);
  FillChar(v_path_bits, SizeOf(v_path_bits), 0);
  FillChar(v_symbols, SizeOf(v_symbols), 0);
    v_digest := 17;
    v_segment := 0;
    while (v_segment < 30) do begin
      v_i := 0;
      while (v_i < 128) do begin
        v_active[v_i] := 0;
        v_weights[v_i] := 0;
        v_parent_node[v_i] := 0;
        v_i := (v_i + 1);
      end;
      v_i := 0;
      while (v_i < 1024) do begin
        v_symbol := ((((v_i * 71) + (v_segment * 17)) + ((v_i div 19) * 13)) mod 64);
        if ((v_i mod 7) < 4) then begin
          v_symbol := ((((v_i * 3) + (v_segment * 11)) + ((v_i div 13) * 17)) mod 19);
        end;
        v_symbols[v_i] := v_symbol;
        v_weights[v_symbol] := (v_weights[v_symbol] + 1);
        v_active[v_symbol] := 1;
        v_i := (v_i + 1);
      end;
      v_used := 64;
      v_creating := 1;
      v_root := 0;
      while (v_creating > 0) do begin
        v_first := 128;
        v_second := 128;
        v_first_cost := 2048;
        v_second_cost := 2048;
        v_i := 0;
        while (v_i < v_used) do begin
          if (v_active[v_i] = 1) then begin
            v_cost := v_weights[v_i];
            if (v_cost < v_first_cost) then begin
              v_second_cost := v_first_cost;
              v_second := v_first;
              v_first_cost := v_cost;
              v_first := v_i;
            end else if (v_cost < v_second_cost) then begin
              v_second_cost := v_cost;
              v_second := v_i;
            end;
          end;
          v_i := (v_i + 1);
        end;
        if (v_second = 128) then begin
          v_creating := 0;
          v_root := v_first;
        end else begin
          v_weights[v_used] := (v_first_cost + v_second_cost);
          v_parent_node[v_first] := v_used;
          v_parent_node[v_second] := v_used;
          v_left_child[v_used] := v_first;
          v_right_child[v_used] := v_second;
          v_active[v_first] := 0;
          v_active[v_second] := 0;
          v_active[v_used] := 1;
          v_used := (v_used + 1);
        end;
      end;
      v_bit_count := 0;
      v_i := 0;
      while (v_i < 1024) do begin
        v_symbol := v_symbols[v_i];
        v_depth := 0;
        v_node_id := v_symbol;
        while (v_node_id <> v_root) do begin
          v_parent := v_parent_node[v_node_id];
          v_branch := 0;
          if (v_right_child[v_parent] = v_node_id) then begin
            v_branch := 1;
          end;
          v_path_bits[v_depth] := v_branch;
          v_depth := (v_depth + 1);
          v_node_id := v_parent;
        end;
        v_bit_count := (v_bit_count + v_depth);
        v_node_id := v_root;
        while (v_depth > 0) do begin
          v_depth := (v_depth - 1);
          if (v_path_bits[v_depth] = 0) then begin
            v_node_id := v_left_child[v_node_id];
          end else begin
            v_node_id := v_right_child[v_node_id];
          end;
        end;
        v_digest := v_mix(v_digest, v_node_id);
        v_i := (v_i + 1);
      end;
      v_digest := v_mix(v_digest, v_bit_count);
      v_segment := (v_segment + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
