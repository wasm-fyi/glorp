library BenchmarkApp;

{$mode objfpc}

var
  v_sample_block: array[0..255] of LongInt;
  v_power: array[0..255] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_instrument, v_bin, v_frame, v_sample, v_carriers, v_lane, v_speaker, v_code_sign, v_address, v_stride, v_group, v_item, v_left, v_right, v_a, v_b, v_coefficient, v_place, v_best: LongInt;
begin
  FillChar(v_sample_block, SizeOf(v_sample_block), 0);
  FillChar(v_power, SizeOf(v_power), 0);
    v_digest := 17;
    v_instrument := 0;
    while (v_instrument < 32) do begin
      v_bin := 0;
      while (v_bin < 256) do begin
        v_power[v_bin] := 0;
        v_bin := (v_bin + 1);
      end;
      v_frame := 0;
      while (v_frame < 24) do begin
        v_sample := 0;
        while (v_sample < 256) do begin
          v_carriers := 0;
          v_lane := 1;
          while (v_lane <= 8) do begin
            v_speaker := ((((v_instrument * 37) + (v_frame * 11)) + (v_lane * 53)) mod 256);
            v_code_sign := 1;
            v_address := v_sample;
            while ((v_address > 0) and (v_speaker > 0)) do begin
              if (((v_address mod 2) = 1) and ((v_speaker mod 2) = 1)) then begin
                v_code_sign := (0 - v_code_sign);
              end;
              v_address := (v_address div 2);
              v_speaker := (v_speaker div 2);
            end;
            v_carriers := (v_carriers + (v_code_sign * ((13 + (v_lane * v_lane)) + (v_frame mod 7))));
            v_lane := (v_lane + 1);
          end;
          v_sample_block[v_sample] := ((v_carriers + ((((v_sample * 31) + (v_instrument * 13)) + (v_frame * 17)) mod 61)) - 30);
          v_sample := (v_sample + 1);
        end;
        v_stride := 1;
        while (v_stride < 256) do begin
          v_group := 0;
          while (v_group < 256) do begin
            v_item := 0;
            while (v_item < v_stride) do begin
              v_left := (v_group + v_item);
              v_right := (v_left + v_stride);
              v_a := v_sample_block[v_left];
              v_b := v_sample_block[v_right];
              v_sample_block[v_left] := (v_a + v_b);
              v_sample_block[v_right] := (v_a - v_b);
              v_item := (v_item + 1);
            end;
            v_group := (v_group + (v_stride * 2));
          end;
          v_stride := (v_stride * 2);
        end;
        v_bin := 0;
        while (v_bin < 256) do begin
          v_coefficient := v_sample_block[v_bin];
          if (v_coefficient < 0) then begin
            v_coefficient := (0 - v_coefficient);
          end;
          v_power[v_bin] := (v_power[v_bin] + v_coefficient);
          v_bin := (v_bin + 1);
        end;
        v_frame := (v_frame + 1);
      end;
      v_place := 0;
      while (v_place < 12) do begin
        v_best := 0;
        v_bin := 1;
        while (v_bin < 256) do begin
          if (v_power[v_bin] > v_power[v_best]) then begin
            v_best := v_bin;
          end;
          v_bin := (v_bin + 1);
        end;
        v_digest := v_mix(v_digest, v_best);
        v_digest := v_mix(v_digest, v_power[v_best]);
        v_power[v_best] := 0;
        v_place := (v_place + 1);
      end;
      v_instrument := (v_instrument + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
