library BenchmarkApp;

{$mode objfpc}

var
  v_consumers: array[0..3071] of LongInt;
  v_edge_next: array[0..3071] of LongInt;
  v_head_out: array[0..1023] of LongInt;
  v_indegree: array[0..1023] of LongInt;
  v_earliest: array[0..1023] of LongInt;
  v_durations: array[0..1023] of LongInt;
  v_pending: array[0..1023] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_scene, v_pass_id, v_edge, v_count, v_j, v_producer, v_read_index, v_write_index, v_finish, v_consumer: LongInt;
begin
  FillChar(v_consumers, SizeOf(v_consumers), 0);
  FillChar(v_edge_next, SizeOf(v_edge_next), 0);
  FillChar(v_head_out, SizeOf(v_head_out), 0);
  FillChar(v_indegree, SizeOf(v_indegree), 0);
  FillChar(v_earliest, SizeOf(v_earliest), 0);
  FillChar(v_durations, SizeOf(v_durations), 0);
  FillChar(v_pending, SizeOf(v_pending), 0);
    v_digest := 17;
    v_scene := 0;
    while (v_scene < 32) do begin
      v_pass_id := 0;
      while (v_pass_id < 1024) do begin
        v_head_out[v_pass_id] := 0;
        v_indegree[v_pass_id] := 0;
        v_earliest[v_pass_id] := 0;
        v_durations[v_pass_id] := (1 + ((((v_pass_id * 19) + ((v_pass_id div 17) * 31)) + (v_scene * 13)) mod 57));
        v_pass_id := (v_pass_id + 1);
      end;
      v_edge := 0;
      v_pass_id := 1;
      while (v_pass_id < 1024) do begin
        v_count := (1 + (((v_pass_id * 31) + (v_scene * 11)) mod 3));
        v_j := 0;
        while (v_j < v_count) do begin
          v_producer := ((((v_pass_id * (19 + v_j)) + (v_scene * (13 + (v_j * 19)))) + ((v_pass_id div 31) * 11)) mod v_pass_id);
          v_consumers[v_edge] := v_pass_id;
          v_edge_next[v_edge] := v_head_out[v_producer];
          v_head_out[v_producer] := (v_edge + 1);
          v_indegree[v_pass_id] := (v_indegree[v_pass_id] + 1);
          v_edge := (v_edge + 1);
          v_j := (v_j + 1);
        end;
        v_pass_id := (v_pass_id + 1);
      end;
      v_read_index := 0;
      v_write_index := 1;
      v_pending[0] := 0;
      while (v_read_index < v_write_index) do begin
        v_pass_id := v_pending[v_read_index];
        v_edge := v_head_out[v_pass_id];
        v_finish := (v_earliest[v_pass_id] + v_durations[v_pass_id]);
        while (v_edge > 0) do begin
          v_consumer := v_consumers[(v_edge - 1)];
          if (v_finish > v_earliest[v_consumer]) then begin
            v_earliest[v_consumer] := v_finish;
          end;
          v_indegree[v_consumer] := (v_indegree[v_consumer] - 1);
          if (v_indegree[v_consumer] = 0) then begin
            v_pending[v_write_index] := v_consumer;
            v_write_index := (v_write_index + 1);
          end;
          v_edge := v_edge_next[(v_edge - 1)];
        end;
        v_read_index := (v_read_index + 1);
      end;
      v_pass_id := 0;
      while (v_pass_id < 1024) do begin
        v_digest := v_mix(v_digest, v_earliest[v_pass_id]);
        v_pass_id := (v_pass_id + 1);
      end;
      v_digest := v_mix(v_digest, v_write_index);
      v_scene := (v_scene + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
