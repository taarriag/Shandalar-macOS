// ShandalarScanlines.dylib: optional CRT look for the bundled DOSBox-X.
//
// DOSBox-X compiles its small picture-drawing shader from source text when it opens
// its window. This add-on swaps that text for one that also draws scanlines, a slight
// horizontal softness and a glow. Everything else in DOSBox-X stays as it is.
//
// Environment: SHANDALAR_SCANLINES=light|accurate|smooth|medium|strong (anything else: do nothing).
//
// "accurate" simulates a mainstream 1997 PC monitor. The electron beam paints each
// line as a Gaussian stripe; what shows between lines depends only on how wide the
// beam is compared with the line spacing. Assumed: 15-inch tube, 210 mm of visible
// height, beam 0.36 mm wide at half brightness (0.28 mm dot pitch class). That gives
//   640x480: gaps at 70% of the line's light, 800x600: 91%, 1024x768: no visible gaps.
// The dot mask is left out: at 0.28 mm it is finer than this picture's pixels.
// "smooth" uses the same simulated beam for looks: wide enough sideways to melt the
// blocky pixels together, and flat enough to keep the lines visible at 2x. Their sizes
// are standard deviations in game pixels.
// "light", "medium" and "strong" are looks, with darker gaps than such a monitor had:
//   DARK      brightness left in the middle of a gap (1: no scanlines)
//   GAIN      extra brightness that makes up for the gaps
//   SOFTNESS  how much each pixel blends with its left and right neighbours
//   GLOW      how much light spills over from the surroundings
#import <Metal/Metal.h>
#import <objc/runtime.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static NSString *const kShader = @R"(
using namespace metal;
struct VSOut { float4 pos [[position]]; float2 uv; };
vertex VSOut vs_main(uint vid [[vertex_id]]) {
  float2 pos[4] = {{-1, -1}, {1, -1}, {-1, 1}, {1, 1}};
  VSOut o;
  o.pos = float4(pos[vid], 0, 1);
  o.uv = float2(pos[vid].x * 0.5 + 0.5, 0.5 - pos[vid].y * 0.5);
  return o;
}
fragment float4 ps_main(VSOut in [[stage_in]], texture2d<float> tex [[texture(0)]],
                        sampler smp [[sampler(0)]]) {
  constexpr sampler smooth(filter::linear, address::clamp_to_edge);
  const float2 texel = 1.0 / float2(tex.get_width(), tex.get_height());
  // Screen rows per game row.
  const float rows = texel.y / max(abs(dfdy(in.uv.y)), 1e-6);
#if SIMULATE_BEAM
  {
    float2 at = in.uv / texel;
    // At even whole multiples no screen row is centred on a line, and at 2x the lines
    // would cancel out. Half a screen row of shift puts one on the centre.
    const float whole = round(rows);
    const bool whole_size = abs(rows - whole) < 0.01;
    if (whole_size && fmod(whole, 2.0) < 0.5) at.y += 0.5 / rows;
#if SMOOTH
    // Needs a whole number of screen rows per line, and at least 2. Otherwise the beam is
    // wide enough to leave no lines; full screen gets evenly spaced ones further down.
    const float2 sigma = float2(0.55, whole_size && whole > 1.0 ? 0.33 : 0.5);
#else
    // Beam width in mm, from half brightness to standard deviation, over mm per line.
    const float2 sigma = 0.36 / 2.3548 / (210.0 * texel.y);
#endif
    const float2 cell = floor(at);
    float3 light = 0;
    for (int y = -3; y <= 3; y++) {
      // Light of line y falling on this screen row (averaged over the row's height).
      float line = 0;
      for (int k = -2; k <= 2; k++) {
        const float d = (cell.y + y + 0.5 - at.y + k * 0.2 / rows) / sigma.y;
        line += exp(-0.5 * d * d) / (5.0 * sigma.y * 2.5066);
      }
      float3 across = 0;
      float total = 0;
      for (int x = -3; x <= 3; x++) {
        const float d = (cell.x + x + 0.5 - at.x) / sigma.x;
        const float weight = exp(-0.5 * d * d);
        const float2 uv = (cell + float2(x, y) + 0.5) * texel;
        across += weight * pow(tex.sample(smp, clamp(uv, 0.5 * texel, 1.0 - 0.5 * texel)).rgb, 2.2);
        total += weight;
      }
      light += line * across / total;
    }
    const float ripple = 2.0 * exp(-19.739 * sigma.y * sigma.y);  // brightest point: 1 + ripple
    // Extra brightness makes up for the gaps, which need at least 2 rows per line.
    light *= (rows > 1.5 ? BRIGHTNESS : 1.0) / (1.0 + ripple);
#if SMOOTH
    if (!whole_size && fmod(floor(in.pos.y), max(2.0, whole)) < 1.0) light *= 0.65;
#endif
    return float4(pow(saturate(light), 1.0 / 2.2), 1);
  }
#else
  const float3 sharp = tex.sample(smp, in.uv).rgb;
  const float3 beside = 0.5 * (tex.sample(smooth, in.uv - float2(texel.x * 0.6, 0)).rgb +
                               tex.sample(smooth, in.uv + float2(texel.x * 0.6, 0)).rgb);
  float3 color = mix(sharp, beside, SOFTNESS);
  float3 glow = 0;
  for (int y = -1; y <= 1; y++)
    for (int x = -1; x <= 1; x++)
      glow += tex.sample(smooth, in.uv + float2(x, y) * texel * 2.0).rgb / 9.0;
  color += glow * color * GLOW;

  // One scanline per game row at whole-number sizes. At uneven sizes (full screen)
  // the lines follow whole screen rows instead, so they stay evenly spaced.
  const float period = max(2.0, round(rows));
  const float phase = (fmod(floor(in.pos.y), period) + 0.5) / period;  // 0..1
  const float beam = 0.5 + 0.5 * cos(6.2831853 * (phase - 0.5 / period));
  // Bright spots spread and fill the gaps, as on a real tube.
  const float light = dot(color, float3(0.3, 0.59, 0.11));
  const float dark = mix(DARK, 1.0, 0.35 * saturate(light));
  color *= mix(dark, 1.0, beam) * GAIN;
  return float4(saturate(color), 1);
#endif
}
)";

