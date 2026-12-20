program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Calibrates thermal scanlines and routes masked hotspots through a separate gain curve before summing energy by sensor band.

  integer function benchmark() result(result_value)
    integer :: band_exposure(0:15)
    integer :: digest, frame, band, sample, x, y, raw_peak, dark, gain, corrected
    digest = 17
    frame = 0
    do while (frame < 32)
      band = 0
      do while (band < 16)
        band_exposure(band) = 0
        band = (band + 1)
      end do
      sample = 0
      do while (sample < 16384)
        x = mod(sample, 128)
        y = (sample / 128)
        raw_peak = mod(((((73 * x) + (47 * y)) + (17 * frame)) + ((x * y) * 3)), 4096)
        dark = (80 + mod(((11 * x) + (5 * frame)), 240))
        gain = (4 + mod(((x / 8) + frame), 7))
        corrected = (raw_peak - dark)
        if (corrected < 0) then
          corrected = 0
        end if
        if (mod((((29 * x) + (17 * y)) + (7 * frame)), 119) < 21) then
          corrected = ((corrected / 4) + 704)
        else
          corrected = ((corrected * gain) / 8)
        end if
        if (corrected > 4095) then
          corrected = 4095
        end if
        band = (x / 8)
        band_exposure(band) = (band_exposure(band) + corrected)
        sample = (sample + 1)
      end do
      band = 0
      do while (band < 16)
        digest = mix(digest, band_exposure(band))
        band = (band + 1)
      end do
      frame = (frame + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
