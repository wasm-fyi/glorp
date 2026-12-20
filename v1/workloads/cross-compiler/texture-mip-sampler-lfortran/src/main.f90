program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Builds two image mip levels and evaluates subpixel bilinear samples along deterministic camera paths.

  integer function benchmark() result(result_value)
    integer :: texels(0:4095)
    integer :: mip_one(0:1023)
    integer :: mip_two(0:255)
    integer :: digest, mip_case, pos, x, y, base, sample, x_fp, y_fp, level, band, scale, xf, yf, r, b, a00, a01, a10, a11, top, bottom, value
    digest = 17
    mip_case = 0
    do while (mip_case < 28)
      pos = 0
      do while (pos < 4096)
        x = mod(pos, 64)
        y = (pos / 64)
        texels(pos) = mod(((((x * 73) + (y * 43)) + (mip_case * 29)) + (((x / 9) * (y / 5)) * 67)), 256)
        pos = (pos + 1)
      end do
      pos = 0
      do while (pos < 1024)
        base = (((pos / 32) * 128) + (mod(pos, 32) * 2))
        mip_one(pos) = (((((texels(base) + texels((base + 1))) + texels((base + 64))) + texels((base + 65))) + 2) / 4)
        pos = (pos + 1)
      end do
      pos = 0
      do while (pos < 256)
        base = (((pos / 16) * 64) + (mod(pos, 16) * 2))
        mip_two(pos) = (((((mip_one(base) + mip_one((base + 1))) + mip_one((base + 32))) + mip_one((base + 33))) + 2) / 4)
        pos = (pos + 1)
      end do
      sample = 0
      do while (sample < 8192)
        x_fp = mod((((sample * (97 + mod(mip_case, 11))) + ((sample / 37) * 71)) + (mip_case * 19)), 4096)
        y_fp = mod((((sample * (59 + mod(mip_case, 17))) + ((sample / 23) * 131)) + (mip_case * 37)), 4096)
        level = mod((((sample * 13) + (mip_case * 7)) + ((sample / 89) * 31)), 3)
        band = 64
        if (level == 1) then
          band = 32
        else if (level == 2) then
          band = 16
        end if
        scale = (64 / band)
        x_fp = (x_fp / scale)
        y_fp = (y_fp / scale)
        x = (x_fp / 64)
        y = (y_fp / 64)
        xf = mod(x_fp, 64)
        yf = mod(y_fp, 64)
        r = mod((x + 1), band)
        b = mod((y + 1), band)
        a00 = 0
        a01 = 0
        a10 = 0
        a11 = 0
        if (level == 0) then
          a00 = texels(((y * band) + x))
          a01 = texels(((y * band) + r))
          a10 = texels(((b * band) + x))
          a11 = texels(((b * band) + r))
        else if (level == 1) then
          a00 = mip_one(((y * band) + x))
          a01 = mip_one(((y * band) + r))
          a10 = mip_one(((b * band) + x))
          a11 = mip_one(((b * band) + r))
        else
          a00 = mip_two(((y * band) + x))
          a01 = mip_two(((y * band) + r))
          a10 = mip_two(((b * band) + x))
          a11 = mip_two(((b * band) + r))
        end if
        top = ((a00 * (64 - xf)) + (a01 * xf))
        bottom = ((a10 * (64 - xf)) + (a11 * xf))
        value = ((((top * (64 - yf)) + (bottom * yf)) + 2048) / 4096)
        digest = mix(digest, value)
        sample = (sample + 1)
      end do
      mip_case = (mip_case + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
