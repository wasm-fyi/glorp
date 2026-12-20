library BenchmarkApp;

{$mode objfpc}

var
  v_inputs: array[0..2047] of LongInt;
  v_rev_start: array[0..512] of LongInt;
  v_reverse_next: array[0..512] of LongInt;
  v_reverse_edge: array[0..2047] of LongInt;
  v_visited: array[0..511] of LongInt;
  v_component_label: array[0..511] of LongInt;
  v_vertex_stack: array[0..511] of LongInt;
  v_edge_stack: array[0..511] of LongInt;
  v_finish_order: array[0..511] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_repository, v_vertex, v_j, v_target, v_edge, v_slot, v_finished, v_root, v_depth, v_probe, v_group, v_size, v_smallest, v_limit, v_encoded: LongInt;
begin
  FillChar(v_inputs, SizeOf(v_inputs), 0);
  FillChar(v_rev_start, SizeOf(v_rev_start), 0);
  FillChar(v_reverse_next, SizeOf(v_reverse_next), 0);
  FillChar(v_reverse_edge, SizeOf(v_reverse_edge), 0);
  FillChar(v_visited, SizeOf(v_visited), 0);
  FillChar(v_component_label, SizeOf(v_component_label), 0);
  FillChar(v_vertex_stack, SizeOf(v_vertex_stack), 0);
  FillChar(v_edge_stack, SizeOf(v_edge_stack), 0);
  FillChar(v_finish_order, SizeOf(v_finish_order), 0);
    v_digest := 17;
    v_repository := 0;
    while (v_repository < 24) do begin
      v_vertex := 0;
      while (v_vertex <= 512) do begin
        v_rev_start[v_vertex] := 0;
        v_vertex := (v_vertex + 1);
      end;
      v_vertex := 0;
      while (v_vertex < 512) do begin
        v_visited[v_vertex] := 0;
        v_component_label[v_vertex] := 0;
        v_j := 0;
        while (v_j < 4) do begin
          v_target := (((v_vertex div 32) * 32) + ((((v_vertex * (v_j + 3)) + (v_j * 17)) + (v_repository * 11)) mod 32));
          if ((v_j = 3) and (v_vertex < 480) and (((v_vertex + v_repository) mod 19) = 0)) then begin
            v_target := (v_target + 32);
          end;
          v_inputs[((v_vertex * 4) + v_j)] := v_target;
          v_rev_start[(v_target + 1)] := (v_rev_start[(v_target + 1)] + 1);
          v_j := (v_j + 1);
        end;
        v_vertex := (v_vertex + 1);
      end;
      v_vertex := 0;
      while (v_vertex < 512) do begin
        v_rev_start[(v_vertex + 1)] := (v_rev_start[(v_vertex + 1)] + v_rev_start[v_vertex]);
        v_reverse_next[v_vertex] := v_rev_start[v_vertex];
        v_vertex := (v_vertex + 1);
      end;
      v_edge := 0;
      while (v_edge < 2048) do begin
        v_target := v_inputs[v_edge];
        v_slot := v_reverse_next[v_target];
        v_reverse_edge[v_slot] := (v_edge div 4);
        v_reverse_next[v_target] := (v_slot + 1);
        v_edge := (v_edge + 1);
      end;
      v_finished := 0;
      v_root := 0;
      while (v_root < 512) do begin
        if (v_visited[v_root] = 0) then begin
          v_visited[v_root] := 1;
          v_vertex_stack[0] := v_root;
          v_edge_stack[0] := 0;
          v_depth := 1;
          while (v_depth > 0) do begin
            v_vertex := v_vertex_stack[(v_depth - 1)];
            v_probe := v_edge_stack[(v_depth - 1)];
            if (v_probe = 4) then begin
              v_finish_order[v_finished] := v_vertex;
              v_finished := (v_finished + 1);
              v_depth := (v_depth - 1);
            end else begin
              v_edge_stack[(v_depth - 1)] := (v_probe + 1);
              v_target := v_inputs[((v_vertex * 4) + v_probe)];
              if (v_visited[v_target] = 0) then begin
                v_visited[v_target] := 1;
                v_vertex_stack[v_depth] := v_target;
                v_edge_stack[v_depth] := 0;
                v_depth := (v_depth + 1);
              end;
            end;
          end;
        end;
        v_root := (v_root + 1);
      end;
      v_group := 1;
      while (v_finished > 0) do begin
        v_finished := (v_finished - 1);
        v_root := v_finish_order[v_finished];
        if (v_component_label[v_root] = 0) then begin
          v_component_label[v_root] := v_group;
          v_vertex_stack[0] := v_root;
          v_depth := 1;
          v_size := 0;
          v_smallest := v_root;
          while (v_depth > 0) do begin
            v_depth := (v_depth - 1);
            v_vertex := v_vertex_stack[v_depth];
            v_size := (v_size + 1);
            if (v_vertex < v_smallest) then begin
              v_smallest := v_vertex;
            end;
            v_edge := v_rev_start[v_vertex];
            v_limit := v_rev_start[(v_vertex + 1)];
            while (v_edge < v_limit) do begin
              v_target := v_reverse_edge[v_edge];
              if (v_component_label[v_target] = 0) then begin
                v_component_label[v_target] := v_group;
                v_vertex_stack[v_depth] := v_target;
                v_depth := (v_depth + 1);
              end;
              v_edge := (v_edge + 1);
            end;
          end;
          v_component_label[v_smallest] := (512 + (v_size * 1024));
          v_group := (v_group + 1);
        end;
      end;
      v_vertex := 0;
      while (v_vertex < 512) do begin
        if (v_component_label[v_vertex] > 512) then begin
          v_encoded := v_component_label[v_vertex];
          v_digest := v_mix(v_digest, v_vertex);
          v_digest := v_mix(v_digest, (v_encoded div 1024));
        end;
        v_vertex := (v_vertex + 1);
      end;
      v_repository := (v_repository + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
