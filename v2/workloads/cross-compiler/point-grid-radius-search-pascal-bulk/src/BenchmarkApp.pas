library BenchmarkApp;

{$mode objfpc}

var
  v_buckets: array[0..255] of LongInt;
  v_next_point: array[0..2048] of LongInt;
  v_point_x: array[0..2048] of LongInt;
  v_point_y: array[0..2048] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_survey, v_slot, v_entity_id, v_x, v_y, v_request, v_radius, v_cutoff, v_closest, v_count, v_low_y, v_high_y, v_low_x, v_high_x, v_box_y, v_box_x, v_dx, v_dy, v_distance: LongInt;
begin
  FillChar(v_buckets, SizeOf(v_buckets), 0);
  FillChar(v_next_point, SizeOf(v_next_point), 0);
  FillChar(v_point_x, SizeOf(v_point_x), 0);
  FillChar(v_point_y, SizeOf(v_point_y), 0);
    v_digest := 17;
    v_survey := 0;
    while (v_survey < 28) do begin
      v_slot := 0;
      while (v_slot < 256) do begin
        v_buckets[v_slot] := 0;
        v_slot := (v_slot + 1);
      end;
      v_entity_id := 1;
      while (v_entity_id <= 2048) do begin
        v_x := ((((v_entity_id * 109) + (((v_entity_id div 37) * v_survey) * 43)) + (v_survey * 71)) mod 1024);
        v_y := ((((v_entity_id * 157) + ((v_entity_id div 19) * 31)) + (v_survey * 37)) mod 1024);
        v_slot := (((v_y div 64) * 16) + (v_x div 64));
        v_point_x[v_entity_id] := v_x;
        v_point_y[v_entity_id] := v_y;
        v_next_point[v_entity_id] := v_buckets[v_slot];
        v_buckets[v_slot] := v_entity_id;
        v_entity_id := (v_entity_id + 1);
      end;
      v_request := 0;
      while (v_request < 160) do begin
        v_x := ((((v_request * 71) + (((v_request div 11) * v_survey) * 37)) + (v_survey * 17)) mod 1024);
        v_y := ((((v_request * 193) + ((v_request div 17) * 47)) + (v_survey * 53)) mod 1024);
        v_radius := (14 + (((v_request * 13) + (v_survey * 17)) mod 119));
        v_cutoff := (v_radius * v_radius);
        v_closest := (v_cutoff + 1);
        v_count := 0;
        v_low_y := 0;
        v_high_y := 15;
        v_low_x := 0;
        v_high_x := 15;
        if (v_x >= v_radius) then begin
          v_low_x := ((v_x - v_radius) div 64);
        end;
        if (v_y >= v_radius) then begin
          v_low_y := ((v_y - v_radius) div 64);
        end;
        if ((v_x + v_radius) < 1024) then begin
          v_high_x := ((v_x + v_radius) div 64);
        end;
        if ((v_y + v_radius) < 1024) then begin
          v_high_y := ((v_y + v_radius) div 64);
        end;
        v_box_y := v_low_y;
        while (v_box_y <= v_high_y) do begin
          v_box_x := v_low_x;
          while (v_box_x <= v_high_x) do begin
            v_entity_id := v_buckets[((16 * v_box_y) + v_box_x)];
            while (v_entity_id > 0) do begin
              v_dx := (v_x - v_point_x[v_entity_id]);
              v_dy := (v_y - v_point_y[v_entity_id]);
              v_distance := ((v_dx * v_dx) + (v_dy * v_dy));
              if (v_distance <= v_cutoff) then begin
                v_count := (v_count + 1);
                if (v_distance < v_closest) then begin
                  v_closest := v_distance;
                end;
              end;
              v_entity_id := v_next_point[v_entity_id];
            end;
            v_box_x := (v_box_x + 1);
          end;
          v_box_y := (v_box_y + 1);
        end;
        v_digest := v_mix(v_digest, v_count);
        v_digest := v_mix(v_digest, v_closest);
        v_request := (v_request + 1);
      end;
      v_survey := (v_survey + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
