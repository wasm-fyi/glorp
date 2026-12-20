library BenchmarkApp;

{$mode objfpc}

var
  v_pixels: array[0..1727] of LongInt;
  v_weights: array[0..161] of LongInt;
  v_features: array[0..2903] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_image_id, v_pos, v_channel, v_x, v_y, v_output_channel, v_sum, v_index, v_source_pos, v_filter_pos, v_p, v_value: LongInt;
begin
  FillChar(v_pixels, SizeOf(v_pixels), 0);
  FillChar(v_weights, SizeOf(v_weights), 0);
  FillChar(v_features, SizeOf(v_features), 0);
    v_digest := 17;
    v_image_id := 0;
    while (v_image_id < 24) do begin
      v_pos := 0;
      while (v_pos < 1728) do begin
        v_channel := (v_pos mod 3);
        v_x := ((v_pos div 3) mod 24);
        v_y := (v_pos div 72);
        v_pixels[v_pos] := (((((((v_x * 71) + (v_y * 43)) + (((v_x div 7) * (v_y div 5)) * 11)) + (v_image_id * 37)) + (v_channel * 53)) mod 127) - 63);
        v_pos := (v_pos + 1);
      end;
      v_pos := 0;
      while (v_pos < 162) do begin
        v_weights[v_pos] := (((((v_pos * 19) + (v_image_id * 3)) + ((v_pos div 17) * 7)) mod 17) - 8);
        v_pos := (v_pos + 1);
      end;
      v_y := 0;
      while (v_y < 22) do begin
        v_x := 0;
        while (v_x < 22) do begin
          v_output_channel := 0;
          while (v_output_channel < 6) do begin
            v_sum := ((((v_output_channel * 71) + (v_image_id * 31)) mod 256) - 128);
            v_channel := 0;
            while (v_channel < 3) do begin
              if ((v_channel mod 2) = (v_output_channel mod 2)) then begin
                v_index := 0;
                while (v_index < 9) do begin
                  v_source_pos := ((((v_y + (v_index div 3)) * 72) + ((v_x + (v_index mod 3)) * 3)) + v_channel);
                  v_filter_pos := (((v_output_channel * 27) + (v_channel * 9)) + v_index);
                  v_sum := (v_sum + (v_pixels[v_source_pos] * v_weights[v_filter_pos]));
                  v_index := (v_index + 1);
                end;
              end;
              v_channel := (v_channel + 1);
            end;
            v_sum := (v_sum div 16);
            if (v_sum < 0) then begin
              v_sum := 0;
            end;
            if (v_sum > 255) then begin
              v_sum := 255;
            end;
            v_features[((((v_y * 22) + v_x) * 6) + v_output_channel)] := v_sum;
            v_output_channel := (v_output_channel + 1);
          end;
          v_x := (v_x + 1);
        end;
        v_y := (v_y + 1);
      end;
      v_y := 0;
      while (v_y < 22) do begin
        v_x := 0;
        while (v_x < 22) do begin
          v_channel := 0;
          while (v_channel < 6) do begin
            v_p := ((((v_y * 22) + v_x) * 6) + v_channel);
            v_value := v_features[v_p];
            if (v_features[(v_p + 6)] > v_value) then begin
              v_value := v_features[(v_p + 6)];
            end;
            if (v_features[(v_p + 132)] > v_value) then begin
              v_value := v_features[(v_p + 132)];
            end;
            if (v_features[(v_p + 138)] > v_value) then begin
              v_value := v_features[(v_p + 138)];
            end;
            v_digest := v_mix(v_digest, v_value);
            v_channel := (v_channel + 1);
          end;
          v_x := (v_x + 2);
        end;
        v_y := (v_y + 2);
      end;
      v_image_id := (v_image_id + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
