/* Test-harness only (never shipped in the plugin package).
 * Loaded via DYLD_INSERT_LIBRARIES with DYLD_FORCE_FLAT_NAMESPACE=1 on ad-hoc signed
 * copy of Mudlet.app to replace ICC-based colorspace creation (which feeds an invalid
 * colorSpace pointer into CGImageCreate on Qt 6.11.1 cursor conversion on CI runners)
 * with the system sRGB singleton. Does not wrap CGImageCreate, so no recursion. */
#include <CoreGraphics/CoreGraphics.h>
#include <stdio.h>

CGColorSpaceRef CGColorSpaceCreateWithICCData(CFTypeRef data) {
  static unsigned long count = 0;
  CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  ++count;
  if ((count & 0x3fUL) == 1UL) {
    CFIndex n = data ? CFDataGetLength((CFDataRef)data) : -1;
    fprintf(stderr, "[colorspace-shim] replaced icc call #%lu n=%ld -> srgb %p\n", count, (long)n, (void *)cs);
    fflush(stderr);
  }
  return cs;
}
