library BenchmarkApp;

{$mode objfpc}

var
  v_coverage_mask: array[0..4095] of LongInt;
  v_pending_mask: array[0..4095] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_frame, v_pixel, v_x, v_y, v_footprint, v_assigned, v_phase, v_count, v_runs, v_prev, v_pixels, v_value: LongInt;
begin
  FillChar(v_coverage_mask, SizeOf(v_coverage_mask), 0);
  FillChar(v_pending_mask, SizeOf(v_pending_mask), 0);
    v_digest := 17;
    v_frame := 0;
    while (v_frame < 25) do begin
      v_pixel := 0;
      while (v_pixel < 4096) do begin
        v_x := (v_pixel mod 64);
        v_y := (v_pixel div 64);
        v_footprint := ((((((v_x div 9) * (v_y div 7)) + (v_frame * (v_y div 11))) + (v_x * 3)) + (v_y * 5)) mod 47);
        v_assigned := 0;
        if ((v_footprint < 18) or (((((v_x + v_y) + v_frame) mod 16) < 10) and ((((v_x + (3 * v_y)) + v_frame) mod 37) < 25))) then begin
          v_assigned := 1;
        end;
        if (((((v_x * 13) + (v_y * 19)) + (v_frame * 17)) mod 61) < 4) then begin
          v_assigned := (1 - v_assigned);
        end;
        v_coverage_mask[v_pixel] := v_assigned;
        v_pixel := (v_pixel + 1);
      end;
      v_phase := 0;
      while (v_phase < 4) do begin
        v_pixel := 0;
        while (v_pixel < 4096) do begin
          v_count := v_coverage_mask[v_pixel];
          if ((v_pixel mod 64) > 0) then begin
            v_count := (v_count + v_coverage_mask[(v_pixel - 1)]);
          end;
          if ((v_pixel mod 64) < 63) then begin
            v_count := (v_count + v_coverage_mask[(v_pixel + 1)]);
          end;
          if (v_pixel >= 64) then begin
            v_count := (v_count + v_coverage_mask[(v_pixel - 64)]);
          end;
          if (v_pixel < 4032) then begin
            v_count := (v_count + v_coverage_mask[(v_pixel + 64)]);
          end;
          v_assigned := 0;
          if ((v_phase = 0) or (v_phase = 3)) then begin
            if (v_count = 5) then begin
              v_assigned := 1;
            end;
          end else begin
            if (v_count > 0) then begin
              v_assigned := 1;
            end;
          end;
          v_pending_mask[v_pixel] := v_assigned;
          v_pixel := (v_pixel + 1);
        end;
        v_pixel := 0;
        while (v_pixel < 4096) do begin
          v_coverage_mask[v_pixel] := v_pending_mask[v_pixel];
          v_pixel := (v_pixel + 1);
        end;
        v_phase := (v_phase + 1);
      end;
      v_y := 0;
      while (v_y < 64) do begin
        v_x := 0;
        v_runs := 0;
        v_prev := 0;
        v_pixels := 0;
        while (v_x < 64) do begin
          v_value := v_coverage_mask[((v_y * 64) + v_x)];
          if (v_value > v_prev) then begin
            v_runs := (v_runs + 1);
          end;
          v_pixels := (v_pixels + v_value);
          v_prev := v_value;
          v_x := (v_x + 1);
        end;
        v_digest := v_mix(v_digest, ((65 * v_runs) + v_pixels));
        v_y := (v_y + 1);
      end;
      v_frame := (v_frame + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
