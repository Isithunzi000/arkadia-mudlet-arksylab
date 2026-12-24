/* Test-harness only (never shipped in the plugin package).
 * Diagnoses and works around Qt 6.11.1 QImage::toCGImage cursor conversion crash on
 * official macOS runners by substituting sRGB when ICC colorspace creation fails and
 * logging colorspace pointers passed into CGImageCreate to stderr. */
#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CoreGraphics.h>
#include <dlfcn.h>
#include <stdbool.h>
#include <stdio.h>

#define DYLD_INTERPOSE(_replacement, _replacee) \
  __attribute__((used)) static const struct { const void *replacement; const void *replacee; } \
  _interpose_##_replacee __attribute__((section("__DATA,__interpose"))) = { \
    (const void *)&_replacement, (const void *)&_replacee }

typedef CGColorSpaceRef (*icc_create_fn)(CFDataRef);
typedef CGColorSpaceRef (*name_create_fn)(CFStringRef);
typedef CGImageRef (*cg_create_fn)(size_t, size_t, size_t, size_t, size_t,
                                   CGColorSpaceRef, CGBitmapInfo, CGDataProviderRef,
                                   const CGFloat *, bool, CGColorRenderingIntent);

static icc_create_fn orig_icc = NULL;
static name_create_fn orig_name = NULL;
static cg_create_fn orig_img = NULL;

static CGColorSpaceRef shim_icc_create(CFDataRef data) {
  if (!orig_icc) orig_icc = (icc_create_fn)dlsym(RTLD_NEXT, "CGColorSpaceCreateWithICCData");
  CFIndex n = data ? CFDataGetLength(data) : -1;
  CGColorSpaceRef cs = (data && n > 0 && orig_icc) ? orig_icc(data) : NULL;
  if (!cs) {
    if (!orig_name) orig_name = (name_create_fn)dlsym(RTLD_NEXT, "CGColorSpaceCreateWithName");
    cs = orig_name ? orig_name(kCGColorSpaceSRGB) : NULL;
    fprintf(stderr, "[colorspace-shim] icc fallback srgb n=%ld -> %p\n", (long)n, (void *)cs);
  } else {
    fprintf(stderr, "[colorspace-shim] icc ok n=%ld -> %p\n", (long)n, (void *)cs);
  }
  fflush(stderr);
  return cs;
}

static CGImageRef shim_cg_create(size_t w, size_t h, size_t bpc, size_t bpp, size_t row,
                                 CGColorSpaceRef space, CGBitmapInfo info, CGDataProviderRef prov,
                                 const CGFloat *decode, bool interp, CGColorRenderingIntent intent) {
  if (!orig_img) orig_img = (cg_create_fn)dlsym(RTLD_NEXT, "CGImageCreate");
  fprintf(stderr, "[colorspace-shim] CGImageCreate w=%zu h=%zu bpc=%zu bpp=%zu space=%p info=%u\n",
          w, h, bpc, bpp, (void *)space, (unsigned)info);
  fflush(stderr);
  return orig_img ? orig_img(w, h, bpc, bpp, row, space, info, prov, decode, interp, intent) : NULL;
}

DYLD_INTERPOSE(shim_icc_create, CGColorSpaceCreateWithICCData);
DYLD_INTERPOSE(shim_cg_create, CGImageCreate);
