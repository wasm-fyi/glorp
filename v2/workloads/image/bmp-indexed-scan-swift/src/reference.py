"""Compute raster luminance on the original palette and upright scanlines."""

digest = 17
for scene in range(47):
    width, height = 29 + 17 * scene % 91, 37 + 11 * scene % 49
    palette = [((77 * ((entry * 19 + scene * 7) % 256)
                 + 150 * ((entry * 13 + scene * 11) % 256)
                 + 29 * ((entry * 23 + scene * 17) % 256) + 128) // 256)
               for entry in range(64)]
    for line in range(height):
        for column in range(width):
            index = (13 * (column // 7) + 19 * (line // 5) + column * line + 5 * scene) % 64
            digest = (digest * 31 + palette[index] + (column + 2 * line) % 37) % 16777213
print(digest)
