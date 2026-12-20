library BenchmarkApp;

{$mode objfpc}

var
  v_base_map: array[0..3071] of LongInt;
  v_horizontal: array[0..3071] of LongInt;
  v_result_map: array[0..3071] of LongInt;
  v_ridge: array[0..63] of LongInt;
  v_boundary: array[0..63] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_district, v_x, v_axis, v_lines, v_span, v_stride, v_line_id, v_origin, v_size, v_pos, v_p, v_current, v_start_at, v_searching, v_prior, v_q, v_previous, v_numerator, v_denominator, v_v, v_next_id, v_choosing, v_source_id, v_delta: LongInt;
begin
  FillChar(v_base_map, SizeOf(v_base_map), 0);
  FillChar(v_horizontal, SizeOf(v_horizontal), 0);
  FillChar(v_result_map, SizeOf(v_result_map), 0);
  FillChar(v_ridge, SizeOf(v_ridge), 0);
  FillChar(v_boundary, SizeOf(v_boundary), 0);
    v_digest := 17;
    v_district := 0;
    while (v_district < 22) do begin
      v_x := 0;
      while (v_x < 3072) do begin
        v_base_map[v_x] := 16384;
        if (((((v_x * 97) + ((v_x div 29) * 43)) + (17 * v_district)) mod 199) < 4) then begin
          v_base_map[v_x] := 0;
        end;
        v_x := (v_x + 1);
      end;
      v_axis := 0;
      while (v_axis < 2) do begin
        v_lines := 48;
        v_span := 64;
        v_stride := 1;
        if (v_axis = 1) then begin
          v_lines := 64;
          v_span := 48;
          v_stride := 64;
        end;
        v_line_id := 0;
        while (v_line_id < v_lines) do begin
          v_origin := (v_line_id * 64);
          if (v_axis = 1) then begin
            v_origin := v_line_id;
          end;
          v_size := 1;
          v_ridge[0] := 0;
          v_boundary[0] := (-16384);
          v_pos := 1;
          while (v_pos < v_span) do begin
            v_p := (v_origin + (v_pos * v_stride));
            v_current := v_base_map[v_p];
            if (v_axis = 1) then begin
              v_current := v_horizontal[v_p];
            end;
            v_start_at := 0;
            v_searching := 1;
            while (v_searching > 0) do begin
              v_prior := v_ridge[(v_size - 1)];
              v_q := (v_origin + (v_prior * v_stride));
              v_previous := v_base_map[v_q];
              if (v_axis = 1) then begin
                v_previous := v_horizontal[v_q];
              end;
              v_numerator := (((v_current + (v_pos * v_pos)) - v_previous) - (v_prior * v_prior));
              v_denominator := (2 * (v_pos - v_prior));
              v_start_at := (v_numerator div v_denominator);
              if ((v_numerator > 0) and ((v_numerator mod v_denominator) > 0)) then begin
                v_start_at := (v_start_at + 1);
              end;
              if (v_start_at > v_boundary[(v_size - 1)]) then begin
                v_searching := 0;
              end else begin
                v_size := (v_size - 1);
              end;
            end;
            v_ridge[v_size] := v_pos;
            v_boundary[v_size] := v_start_at;
            v_size := (v_size + 1);
            v_pos := (v_pos + 1);
          end;
          v_v := 0;
          v_pos := 0;
          while (v_pos < v_span) do begin
            v_next_id := (v_v + 1);
            v_choosing := 1;
            while ((v_next_id < v_size) and (v_choosing > 0)) do begin
              if (v_boundary[v_next_id] <= v_pos) then begin
                v_v := v_next_id;
                v_next_id := (v_next_id + 1);
              end else begin
                v_choosing := 0;
              end;
            end;
            v_source_id := v_ridge[v_v];
            v_delta := (v_pos - v_source_id);
            v_q := (v_origin + (v_source_id * v_stride));
            v_p := (v_origin + (v_pos * v_stride));
            if (v_axis = 0) then begin
              v_horizontal[v_p] := (v_base_map[v_q] + (v_delta * v_delta));
            end else begin
              v_result_map[v_p] := (v_horizontal[v_q] + (v_delta * v_delta));
            end;
            v_pos := (v_pos + 1);
          end;
          v_line_id := (v_line_id + 1);
        end;
        v_axis := (v_axis + 1);
      end;
      v_x := 0;
      while (v_x < 3072) do begin
        v_digest := v_mix(v_digest, v_result_map[v_x]);
        v_x := (v_x + 1);
      end;
      v_district := (v_district + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
