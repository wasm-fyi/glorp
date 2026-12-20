program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Accumulates optical exposure and saturation counts over masked tiles from a bank of inspection sensors.

  integer function benchmark() result(result_value)
    integer :: luminance(0:20479)
    integer :: usable(0:20479)
    integer :: tile_exposure(0:79)
    integer :: tile_saturation(0:79)
    integer :: digest, frame, i, x, y, mask_value, tile, reading
    digest = 17
    frame = 0
    do while (frame < 18)
      i = 0
      do while (i < 20480)
        x = mod(i, 160)
        y = (i / 160)
        luminance(i) = mod(((((x * 31) + (y * 19)) + ((x * y) * 13)) + (((x / 17) * frame) * 47)), 1024)
        mask_value = 1
        if (mod((((x * 11) + (y * 17)) + (frame * 31)), 73) < 7) then
          mask_value = 0
        end if
        usable(i) = mask_value
        i = (i + 1)
      end do
      i = 0
      do while (i < 80)
        tile_exposure(i) = 0
        tile_saturation(i) = 0
        i = (i + 1)
      end do
      i = 0
      do while (i < 20480)
        x = mod(i, 160)
        y = (i / 160)
        tile = ((x / 16) + (10 * (y / 16)))
        reading = luminance(i)
        tile_exposure(tile) = (tile_exposure(tile) + (reading * usable(i)))
        if ((reading >= 984) .and. (usable(i) > 0)) then
          tile_saturation(tile) = (tile_saturation(tile) + 1)
        end if
        i = (i + 1)
      end do
      i = 0
      do while (i < 80)
        digest = mix(digest, tile_exposure(i))
        digest = mix(digest, tile_saturation(i))
        i = (i + 1)
      end do
      frame = (frame + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
