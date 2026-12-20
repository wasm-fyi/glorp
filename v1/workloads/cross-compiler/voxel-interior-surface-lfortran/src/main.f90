program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Flood-fills the air around a voxel part to distinguish exposed surfaces from sealed cavities.

  integer function benchmark() result(result_value)
    integer :: voxels(0:13823)
    integer :: accessible(0:13823)
    integer :: queue(0:13823)
    integer :: digest, part, cell, x, y, z, ax, ay, az, radius, shell, read_index, write_index, sides, direction, neighbor, enclosed
    digest = 17
    part = 0
    do while (part < 24)
      cell = 0
      do while (cell < 13824)
        x = mod(cell, 24)
        y = mod((cell / 24), 24)
        z = (cell / 576)
        ax = (x - 11)
        ay = (y - 11)
        az = (z - 11)
        radius = (((ax * ax) + (ay * ay)) + (az * az))
        shell = 0
        if ((radius >= (31 + mod(part, 11))) .and. (radius < (88 + mod(part, 21)))) then
          shell = 1
        end if
        if ((mod(((((x * 31) + (y * 19)) + (z * 37)) + (part * 13)), 97) < 5) .and. (radius < 133)) then
          shell = 1
        end if
        if ((mod((x + part), 7) == 0) .and. (mod((y + (2 * part)), 5) == 0)) then
          shell = 0
        end if
        voxels(cell) = shell
        accessible(cell) = 0
        cell = (cell + 1)
      end do
      read_index = 0
      write_index = 1
      accessible(0) = 1
      queue(0) = 0
      sides = 0
      do while (read_index < write_index)
        cell = queue(read_index)
        x = mod(cell, 24)
        y = mod((cell / 24), 24)
        z = (cell / 576)
        direction = 0
        do while (direction < 6)
          neighbor = cell
          if ((direction == 0) .and. (x > 0)) then
            neighbor = (cell - 1)
          else if ((direction == 1) .and. (x < 23)) then
            neighbor = (cell + 1)
          else if ((direction == 2) .and. (y > 0)) then
            neighbor = (cell - 24)
          else if ((direction == 3) .and. (y < 23)) then
            neighbor = (cell + 24)
          else if ((direction == 4) .and. (z > 0)) then
            neighbor = (cell - 576)
          else if ((direction == 5) .and. (z < 23)) then
            neighbor = (cell + 576)
          end if
          if (voxels(neighbor) == 1) then
            sides = (sides + 1)
          else if (accessible(neighbor) == 0) then
            accessible(neighbor) = 1
            queue(write_index) = neighbor
            write_index = (write_index + 1)
          end if
          direction = (direction + 1)
        end do
        read_index = (read_index + 1)
      end do
      enclosed = 0
      cell = 0
      do while (cell < 13824)
        if ((voxels(cell) == 0) .and. (accessible(cell) == 0)) then
          enclosed = (enclosed + 1)
        end if
        cell = (cell + 1)
      end do
      digest = mix(digest, sides)
      digest = mix(digest, write_index)
      digest = mix(digest, enclosed)
      part = (part + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
