#ifndef BURROW_DESKTOP_TRAY_BADGE_H_
#define BURROW_DESKTOP_TRAY_BADGE_H_

// Верхний правый угол. Белая кайма отделяет точку от логотипа
// и от тёмного фона панели. Оба формата хранят непрозрачный цвет.
namespace burrow {

enum class PixelOrder { Argb, Bgra };

inline void DrawUnreadDot(unsigned char* pixels, int width, int height,
                          PixelOrder order) {
  const int size = width < height ? width : height;
  const int radius = size / 5;
  const int inner = radius - (size + 19) / 20;
  if (inner <= 0) return;
  for (int y = 0; y < radius * 2; ++y) {
    for (int x = width - radius * 2; x < width; ++x) {
      const int dx = 2 * (x - width + radius) + 1;
      const int dy = 2 * (y - radius) + 1;
      const int d = dx * dx + dy * dy;
      if (d > 4 * radius * radius) continue;
      auto* p = pixels + (y * width + x) * 4;
      const bool red = d <= 4 * inner * inner;
      p[0] = p[1] = p[2] = p[3] = 255;
      if (red) {
        p[order == PixelOrder::Argb ? 2 : 1] = 49;
        p[order == PixelOrder::Argb ? 3 : 0] = 78;
      }
    }
  }
}

}  // namespace burrow
#endif
