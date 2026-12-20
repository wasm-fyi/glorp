package org.wasmfyi.glorp;

public final class Mosaic {
  private record Tile(int x, int y, int width, int height, int pressure) {}

  public static int benchmark() {
    var tiles = new Tile[] {
      new Tile(0, 0, 4, 3, 90), new Tile(3, 1, 4, 4, 120),
      new Tile(2, 3, 3, 3, 70), new Tile(6, 2, 2, 4, 105)
    };
    var pressure = new int[8][6];
    for (var tile : tiles) {
      for (int x = tile.x; x < tile.x + tile.width; x++) {
        for (int y = tile.y; y < tile.y + tile.height; y++) {
          pressure[x][y] = (pressure[x][y] + tile.pressure) / (pressure[x][y] == 0 ? 1 : 2);
        }
      }
    }
    int gradient = 0;
    for (int x = 0; x < 7; x++) {
      for (int y = 0; y < 5; y++) {
        int edge = pressure[x][y] - pressure[x + 1][y + 1];
        gradient += edge < 0 ? -edge : edge;
      }
    }
    return gradient;
  }
}
