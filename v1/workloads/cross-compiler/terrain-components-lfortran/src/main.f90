program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Union-find labeling of islands in tiled categorical terrain with per-region bounds.

  integer function root(x, label) result(result_value)
    integer :: x
    integer :: label(0:9599)
    integer :: node
    node = x
    do while (label(node) /= node)
      label(node) = label(label(node))
      node = label(node)
    end do
    result_value = node
    return
  end function root

  integer function merge(first, second, label, size, mins, maxs) result(result_value)
    integer :: first, second
    integer :: label(0:9599)
    integer :: size(0:9599)
    integer :: mins(0:9599)
    integer :: maxs(0:9599)
    integer :: a, b, temp
    a = root(first, label)
    b = root(second, label)
    if (a /= b) then
      if ((size(b) > size(a)) .or. ((size(b) == size(a)) .and. (b < a))) then
        temp = a
        a = b
        b = temp
      end if
      label(b) = a
      size(a) = (size(a) + size(b))
      if (mins(b) < mins(a)) then
        mins(a) = mins(b)
      end if
      if (maxs(b) > maxs(a)) then
        maxs(a) = maxs(b)
      end if
    end if
    result_value = 0
    return
  end function merge

  integer function land(p, season) result(result_value)
    integer :: p, season
    integer :: x, y
    x = mod(p, 120)
    y = (p / 120)
    result_value = (mod(((((x / 9) * (y / 7)) * 5) + mod((((x * 79) + (y * 43)) + (season * 37)), 53)), 37) / 17)
    return
  end function land

  integer function benchmark() result(result_value)
    integer :: label(0:9599)
    integer :: size(0:9599)
    integer :: mins(0:9599)
    integer :: maxs(0:9599)
    integer :: digest, season, p, h, r
    integer :: discarded
    digest = 17
    season = 0
    do while (season < 30)
      p = 0
      do while (p < 9600)
        label(p) = p
        size(p) = 1
        mins(p) = p
        maxs(p) = p
        p = (p + 1)
      end do
      p = 0
      do while (p < 9600)
        h = land(p, season)
        if (h /= 0) then
          if ((mod(p, 120) /= 0) .and. (land((p - 1), season) == h)) then
            discarded = merge(p, (p - 1), label, size, mins, maxs)
          end if
          if ((p >= 120) .and. (land((p - 120), season) == h)) then
            discarded = merge(p, (p - 120), label, size, mins, maxs)
          end if
        end if
        p = (p + 1)
      end do
      p = 0
      do while (p < 9600)
        if (land(p, season) /= 0) then
          r = root(p, label)
          if (p == mins(r)) then
            digest = mix(digest, p)
            digest = mix(digest, size(r))
            digest = mix(digest, maxs(r))
          end if
        end if
        p = (p + 1)
      end do
      season = (season + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
