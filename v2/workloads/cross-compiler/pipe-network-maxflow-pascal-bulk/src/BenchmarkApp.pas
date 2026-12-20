library BenchmarkApp;

{$mode objfpc}

var
  v_residual: array[0..2303] of LongInt;
  v_queue: array[0..47] of LongInt;
  v_parent_node: array[0..47] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_network, v_i, v_node_id, v_target, v_total, v_searching, v_read_index, v_write_index, v_water, v_from_id, v_capacity, v_forward_index, v_reverse_index: LongInt;
begin
  FillChar(v_residual, SizeOf(v_residual), 0);
  FillChar(v_queue, SizeOf(v_queue), 0);
  FillChar(v_parent_node, SizeOf(v_parent_node), 0);
    v_digest := 17;
    v_network := 0;
    while (v_network < 25) do begin
      v_i := 0;
      while (v_i < 2304) do begin
        v_residual[v_i] := 0;
        v_i := (v_i + 1);
      end;
      v_node_id := 1;
      while (v_node_id < 47) do begin
        if (v_node_id < 13) then begin
          v_residual[v_node_id] := (6 + (((v_node_id * 19) + (v_network * 23)) mod 37));
        end;
        if (v_node_id > 34) then begin
          v_residual[((v_node_id * 48) + 47)] := (9 + (((v_node_id * 43) + (v_network * 11)) mod 29));
        end;
        v_target := (v_node_id + 1);
        while (v_target < 47) do begin
          if ((((((v_node_id * 31) + (v_target * 19)) + (v_network * 11)) mod 83) < 11) or (v_target = (v_node_id + 1))) then begin
            v_residual[((v_node_id * 48) + v_target)] := (1 + ((((v_node_id * 13) + (v_target * 29)) + (v_network * 37)) mod 24));
          end;
          v_target := (v_target + 1);
        end;
        v_node_id := (v_node_id + 1);
      end;
      v_total := 0;
      v_searching := 1;
      while (v_searching > 0) do begin
        v_i := 0;
        while (v_i < 48) do begin
          v_parent_node[v_i] := (-1);
          v_i := (v_i + 1);
        end;
        v_parent_node[0] := 0;
        v_queue[0] := 0;
        v_read_index := 0;
        v_write_index := 1;
        while ((v_read_index < v_write_index) and (v_parent_node[47] < 0)) do begin
          v_node_id := v_queue[v_read_index];
          v_target := 0;
          while (v_target < 48) do begin
            if ((v_parent_node[v_target] < 0) and (v_residual[((v_node_id * 48) + v_target)] > 0)) then begin
              v_parent_node[v_target] := v_node_id;
              v_queue[v_write_index] := v_target;
              v_write_index := (v_write_index + 1);
            end;
            v_target := (v_target + 1);
          end;
          v_read_index := (v_read_index + 1);
        end;
        if (v_parent_node[47] < 0) then begin
          v_searching := 0;
        end else begin
          v_water := 1000;
          v_node_id := 47;
          while (v_node_id > 0) do begin
            v_from_id := v_parent_node[v_node_id];
            v_capacity := v_residual[((v_from_id * 48) + v_node_id)];
            if (v_capacity < v_water) then begin
              v_water := v_capacity;
            end;
            v_node_id := v_from_id;
          end;
          v_node_id := 47;
          while (v_node_id > 0) do begin
            v_from_id := v_parent_node[v_node_id];
            v_forward_index := ((v_from_id * 48) + v_node_id);
            v_reverse_index := ((v_node_id * 48) + v_from_id);
            v_residual[v_forward_index] := (v_residual[v_forward_index] - v_water);
            v_residual[v_reverse_index] := (v_residual[v_reverse_index] + v_water);
            v_node_id := v_from_id;
          end;
          v_total := (v_total + v_water);
        end;
      end;
      v_digest := v_mix(v_digest, v_total);
      v_network := (v_network + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
