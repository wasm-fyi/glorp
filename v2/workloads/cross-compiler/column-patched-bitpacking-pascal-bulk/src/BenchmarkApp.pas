library BenchmarkApp;

{$mode objfpc}

var
  v_input_values: array[0..2047] of LongInt;
  v_full_width: array[0..32] of LongInt;
  v_packed_bytes: array[0..4095] of LongInt;
  v_patches: array[0..2047] of LongInt;
  v_patch_signatures: array[0..2047] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_page, v_pos, v_value, v_block_id, v_used, v_total_width, v_write_index, v_accumulator, v_factor, v_index, v_width, v_power, v_more, v_spikes, v_sample, v_next_patch, v_read_index, v_width_index: LongInt;
begin
  FillChar(v_input_values, SizeOf(v_input_values), 0);
  FillChar(v_full_width, SizeOf(v_full_width), 0);
  FillChar(v_packed_bytes, SizeOf(v_packed_bytes), 0);
  FillChar(v_patches, SizeOf(v_patches), 0);
  FillChar(v_patch_signatures, SizeOf(v_patch_signatures), 0);
    v_digest := 17;
    v_page := 0;
    while (v_page < 32) do begin
      v_pos := 0;
      while (v_pos < 2048) do begin
        v_value := ((((v_pos * 73) + (v_page * 97)) + ((v_pos div 31) * 191)) mod (31 + (29 * (((v_pos div 128) + v_page) mod 13))));
        if ((((v_pos * 31) + (v_page * 13)) mod 97) < 4) then begin
          v_value := ((v_value + 5300) + (((v_pos * 131) + (v_page * 173)) mod 32768));
        end;
        v_input_values[v_pos] := v_value;
        v_pos := (v_pos + 1);
      end;
      v_block_id := 0;
      v_used := 0;
      v_total_width := 0;
      v_write_index := 0;
      v_accumulator := 0;
      v_factor := 1;
      while (v_block_id < 32) do begin
        v_index := (v_block_id * 64);
        v_width := 0;
        v_power := 1;
        v_more := 1;
        while (v_more > 0) do begin
          v_spikes := 0;
          v_sample := 0;
          while (v_sample < 64) do begin
            if (v_input_values[(v_index + v_sample)] >= v_power) then begin
              v_spikes := (v_spikes + 1);
            end;
            v_sample := (v_sample + 1);
          end;
          if (v_spikes <= 8) then begin
            v_more := 0;
          end else begin
            v_width := (v_width + 1);
            v_power := (v_power * 2);
          end;
        end;
        v_full_width[v_block_id] := v_power;
        v_total_width := (v_total_width + (64 * v_width));
        v_sample := 0;
        while (v_sample < 64) do begin
          v_value := v_input_values[(v_index + v_sample)];
          v_accumulator := (v_accumulator + ((v_value mod v_power) * v_factor));
          v_factor := (v_factor * v_power);
          while (v_factor >= 256) do begin
            v_packed_bytes[v_write_index] := (v_accumulator mod 256);
            v_accumulator := (v_accumulator div 256);
            v_factor := (v_factor div 256);
            v_write_index := (v_write_index + 1);
          end;
          if (v_value >= v_power) then begin
            v_patches[v_used] := v_value;
            v_patch_signatures[v_used] := (v_index + v_sample);
            v_used := (v_used + 1);
          end;
          v_sample := (v_sample + 1);
        end;
        v_block_id := (v_block_id + 1);
      end;
      if (v_factor > 1) then begin
        v_packed_bytes[v_write_index] := v_accumulator;
      end;
      v_digest := v_mix(v_digest, v_total_width);
      v_digest := v_mix(v_digest, v_used);
      v_pos := 0;
      v_next_patch := 0;
      v_read_index := 0;
      v_accumulator := 0;
      v_factor := 1;
      while (v_pos < 2048) do begin
        v_width_index := (v_pos div 64);
        v_power := v_full_width[v_width_index];
        while (v_factor < v_power) do begin
          v_accumulator := (v_accumulator + (v_packed_bytes[v_read_index] * v_factor));
          v_factor := (v_factor * 256);
          v_read_index := (v_read_index + 1);
        end;
        v_value := (v_accumulator mod v_power);
        v_accumulator := (v_accumulator div v_power);
        v_factor := (v_factor div v_power);
        if (v_next_patch < v_used) then begin
          if (v_patch_signatures[v_next_patch] = v_pos) then begin
            v_value := v_patches[v_next_patch];
            v_next_patch := (v_next_patch + 1);
          end;
        end;
        v_digest := v_mix(v_digest, v_value);
        v_pos := (v_pos + 1);
      end;
      v_page := (v_page + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