typedef id<MTLLibrary> (*NewLibrary)(id, SEL, NSString *, MTLCompileOptions *, NSError **);
static NewLibrary original;
static NSString *crt_source;

static id<MTLLibrary> NewLibraryWithCrt(id device, SEL name, NSString *source,
                                        MTLCompileOptions *options, NSError **error) {
  if ([source containsString:@"vs_main"] && [source containsString:@"ps_main"]) {
    NSError *problem = nil;
    id<MTLLibrary> library = original(device, name, crt_source, options, &problem);
    if (library) {
      fprintf(stderr, "Shandalar scanlines: on\n");
      return library;
    }
    fprintf(stderr, "Shandalar scanlines: off, %s\n", problem.localizedDescription.UTF8String);
  }
  return original(device, name, source, options, error);
}

__attribute__((constructor)) static void Start() {
  const char *look = getenv("SHANDALAR_SCANLINES");
  if (!look) return;
  const char *settings;
  if (!strcmp(look, "accurate"))
    settings = "#define SIMULATE_BEAM 1\n#define SMOOTH 0\n#define BRIGHTNESS 1.0\n";
  else if (!strcmp(look, "smooth"))
    settings = "#define SIMULATE_BEAM 1\n#define SMOOTH 1\n#define BRIGHTNESS 1.2\n";
  else if (!strcmp(look, "light"))
    settings = "#define SIMULATE_BEAM 0\n#define DARK 0.86\n#define GAIN 1.04\n"
               "#define SOFTNESS 0.10\n#define GLOW 0.05\n";
  else if (!strcmp(look, "medium"))
    settings = "#define SIMULATE_BEAM 0\n#define DARK 0.68\n#define GAIN 1.10\n"
               "#define SOFTNESS 0.20\n#define GLOW 0.10\n";
  else if (!strcmp(look, "strong"))
    settings = "#define SIMULATE_BEAM 0\n#define DARK 0.35\n#define GAIN 1.25\n"
               "#define SOFTNESS 0.35\n#define GLOW 0.20\n";
  else
    return;
  @autoreleasepool {
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    Method method = class_getInstanceMethod(object_getClass(device),
                                            @selector(newLibraryWithSource:options:error:));
    if (!method) return;
    crt_source = [[NSString alloc]
        initWithFormat:@"#include <metal_stdlib>\n%s%@", settings, kShader];
    original = (NewLibrary)method_setImplementation(method, (IMP)NewLibraryWithCrt);
  }
}
