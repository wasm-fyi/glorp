"""Reconstruct damaged pixels by solving the discrete Laplace update."""

digest = 17
for plate in range(27):
    cx, cy = 10 + plate * 3 % 22, 6 + plate * 5 % 20
    image = {(x, y): (7 * x + 13 * y + x * y + 11 * plate) % 256
             for y in range(32) for x in range(40)}
    defect = [(x, y) for x, y in image
              if 0 < x < 39 and 0 < y < 31 and 2 * (x - cx) ** 2 + (y - cy) ** 2 < 40]
    image.update(dict.fromkeys(defect, 128))
    for iteration in range(28):
        image.update({(x, y): (image[x - 1, y] + image[x + 1, y] +
                              image[x, y - 1] + image[x, y + 1] + 2) // 4 for x, y in defect})
    for x, y in defect:
        digest = (digest * 31 + 3 * (y * 40 + x) + image[x, y]) % 16777213
print(digest)
