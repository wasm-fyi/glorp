library BenchmarkApp;

{$mode objfpc}

var
  v_incident: array[0..1535] of LongInt;
  v_incidence_next: array[0..3071] of LongInt;
  v_incidence_item: array[0..3071] of LongInt;
  v_forbidden: array[0..127] of LongInt;
  v_batch_color: array[0..1535] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_scene, v_node_id, v_color, v_edge, v_first, v_second, v_side_id, v_item, v_prev, v_base: LongInt;
begin
  FillChar(v_incident, SizeOf(v_incident), 0);
  FillChar(v_incidence_next, SizeOf(v_incidence_next), 0);
  FillChar(v_incidence_item, SizeOf(v_incidence_item), 0);
  FillChar(v_forbidden, SizeOf(v_forbidden), 0);
  FillChar(v_batch_color, SizeOf(v_batch_color), 0);
    v_digest := 17;
    v_scene := 0;
    while (v_scene < 32) do begin
      v_node_id := 0;
      while (v_node_id < 1536) do begin
        v_incident[v_node_id] := 0;
        v_node_id := (v_node_id + 1);
      end;
      v_color := 0;
      while (v_color < 128) do begin
        v_forbidden[v_color] := 0;
        v_color := (v_color + 1);
      end;
      v_edge := 0;
      while (v_edge < 1536) do begin
        v_first := ((((v_edge * 71) + ((v_edge div 11) * 47)) + (v_scene * 29)) mod 1536);
        v_second := (((v_first + 1) + (((v_edge * 31) + (v_scene * 17)) mod 53)) mod 1536);
        v_side_id := 0;
        while (v_side_id < 2) do begin
          v_node_id := v_first;
          if (v_side_id = 1) then begin
            v_node_id := v_second;
          end;
          v_item := v_incident[v_node_id];
          while (v_item > 0) do begin
            v_prev := v_incidence_item[(v_item - 1)];
            v_color := v_batch_color[v_prev];
            v_forbidden[v_color] := (v_edge + 1);
            v_item := v_incidence_next[(v_item - 1)];
          end;
          v_side_id := (v_side_id + 1);
        end;
        v_color := 0;
        while (v_forbidden[v_color] = (v_edge + 1)) do begin
          v_color := (v_color + 1);
        end;
        v_batch_color[v_edge] := v_color;
        v_base := (2 * v_edge);
        v_incidence_item[v_base] := v_edge;
        v_incidence_item[(v_base + 1)] := v_edge;
        v_incidence_next[v_base] := v_incident[v_first];
        v_incidence_next[(v_base + 1)] := v_incident[v_second];
        v_incident[v_first] := (v_base + 1);
        v_incident[v_second] := (v_base + 2);
        v_digest := v_mix(v_digest, v_color);
        v_edge := (v_edge + 1);
      end;
      v_scene := (v_scene + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
