library BenchmarkApp;

{$mode objfpc}

var
  v_head_edge: array[0..383] of LongInt;
  v_edge_next: array[0..3071] of LongInt;
  v_target_node: array[0..3071] of LongInt;
  v_degrees: array[0..383] of LongInt;
  v_order_id: array[0..383] of LongInt;
  v_queue: array[0..383] of LongInt;
  v_candidates: array[0..383] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_mesh_case, v_vertex, v_edge, v_side_no, v_destination, v_root, v_read_index, v_write_index, v_candidate_count, v_neighbor, v_position, v_key, v_sorting, v_previous_id, v_i, v_prior_width, v_reordered_width, v_distance_sum, v_old_delta, v_new_delta: LongInt;
begin
  FillChar(v_head_edge, SizeOf(v_head_edge), 0);
  FillChar(v_edge_next, SizeOf(v_edge_next), 0);
  FillChar(v_target_node, SizeOf(v_target_node), 0);
  FillChar(v_degrees, SizeOf(v_degrees), 0);
  FillChar(v_order_id, SizeOf(v_order_id), 0);
  FillChar(v_queue, SizeOf(v_queue), 0);
  FillChar(v_candidates, SizeOf(v_candidates), 0);
    v_digest := 17;
    v_mesh_case := 0;
    while (v_mesh_case < 24) do begin
      v_vertex := 0;
      while (v_vertex < 384) do begin
        v_head_edge[v_vertex] := 0;
        v_degrees[v_vertex] := 0;
        v_order_id[v_vertex] := (-1);
        v_vertex := (v_vertex + 1);
      end;
      v_edge := 0;
      v_vertex := 0;
      while (v_vertex < 384) do begin
        v_side_no := 0;
        while (v_side_no < 3) do begin
          v_destination := (((v_vertex + 1) + ((((v_vertex * (v_side_no + 7)) + (v_mesh_case * 13)) + (v_side_no * 17)) mod 79)) mod 384);
          if (v_side_no = 0) then begin
            v_destination := ((v_vertex + 1) mod 384);
          end;
          v_target_node[v_edge] := v_destination;
          v_edge_next[v_edge] := v_head_edge[v_vertex];
          v_head_edge[v_vertex] := (v_edge + 1);
          v_target_node[(v_edge + 1)] := v_vertex;
          v_edge_next[(v_edge + 1)] := v_head_edge[v_destination];
          v_head_edge[v_destination] := (v_edge + 2);
          v_degrees[v_vertex] := (v_degrees[v_vertex] + 1);
          v_degrees[v_destination] := (v_degrees[v_destination] + 1);
          v_edge := (v_edge + 2);
          v_side_no := (v_side_no + 1);
        end;
        v_vertex := (v_vertex + 1);
      end;
      v_root := 0;
      v_vertex := 1;
      while (v_vertex < 384) do begin
        if (v_degrees[v_vertex] < v_degrees[v_root]) then begin
          v_root := v_vertex;
        end;
        v_vertex := (v_vertex + 1);
      end;
      v_read_index := 0;
      v_write_index := 1;
      v_order_id[v_root] := 0;
      v_queue[0] := v_root;
      while (v_read_index < v_write_index) do begin
        v_vertex := v_queue[v_read_index];
        v_edge := v_head_edge[v_vertex];
        v_candidate_count := 0;
        while (v_edge > 0) do begin
          v_neighbor := v_target_node[(v_edge - 1)];
          if (v_order_id[v_neighbor] < 0) then begin
            v_order_id[v_neighbor] := 0;
            v_position := v_candidate_count;
            v_key := ((v_degrees[v_neighbor] * 384) + v_neighbor);
            v_sorting := 1;
            while ((v_position > 0) and (v_sorting > 0)) do begin
              v_previous_id := v_candidates[(v_position - 1)];
              if (((v_degrees[v_previous_id] * 384) + v_previous_id) > v_key) then begin
                v_candidates[v_position] := v_previous_id;
                v_position := (v_position - 1);
              end else begin
                v_sorting := 0;
              end;
            end;
            v_candidates[v_position] := v_neighbor;
            v_candidate_count := (v_candidate_count + 1);
          end;
          v_edge := v_edge_next[(v_edge - 1)];
        end;
        v_i := 0;
        while (v_i < v_candidate_count) do begin
          v_neighbor := v_candidates[v_i];
          v_order_id[v_neighbor] := v_write_index;
          v_queue[v_write_index] := v_neighbor;
          v_write_index := (v_write_index + 1);
          v_i := (v_i + 1);
        end;
        v_read_index := (v_read_index + 1);
      end;
      v_prior_width := 0;
      v_reordered_width := 0;
      v_distance_sum := 0;
      v_vertex := 0;
      while (v_vertex < 384) do begin
        v_edge := v_head_edge[v_vertex];
        while (v_edge > 0) do begin
          v_neighbor := v_target_node[(v_edge - 1)];
          v_old_delta := (v_vertex - v_neighbor);
          v_new_delta := (v_order_id[v_vertex] - v_order_id[v_neighbor]);
          if (v_old_delta < 0) then begin
            v_old_delta := (0 - v_old_delta);
          end;
          if (v_new_delta < 0) then begin
            v_new_delta := (0 - v_new_delta);
          end;
          if (v_old_delta > v_prior_width) then begin
            v_prior_width := v_old_delta;
          end;
          if (v_new_delta > v_reordered_width) then begin
            v_reordered_width := v_new_delta;
          end;
          v_distance_sum := (v_distance_sum + v_new_delta);
          v_edge := v_edge_next[(v_edge - 1)];
        end;
        v_vertex := (v_vertex + 1);
      end;
      v_digest := v_mix(v_digest, v_prior_width);
      v_digest := v_mix(v_digest, v_reordered_width);
      v_digest := v_mix(v_digest, v_distance_sum);
      v_mesh_case := (v_mesh_case + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
