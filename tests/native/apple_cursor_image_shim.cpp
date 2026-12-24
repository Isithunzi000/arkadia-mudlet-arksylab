// Test-harness only (never shipped in the plugin package).
// Loaded via DYLD_INSERT_LIBRARIES with DYLD_FORCE_FLAT_NAMESPACE=1 on an ad-hoc signed
// copy of Mudlet.app to bypass Qt 6.11.1 QImage::toCGImage cursor conversion which
// crashes inside CGImageCreate colorSpace checks on official Apple CI runners.
#include <CoreGraphics/CoreGraphics.h>
#include <stdio.h>
#include <stdlib.h>

class QImage {
public:
    void *toCGImage() const;
};

static CGImageRef fallbackImage(void) {
  static CGImageRef cached = NULL;
  if (cached) {
    return CGImageRetain(cached);
  }
  const size_t w = 32;
  const size_t h = 32;
  void *pixels = calloc(w * h, 4);
  CGDataProviderRef prov = CGDataProviderCreateWithData(NULL, pixels, w * h * 4, NULL);
  CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
  CGBitmapInfo info = (CGBitmapInfo)(kCGImageAlphaPremultipliedFirst | kCGImageByteOrder32Little);
  cached = CGImageCreate(w, h, 8, 32, w * 4, cs, info, prov, NULL, false, kCGRenderingIntentDefault);
  if (prov) CGDataProviderRelease(prov);
  if (cs) CGColorSpaceRelease(cs);
  fprintf(stderr, "[image-shim] created fallback CGImage %p\n", (void *)cached);
  fflush(stderr);
  return cached ? CGImageRetain(cached) : NULL;
}

void *QImage::toCGImage() const {
  return (void *)fallbackImage();
}
