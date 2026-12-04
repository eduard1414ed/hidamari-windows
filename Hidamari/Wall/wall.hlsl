// The prototype's fragment shader (prototype/index.html, const FRAG) in HLSL, one to one with the Mac app's Metal copy
// (Sources/Hidamari/Resources/wall.metal in the Mac app's repository): the same formulas, numbers and order of
// operations, line by line. Nothing is "improved". The app compiles this file when the Direct3D drawing starts (D3DWall.cs).
//
// Differences that are only language:
//   - gl_FragCoord counts rows from the bottom; SV_Position from the top, so fc.y is turned over (as in Metal).
//   - GLSL's mod() is x - y * floor(x / y); HLSL's fmod() truncates, so glsl_mod() is used.
//   - fract is frac, mix is lerp, textureLod(m, uv, lod) is m.SampleLevel(s, uv, lod).
//   - GLSL's mat2(a, b, c, d) is column by column and m * v; HLSL's float2x2(a, b, c, d) is row by row, so m * v is
//     mul(v, m) here (the same numbers), and m * m * v is mul(v, mul(m, m)).
//   - The uniforms come in one block (WallUniforms), ints as floats, and are copied into globals named as in GLSL, so
//     the functions below read like the prototype's.
//   - The frame may be drawn into a part of a larger picture (a DirectComposition surface): its corner is subtracted.
//   - HLSL's ?: works out both sides, so where Metal's ?: picks between costly calls (room(), treeShadow(), snowfall())
//     it is an if here: the same numbers, only the side Metal works out is worked out.
//   - As before, a second loop over the same letter in one function has a name of its own (i2, j2...), as fxc wants.
//     `line` is a word of HLSL, so rainfall()'s line is `streak`; prism()'s far is farW, to be safe; Metal's `in`
//     (a shader's input) is `i`.
//
// Mac update 1.1: the live motion of prototype/live-motion.html (uT, uWind, uWindLeaves; the "wind" block in crown(),
// the phase ph in caustic()), the same lines. With all three at 0 the picture is exactly the still one.
// Mac update 1.3: uMirror (Light from: Right) draws the frame as its mirror image, the same line as in wall.html.
// Mac update 1.4: the four new scenes of the approved sketch design/scenes/scenes.html, one to one, as wall.html has
// them: 4 Prism, 6 Moon Gate, 7 Tree, 8 Glass Blocks (5 left free). The Tree's shadow under the current sun (uTreeMap)
// is drawn before the frame by treeMapVertex/treeMapFragment below, the sketch's initTree3D() shaders. gGlass, a global
// in the sketch, is passed along as an inout parameter of room(). The motion of the window and the blinds
// (design/window-motion): the WALL_MOVING blocks, and rigVertex/rigFragment, ficusVertex/ficusFragment at the end.
//
// What is bound where (Direct3D 11, feature level 10_0: vs_4_0 / ps_4_0). The vertex and the pixel stage have slots
// of their own, so t0 of a vertex shader and t0 of a pixel shader are different things.
//   wallVertex / wallFragment:
//     PS b0  WallUniforms (12 float4, below)
//     PS t0 uM0, t1 uM1, t2 uPlant, t3 uFrost, t4 uTree, t5 uTreeMap
//     PS s0 sRepeat (wrap), s1 sClamp (clamp), s2 sMirror (mirrored repeat)
//   treeMapVertex / treeMapFragment:
//     VS+PS b1  TreeMapUniforms: float2 shift; float2 px; float time; float wind; float which (0 branches, 1 leaves); float unused
//     VS t0 treeGrid (Buffer<float2>, indexed by SV_VertexID: the grid is drawn indexed), t1 treeDepth (Texture2D, Load)
//     PS t0 treeLayers, s0 sLayers (mirrored repeat)
//   rigVertex / rigFragment (only with WALL_MOVING 1):
//     VS t0 rigInst (Buffer<float>, 11 floats per instance); VS+PS b1 RigPlace: float4 place; float2 size; float2 unused
//     PS t0 rigPhoto, t1 rigIds (Texture2D<uint4>, R8G8_UINT, Load), s0 sRig
//   ficusVertex / ficusFragment (only with WALL_MOVING 1):
//     VS t0 ficusShapes (Buffer<float>, 8 floats per instance); PS t0 ficusProfile (Buffer<float>, 257 floats)
//   wallFragment with WALL_NEWYEAR 1 (Mac update 1.5), also:
//     PS b0  WallUniforms with 14 float4 (moonMorning, xmasRect)
//     PS t6 uXmas, t7 uSnow, t8 uFir, t9 uSpots (Texture2D<float4>, 246 × 3, Load), t10 uSpotCells (Texture2D<uint4>, 96 × 30, Load)
//   nySpotsFragment (WALL_NEWYEAR 1, drawn with wallVertex into a 246 × 3 R32G32B32A32_FLOAT picture): PS b0 WallUniforms
//   nySpotCellsFragment (WALL_NEWYEAR 1, into a 96 × 30 R32G32B32A32_UINT picture): PS b0 WallUniforms, t9 uSpots

// Mac update 1.4 (design/window-motion): the window and the blinds while they move are drawn by a shader of their own,
// this file compiled with WALL_MOVING = 1 (the sketch's uMoving; the app prepends "#define WALL_MOVING 1"). Everything
// of it is inside #if WALL_MOVING, so the still shader is, once preprocessed, exactly the code of 1.4 and every still
// picture is exactly that of 1.4.
#ifndef WALL_MOVING
#define WALL_MOVING 0
#endif
// Mac update 1.5: the New Year collection of the approved sketch design/new-year/new-year.html, as wall.metal has it
// (design/new-year/ny_shader.glsl and the replacements in its build.py, one to one): 9 Holiday Tree, 10 Sparkles,
// 11 Snow, 12 Frost. On Windows the four are drawn by a shader of their own, this file compiled with WALL_NEWYEAR = 1
// (the app prepends "#define WALL_NEWYEAR 1"), the way the moving window has WALL_MOVING. Everything of it is inside
// #if WALL_NEWYEAR, so the still shader is, once preprocessed, exactly the code of Windows 1.1 and every old scene's
// picture stays exactly as it was. (The Mac keeps the four in its still library and only Sparkles and Frost in a
// library of their own, WALL_SPOTS; here the old scenes' shader is not even compiled anew.)
//
// Sparkles and Frost are drawn as the Mac's WALL_SPOTS library draws them (the Mac draws them only that way): what is
// the same for every pixel of a frame (Sparkles' 246 spots, Frost's 12 signs and 14 street lamps) is worked out once a
// frame, and so is, for each of 48 × 30 patches of the wall, which of Sparkles' spots can reach it. Metal does that in
// two compute kernels (nySpotsKernel, nySpotCellsKernel); Direct3D 10's pixel shaders have none, so here they are two
// small pictures drawn first (nySpotsFragment, nySpotCellsFragment): the same formulas, one pixel per number.
// Metal's ctz() (shader model 5's firstbitlow) is lowBit() here, the same bit.
#ifndef WALL_NEWYEAR
#define WALL_NEWYEAR 0
#endif

cbuffer WallUniforms : register(b0)
{
    float4 resWallHTex;         // uRes.xy, uWallH, uTex
    float4 srcCornerPhaseCalm;  // uSrc, uCorner, uPhase, uCalm
    float4 depthWT;             // uDepth.xyz, uWT
    float4 plantRectU;          // uPlantRect
    float4 l1Rough;             // uL1.xyz, uRough
    float4 c1FrostBottom;       // uC1.xyz, uFrostBottom
    float4 win1U;               // uWin1
    float4 wallScene;           // uWall.xyz, uScene
    float4 ambLayers;           // uAmb.xyz, uLayers
    float4 weatherMotion;       // uWeather, uT, uWind, uWindLeaves
    float4 mirrorOrigin;        // uMirror, the frame's corner in the target (x, y pixels), unused
    float4 newScenes;           // uPhaseDay, uGlassNight, uRainbow (Mac update 1.4), uSunDeg (Mac update 1.5)
#if WALL_NEWYEAR
    float4 moonMorning;         // uMoon.xyz, uMorning (Mac update 1.5)
    float4 xmasRect;            // uXmasRect (Mac update 1.5)
#endif
};

Texture2D uM0 : register(t0);
Texture2D uM1 : register(t1);
Texture2D uPlant : register(t2);
Texture2D uFrost : register(t3);
Texture2D uTree : register(t4);        // Mac update 1.4: the tree's photo
Texture2D uTreeMap : register(t5);     // Mac update 1.4: the tree's shadow under the current sun (treeMapFragment)
SamplerState sRepeat : register(s0);
SamplerState sClamp : register(s1);
SamplerState sMirror : register(s2);   // the tree's picture repeats mirrored past its edges (MIRRORED_REPEAT)

static float2 uRes; static float uWallH, uTex, uSrc, uCorner, uPhase, uCalm;
static float3 uDepth; static int uLayers, uWeather; static float uWT;
static float4 uPlantRect; static int uScene;
static float3 uL1, uC1; static float4 uWin1; static float3 uWall, uAmb; static float uRough;
static float uFrostBottom;
static float uT, uWind, uWindLeaves;    // live motion: seconds, and wind strength 0..1 (0 = the approved still picture)
static float uPhaseDay, uGlassNight, uRainbow;    // Mac update 1.4
#if WALL_NEWYEAR
Texture2D uXmas : register(t6);                // the Holiday Tree's shadow (white = light), clamped
Texture2D uSnow : register(t7);                // the snow's grain from Ed's photo, repeated without mirroring (wrap)
Texture2D uFir : register(t8);                 // the fir branch seen from above, clamped
Texture2D<float4> uSpots : register(t9);       // Sparkles' spots, Frost's signs and lamps, this frame (nySpotsFragment)
Texture2D<uint4> uSpotCells : register(t10);   // which of Sparkles' spots reach each patch (nySpotCellsFragment)
static float uSunDeg; static float3 uMoon; static float uMorning; static float4 uXmasRect;   // Mac update 1.5
#endif

static const float SUN_R = 0.00465;    // angular radius of the sun disc
#define N 24

float4 wallVertex(uint vid : SV_VertexID) : SV_Position
{
    // the prototype's one big triangle: (-1,-1), (3,-1), (-1,3)
    const float2 a[3] = { float2(-1.0, -1.0), float2(3.0, -1.0), float2(-1.0, 3.0) };
    return float4(a[vid], 0.0, 1.0);
}

float glsl_mod(float x, float y) { return x - y * floor(x / y); }

float ign(float2 p){ return frac(52.9829189 * frac(dot(p, float2(0.06711056, 0.00583715)))); }
float hash(float2 p){ p = frac(p * float2(123.34, 456.21)); p += dot(p, p + 45.32); return frac(p.x * p.y); }
float vnoise(float2 p){ float2 i = floor(p), f = frac(p); f = f*f*(3.0-2.0*f);
  return lerp(lerp(hash(i), hash(i+float2(1,0)), f.x), lerp(hash(i+float2(0,1)), hash(i+float2(1,1)), f.x), f.y); }
float2 disc(int i, float rot){ float r = sqrt((float(i) + 0.5) / float(N)), a = float(i) * 2.39996323 + rot; return r * float2(cos(a), sin(a)); }

// Блики. Each gap in the crown throws an image of the sun: an ellipse stretched along the light.
float crown(Texture2D m, float2 p, float3 s, float dist, float drift, float tile, float seed, float rot){
  float z = max(s.z, 0.42), l = length(s.xy);
  float2 ax = l > 1e-4 ? s.xy / l : float2(0.0, 1.0);
  float2 q = p + drift * s.xy / z;
  q += 0.22 * float2(cos(uPhase + seed * 2.1), sin(uPhase * 2.0 + seed * 1.3));
  q += 0.045 * float2(sin(q.y * 2.6 + uPhase * 3.0 + seed) + 0.5 * sin(q.x * 6.1 - uPhase * 5.0),
                      cos(q.x * 2.2 - uPhase * 2.0 + seed) + 0.5 * cos(q.y * 5.3 + uPhase * 4.0));
  // wind: the crown sways as a whole, slowly and in gusts, and its leaves flutter fast and small, so the gaps open and close.
  // A gust crosses the wall rather than hitting all of it at once; every branch has its own phase.
  if (uWindLeaves > 0.0){
    float tt = uT - dot(p, float2(0.22, 0.06));
    float gust = 0.3 + 0.7 * vnoise(float2(tt * 0.12 + seed * 7.0, seed * 3.1)); gust *= gust;
    float br = vnoise(q * 0.8 + seed * 5.0) * 6.2832;
    float wd = max(uWindLeaves, 0.06 + 0.5 * uWindLeaves);       // leaves never stand quite still: light air still stirs a crown
    float A = wd * (0.35 + 0.65 * gust), f = 0.6 + 8.0 * wd;
    q += A * 0.055 * float2(sin(tt * f + br), 0.45 * sin(tt * f * 0.77 + br * 1.3));
    float fl = tt * (1.2 + 15.0 * wd);           // leaves flutter faster in stronger wind
    q += A * 0.040 * (float2(vnoise(q * 11.0 + float2(fl, seed * 9.0)), vnoise(q * 11.0 + float2(seed * 4.0, fl * 0.87))) - 0.5);
  }
  float R = SUN_R * uSrc * dist, a = R / (z * z), b = R / z;
  float texel = uTex / tile;
  float lod = log2(max(max(sqrt(3.14159 * a * b / float(N)) * texel, uWallH / uRes.y * texel), 1.0));
  float sum = 0.0;
  for (int i = 0; i < N; i++){ float2 e = disc(i, rot);
    sum += m.SampleLevel(sRepeat, (q + ax * (a * e.x) + float2(-ax.y, ax.x) * (b * e.y)) / tile + seed * 0.37, lod).r; }
  return sum / float(N);
}
float dapples(float2 p, float3 s, float rot){
  return crown(uM1, p, s, 7.0, 0.14, 3.70, 3.0, rot) * crown(uM0, p, s, 6.0, 0.11, 2.60, 2.0, rot + 2.1);
}

// One water drop on the glass, seen as its shadow.
float drop(float2 d, float r, float seed){
  if (r < 1e-4) return 1.0;
  float ang = atan2(d.y, d.x);
  float rr = r * (1.0 + 0.16 * sin(ang * 3.0 + seed * 6.3) + 0.09 * sin(ang * 5.0 + seed * 11.0));
  float dist = length(d * float2(1.0, d.y > 0.0 ? 1.25 : 0.85));
  float body = 1.0 - smoothstep(0.75 * rr, rr, dist);
  float rim = smoothstep(0.45 * rr, 0.9 * rr, dist) * body;
  float spark = 1.0 - smoothstep(0.0, 0.30 * r, length(d - float2(0.12 * r, -0.30 * r)));
  return (1.0 - 0.55 * body - 0.35 * rim) + 1.3 * spark * body;
}
// Rain on the glass: a mist of tiny drops, a few large ones that grow and then run down, and the trails they leave.
float rainGlass(float2 w, float4 win){
  float T = 1.0;
  float2 g = w / 0.013, id = floor(g);                                             // mist
  for (int j = -1; j <= 1; j++) for (int i = -1; i <= 1; i++){
    float2 c = id + float2(float(i), float(j));
    if (hash(c + 1.9) < 0.35) continue;
    float2 d = w - (c + 0.15 + 0.7 * float2(hash(c), hash(c + 17.3))) * 0.013;
    float r = 0.0016 + 0.0036 * hash(c + 4.2) * hash(c + 8.4);
    T *= 1.0 - 0.70 * (1.0 - smoothstep(0.4 * r, r, length(d)));
  }
  g = w / 0.052; id = floor(g);                                                  // large drops
  for (int j2 = -1; j2 <= 1; j2++) for (int i2 = -1; i2 <= 1; i2++){
    float2 c = id + float2(float(i2), float(j2));
    if (hash(c + 5.1) < 0.42) continue;
    float a = hash(c), b = hash(c + 17.3), life = frac(hash(c + 9.7) + uWT * (0.6 + 0.8 * a));
    float r = 0.016 * (0.40 + 0.60 * b * b) * smoothstep(0.0, 0.25, life) * (1.0 - smoothstep(0.88, 1.0, life));
    T *= drop(w - (c + 0.2 + 0.6 * float2(a, b)) * 0.052, r, a + b);
  }
  float col = floor(w.x / 0.070);                                                // one possible trail per column of glass
  if (hash(float2(col, 3.3)) > 0.40){
    float a = hash(float2(col, 1.0)), life = frac(hash(float2(col, 7.7)) + uWT * 0.45);
    float x0 = (col + 0.25 + 0.5 * a) * 0.070 + 0.0045 * sin(w.y * 31.0 + a * 6.3) + 0.0025 * sin(w.y * 83.0 + a * 17.0);
    float top = lerp(-0.20, win.w, hash(float2(col, 4.4))), tip = top - 0.60 * life;
    float fade = 1.0 - smoothstep(0.82, 1.0, life), on = step(tip, w.y) * step(w.y, top) * fade;
    float wd = 0.0052 * (0.55 + 0.9 * vnoise(float2(col * 3.1, w.y * 45.0))) * (0.5 + 0.5 * smoothstep(top, top - 0.10, w.y));
    float dx = abs(w.x - x0);
    T = T * (1.0 - 0.72 * on * (1.0 - smoothstep(0.5 * wd, wd, dx))) + 0.45 * on * (1.0 - smoothstep(0.0, 0.35 * wd, dx));
    float seg = floor(w.y / 0.034), by = (seg + 0.5) * 0.034;                    // beads left behind along the trail
    if (hash(float2(col, seg)) > 0.55 && by > tip && by < top)
      T *= lerp(1.0, drop(float2(w.x - x0, w.y - by), 0.006 + 0.005 * hash(float2(seg, col)), a + seg), fade);
    T *= lerp(1.0, drop(float2(w.x - x0, w.y - tip), 0.015, a), fade);            // the drop at the head of the trail
  }
  return clamp(T, 0.0, 1.8);
}
#if WALL_MOVING
// ---------- Update 1.4: rain in motion (design/window-motion.html, one to one; only in the moving library) ----------
// Rain falling outside the window, seen as faint, fast streaks of shadow crossing the patch of light (as in Ed's video,
// where the rain is seen falling behind the glass). Two depths; the wind slants them (Ed: «не ровно вниз, там же ветер»).
float rainfall(float2 w){
  float T = 1.0;
  // the wind slants the rain: about 8 degrees in calm air, 15 at 4 m/s, 27 at 10 m/s, 38 at 15 m/s; gusts sway it a little
  float k0 = (0.10 + 2.5 * uWind) * (1.0 + 0.30 * (vnoise(float2(uT * 0.35, 5.0)) - 0.5) * 2.0);
  for (int k = 0; k < 2; k++){
    float fk = float(k), cw = 0.018 + 0.014 * fk, ch = 0.22 + 0.10 * fk;
    float sp = 2.6 - 0.8 * fk, kk = k0 * (1.0 - 0.15 * fk);              // further rain looks a little steeper
    // along a drop's path x + kk*y stays the same, so the streaks lie along the slant and move along it
    float2 q = float2(w.x + kk * w.y, w.y + sp * uT) + float2(19.0 * fk, 7.0 * fk);
    float2 id = floor(q / float2(cw, ch));
    for (int j = -1; j <= 1; j++){
      float2 c = id + float2(0.0, float(j));
      if (hash(c + 4.7 * fk) < 0.55) continue;
      float2 ctr = (c + float2(0.2 + 0.6 * hash(c + 1.1), 0.5)) * float2(cw, ch);
      float2 d = q - ctr;
      float across = abs(d.x) / sqrt(1.0 + kk * kk);                      // true distance from the slanted streak
      float len = (0.05 + 0.04 * hash(c + 2.3)) * (1.0 - 0.3 * fk);
      float streak = (1.0 - smoothstep(0.0005, 0.0018 + 0.001 * fk, across)) * (1.0 - smoothstep(0.6 * len, len, abs(d.y)));
      T *= 1.0 - (0.16 - 0.06 * fk) * streak;
    }
  }
  return T;
}
// Rain on the glass while there is motion, after Ed's video of rain on a window (25 November). The drops on the glass
// are the approved still picture and they stay put: they never grow or pop. Now and then one drop lets go and runs
// down very fast (the whole pane in well under a second) along a wavy line, sweeping away every drop on its way. Its
// wet trail dries over some seconds, a few beads last longer; the swept channel is slowly sown again by new small
// raindrops landing on it, one by one.
static const float RCOL = 0.045;                                        // width of the glass strip one runner keeps to
// One run in strip col: k = 0 the latest run, 1 the one before. Returns (when it set off, where from, speed, seed);
// speed 0 = no run this time.
float4 runOf(float col, float k, float4 win){
  float P = 7.0 + 9.0 * hash(float2(col, 2.2)), off = P * hash(float2(col, 5.5));     // runs are frequent; three runs back are kept,
                                                                                  // so a run's traces may last 3 x 7 = 21 s
  float ev = floor((uT + off) / P) - k;
  float2 e = float2(col, ev);
  float go = step(0.25, hash(e + 0.7));
  float t0 = ev * P - off + 0.7 * P * hash(e + 4.1);
  float top = lerp(win.y + 0.45 * (win.w - win.y), win.w + 0.03, hash(e + 2.9));
  return float4(t0, top, go * (0.9 + 0.8 * hash(e + 6.6)), hash(e + 1.3) + ev);
}
float runX(float col, float seed, float y){                       // the runner's wavy line, kept inside its strip
  return (col + 0.5) * RCOL + 0.011 * (hash(float2(seed, 8.1)) - 0.5)
       + 0.010 * (vnoise(float2(y * 26.0, seed * 7.0)) - 0.5) + 0.0025 * sin(y * 83.0 + seed * 6.3);
}
// How long ago (seconds) a runner swept the glass at point c (a drop of size r there); a large number if never.
float sweptAgo(float2 c, float r, float4 win){
  float col = floor(c.x / RCOL), ago = 1e5;
  for (int k = 0; k < 3; k++){
    float4 R = runOf(col, float(k), win);
    if (R.z <= 0.0 || c.y > R.y) continue;
    float since = uT - (R.x + (R.y - c.y) / R.z);
    if (since > 0.0 && abs(c.x - runX(col, R.w, c.y)) < 0.0065 + r) ago = min(ago, since);
  }
  return ago;
}
float rainLive(float2 w, float4 win){
  float T = 1.0;
  float2 g = w / 0.013, id = floor(g);                                             // mist (as in the still picture)
  // for speed (Ed's option 1): a mist drop sits 0.15–0.85 of its cell and reaches 5.2 mm (0.4 cell) at most, so a
  // neighbouring cell can reach w only from the nearest quarter of w's own cell; the others multiply T by exactly 1
  float2 fm = g - id;
  for (int j = -1; j <= 1; j++) for (int i = -1; i <= 1; i++){
    float2 c = id + float2(float(i), float(j));
    if (hash(c + 1.9) < 0.35) continue;
    float2 pc = (c + 0.15 + 0.7 * float2(hash(c), hash(c + 17.3))) * 0.013;
    float r = 0.0016 + 0.0036 * hash(c + 4.2) * hash(c + 8.4);
    // the app's only change to the sketch, for speed (Ed's option 1, 25 November 2026): a drop that does not reach w
    // multiplies T by exactly 1, so it is skipped before the costly look for runners; the picture is the same
    if (length(w - pc) >= r) continue;
    if (sweptAgo(pc, r, win) < 1.5 + 12.0 * hash(c + 2.2)) continue;            // swept away; a new raindrop lands here later
    T *= 1.0 - 0.70 * (1.0 - smoothstep(0.4 * r, r, length(w - pc)));
  }
  g = w / 0.052; id = floor(g);                                                  // large drops (as in the still picture)
  // for speed, as above: a large drop sits 0.2–0.8 of its cell and its shadow reaches 1.5 × 16 mm = 24 mm (0.46 cell)
  float2 fl = g - id;
  for (int j2 = -1; j2 <= 1; j2++) for (int i2 = -1; i2 <= 1; i2++){
    float2 c = id + float2(float(i2), float(j2));
    if (hash(c + 5.1) < 0.42) continue;
    float a = hash(c), b = hash(c + 17.3), life = frac(hash(c + 9.7) + uWT * (0.6 + 0.8 * a));
    float r = 0.016 * (0.40 + 0.60 * b * b) * smoothstep(0.0, 0.25, life) * (1.0 - smoothstep(0.88, 1.0, life));
    float2 pc = (c + 0.2 + 0.6 * float2(a, b)) * 0.052;
    // for speed, as above: past 1.5 r a drop's shadow is exactly 1 (its outline reaches 1.25 r, squeezed to 0.85
    // across; its glint 0.63 r), so lerp(1, 1, back) is 1 whatever the runners did
    if (r < 1e-4 || length(w - pc) > 1.5 * r) continue;
    float back = smoothstep(9.0, 18.0, sweptAgo(pc, 0.6 * r, win));              // a runner took it along; slowly it gathers again
    T *= lerp(1.0, drop(w - pc, r, a + b), back);
  }
  float col = floor(w.x / 0.070);                                                // old trails (as in the still picture)
  if (hash(float2(col, 3.3)) > 0.40){
    float a = hash(float2(col, 1.0)), life = frac(hash(float2(col, 7.7)) + uWT * 0.45);
    float x0 = (col + 0.25 + 0.5 * a) * 0.070 + 0.0045 * sin(w.y * 31.0 + a * 6.3) + 0.0025 * sin(w.y * 83.0 + a * 17.0);
    float top = lerp(-0.20, win.w, hash(float2(col, 4.4))), tip = top - 0.60 * life;
    float fade = 1.0 - smoothstep(0.82, 1.0, life), on = step(tip, w.y) * step(w.y, top) * fade;
    float wd = 0.0052 * (0.55 + 0.9 * vnoise(float2(col * 3.1, w.y * 45.0))) * (0.5 + 0.5 * smoothstep(top, top - 0.10, w.y));
    float dx = abs(w.x - x0);
    T = T * (1.0 - 0.72 * on * (1.0 - smoothstep(0.5 * wd, wd, dx))) + 0.45 * on * (1.0 - smoothstep(0.0, 0.35 * wd, dx));
    float seg = floor(w.y / 0.034), by = (seg + 0.5) * 0.034;
    if (hash(float2(col, seg)) > 0.55 && by > tip && by < top)
      T *= lerp(1.0, drop(float2(w.x - x0, w.y - by), 0.006 + 0.005 * hash(float2(seg, col)), a + seg), fade);
    T *= lerp(1.0, drop(float2(w.x - x0, w.y - tip), 0.015, a), fade);
  }
  // runners: the clean channel is already there (the drops in it were skipped above); draw the thin wet line that dries,
  // and the running drop itself
  float rc = floor(w.x / RCOL);
  for (int k = 0; k < 3; k++){
    float4 R = runOf(rc, float(k), win);
    if (R.z <= 0.0) continue;
    float tip = R.y - R.z * (uT - R.x);
    if (uT < R.x || w.y > R.y) continue;
    float since = uT - (R.x + (R.y - w.y) / R.z);
    float dx = abs(w.x - runX(rc, R.w, w.y));
    if (since > 0.0){
      // the trail left behind looks like the approved still trails (seen as a shadow on the wall, finer detail is lost in
      // the sun's blur); it dries: thinner and paler over some seconds, leaving a few beads that dry last
      float wet = exp(-since / 6.0) * (1.0 - smoothstep(10.0, 18.0, since));
      float wd = 0.0052 * (0.55 + 0.9 * vnoise(float2(rc * 3.1 + R.w, w.y * 45.0))) * (0.35 + 0.65 * wet);
      T = T * (1.0 - 0.72 * wet * (1.0 - smoothstep(0.5 * wd, wd, dx))) + 0.45 * wet * (1.0 - smoothstep(0.0, 0.35 * wd, dx));
      float seg = floor(w.y / 0.034), by = (seg + 0.5) * 0.034;
      if (hash(float2(rc + R.w, seg)) > 0.55 && by < R.y && by > tip){
        float bsn = max(uT - (R.x + (R.y - by) / R.z), 0.0), bs = exp(-bsn / 6.0) * (1.0 - smoothstep(11.0, 19.0, bsn));
        T *= lerp(1.0, drop(float2(w.x - runX(rc, R.w, by), w.y - by), 0.005 + 0.004 * hash(float2(seg, rc)), R.w + seg), bs);
      }
    }
    if (tip > win.y - 0.03){                                                       // the running drop, a little drawn out
      float2 dh = float2(w.x - runX(rc, R.w, tip), (w.y - tip) * 0.6);
      T *= drop(dh, 0.014, R.w);
    }
  }
  return clamp(T, 0.0, 1.8);
}
#endif
// Frost: a thin lumpy layer of snow on the crossbar (the frost on the glass itself is the uFrost picture).
float snowGlass(float2 w, float4 win, float barX, float barY){
  float T = 1.0;
  if (w.y > barY){
    float up = abs(w.x - barX) - 0.024, side = min(w.x - win.x, win.z - w.x);
    float lump = 0.010 + 0.016 * vnoise(float2(w.x * 21.0, 2.0)) + 0.010 * vnoise(float2(w.x * 55.0, 9.0))
               + 0.014 * exp(-max(up, 0.0) / 0.025) + 0.012 * exp(-side / 0.025);
    float top = barY + 0.020 + lump;
    T *= smoothstep(top - 0.009, top + 0.004, w.y);
  }
  return T;
}

#if WALL_MOVING
// Update 1.4 (design/window-motion.html, snowfall(), one to one): snow falling outside the window, seen as tiny shadows
// of flakes drifting down through the patch of light (a couple of millimetres across, as Ed asked): three depths of
// flakes, the nearer ones larger, sharper and quicker; the wind pushes them sideways and they waver as they fall. Only
// while there is motion (the moving pipeline): a still picture keeps the approved frost without flakes. w is a point in
// the window's plane (metres); returns how much light gets past the flakes.
float snowfall(float2 w){
  float T = 1.0;
  // the wind comes in gusts: how far it has carried the snow so far (always onwards, never back)
  // in light air the flakes also swing more lazily (tw runs slower than real time)
  float tw = uT * (0.5 + 2.5 * uWind);
  float carried = (0.012 + 0.12 * uWind) * (uT + 6.0 * vnoise(float2(uT * 0.15, 3.0)) + 2.0 * vnoise(float2(uT * 0.47, 8.0)));
  for (int k = 0; k < 3; k++){
    float fk = float(k), cell = 0.020 + 0.012 * fk;               // further flakes: a looser grid, slower, softer
    // in light air snow drifts down slowly; stronger wind drives it faster (up to about as fast as before at 15 m/s)
    float fall = (0.035 - 0.007 * fk) * (1.0 + 8.0 * uWind);
    float2 q = w + float2(-carried * (1.0 - 0.25 * fk), 0.0) + float2(37.0 * fk, 11.0 * fk);
    float col0 = floor(q.x / cell);
    for (int i = -2; i <= 2; i++){
      // every column of flakes falls at its own speed, so no two neighbours keep step
      float col = col0 + float(i), sp = fall * (0.65 + 0.7 * hash(float2(col, 5.3 + fk)));
      // the app's only change to the sketch, for speed (Ed's option 1, 25 November 2026): a flake of this column is
      // never further than 1.02 cells left or 2.02 cells right of the column (sway 1.05, tumble 0.17 cells) and
      // reaches at most 4 mm around it: outside that it multiplies T by exactly 1, so the column is skipped
      if (q.x < (col - 1.05) * cell - 0.004 || q.x > (col + 2.05) * cell + 0.004) continue;
      float hc = hash(float2(col, 2.7 + fk));
      // and drifts from side to side on its own, slowly and widely: flakes flutter down, they don't drop straight
      float sway = cell * (0.75 * sin(tw * (1.2 + 1.6 * hc) + 6.3 * hash(float2(col, 8.8))) + 0.30 * sin(tw * (2.9 + 1.3 * hc) + 3.0 * hc));   // with the flake's own swing, stays within two columns
      float qy = q.y + sp * uT + cell * hash(float2(col, 1.1 + fk)) * 7.0;
      float row0 = floor(qy / cell);
      for (int j = -1; j <= 1; j++){
        float2 c = float2(col, row0 + float(j));
        if (hash(c + 3.3 * fk) < 0.50) continue;
        float b = hash(c + 9.2 + fk);
        // for speed, as above: the flake's height wanders 0.12 cells around (row + 0.2 + 0.6 b) cells
        if (abs(qy - (c.y + 0.2 + 0.6 * b) * cell) > 0.13 * cell + 0.004) continue;
        float a = hash(c + 1.7), h3 = hash(c + 6.1);
        float2 ctr = (c + 0.2 + 0.6 * float2(a, b)) * cell;
        // each flake tumbles on its own: two side-to-side swings at unrelated speeds, and it lags and hurries a little
        float f1 = 0.7 + 1.1 * h3, f2 = 1.9 + 1.7 * a;
        ctr.x += sway + cell * (0.12 * sin(tw * f1 * 2.0 + 6.3 * b) + 0.05 * sin(tw * f2 * 2.0 + 6.3 * h3));
        ctr.y += cell * 0.12 * sin(tw * (0.5 + 0.6 * b) + 6.3 * a);
        float r = (0.0015 - 0.0003 * fk) * (0.7 + 0.6 * hash(c + 4.4)), soft = r * (0.9 + 0.5 * fk);
        float dsk = 1.0 - smoothstep(r - soft * 0.5, r + soft, length(float2(q.x, qy) - ctr));
        T *= 1.0 - (0.55 - 0.15 * fk) * dsk;
      }
    }
  }
  return T;
}
#endif

// Круглое окно: the opening itself, and the lattice set in it: thin rim, three uprights right of centre, three crossbars above the middle.
float roundOpen(float2 w, float4 win){ float2 c = 0.5 * (win.xy + win.zw); return step(length(w - c), 0.5 * (win.w - win.y)); }
float lattice(float2 w, float4 win){
  float2 c = 0.5 * (win.xy + win.zw); float2 q = (w - c) / (0.5 * (win.w - win.y));
  float open = step(length(q), 0.95);
  for (int i = 0; i < 3; i++){
    float fi = float(i);
    open *= step(0.032, abs(q.x - (0.13 + 0.165 * fi)));
    open *= step(0.032, abs(q.y - (0.18 + 0.205 * fi)));
  }
  return open;
}
// Растение / Жалюзи. What the window lets through at a point of its plane (metres).
float windowMask(float2 w, float4 win){
  if (w.x < win.x || w.x > win.z || w.y < win.y || w.y > win.w) return 0.0;
  if (uScene == 8){                                           // glass blocks: the blocks and the mortar between them; the
    float2 g = (w - win.xy) / 0.19, id = floor(g), f = frac(g);   // light inside each block is in glassCaustic()
    float mortar = smoothstep(0.035, 0.055, f.x) * smoothstep(0.965, 0.945, f.x) * smoothstep(0.035, 0.055, f.y) * smoothstep(0.965, 0.945, f.y);
    float edge = 1.0 - 0.30 * smoothstep(0.32, 0.47, max(abs(f.x - 0.5), abs(f.y - 0.5)));   // thick rims bend light away
    return mortar * edge;
  }
  if (uScene == 2)                                             // thin slats, two cords, one upright of the frame
    return step(0.28, frac((w.y - win.y) / 0.030))
         * step(0.0035, abs(w.x - lerp(win.x, win.z, 0.20))) * step(0.0035, abs(w.x - lerp(win.x, win.z, 0.80)))
         * step(0.016, abs(w.x - lerp(win.x, win.z, 0.40)));
  float barX = lerp(win.x, win.z, 0.34), barY = lerp(win.y, win.w, 0.74);
  float frame = step(0.024, abs(w.x - barX)) * step(0.020, abs(w.y - barY));
  if (uWeather == 1) frame *= rainGlass(w, win);
  if (uWeather == 2) frame *= snowGlass(w, win, barX, barY);
  return frame;
}
#if WALL_MOVING
// Update 1.4: windowMask() while the window moves (only the window and the blinds come here): the same, without the
// still rain on the glass, which room() then adds more cheaply (rainLive). A copy, so the still code stays as it was.
float windowMaskMoving(float2 w, float4 win){
  if (w.x < win.x || w.x > win.z || w.y < win.y || w.y > win.w) return 0.0;
  if (uScene == 8){                                           // glass blocks: the blocks and the mortar between them; the
    float2 g = (w - win.xy) / 0.19, id = floor(g), f = frac(g);   // light inside each block is in glassCaustic()
    float mortar = smoothstep(0.035, 0.055, f.x) * smoothstep(0.965, 0.945, f.x) * smoothstep(0.035, 0.055, f.y) * smoothstep(0.965, 0.945, f.y);
    float edge = 1.0 - 0.30 * smoothstep(0.32, 0.47, max(abs(f.x - 0.5), abs(f.y - 0.5)));   // thick rims bend light away
    return mortar * edge;
  }
  if (uScene == 2)                                             // thin slats, two cords, one upright of the frame
    return step(0.28, frac((w.y - win.y) / 0.030))
         * step(0.0035, abs(w.x - lerp(win.x, win.z, 0.20))) * step(0.0035, abs(w.x - lerp(win.x, win.z, 0.80)))
         * step(0.016, abs(w.x - lerp(win.x, win.z, 0.40)));
  float barX = lerp(win.x, win.z, 0.34), barY = lerp(win.y, win.w, 0.74);
  float frame = step(0.024, abs(w.x - barX)) * step(0.020, abs(w.y - barY));
  if (uWeather == 2) frame *= snowGlass(w, win, barX, barY);
  return frame;
}
#endif
#if WALL_NEWYEAR
// Mac update 1.5, Holiday Tree: the sketch's windowMask() for uScene 9, a gap between two curtains, full height,
// soft-edged. A function of its own with a loop of its own in room(), as in wall.metal.
float curtainMask(float2 w, float4 win){
  float gap = smoothstep(win.x - 0.05, win.x + 0.05, w.x) * smoothstep(win.z + 0.05, win.z - 0.05, w.x);
  float folds = 0.035 + 0.035 * (0.5 + 0.5 * sin(w.x * 60.0 + 1.3 * sin(w.x * 13.0)));   // the curtains let a little through
  return max(gap, folds);
}
#endif
float3 hue(float h){ return clamp(abs(frac(h + float3(0.0, 2.0/3.0, 1.0/3.0)) * 6.0 - 3.0) - 1.0, 0.0, 1.0); }
// Glass blocks, after Ed's references: every block is a thick block of fluted glass. The flutes are straight little
// lenses, each focusing the sun into a fine bright line with a thin dark seam beside it. The glass inside is not even
// (pressed glass), so the light along each line comes in lumps, and each block smears the light into its own soft
// horizontal bands. The blocks are coloured: four families of glass mix across the wall (warm, pale, green, dark),
// cold at night (uGlassNight). See the sketch for the whole story.
float3 glassTint(float2 w, float4 win){
  float2 g = (w - win.xy) / 0.19, id = floor(g);
  float2 sh = 0.6 * (float2(hash(id + 21.7), hash(id + 8.9)) - 0.5);          // each block shifts the colour a little
  float2 q = float2((w.x - win.x) / 0.42, (w.y - win.y) / 0.16) + sh;         // smeared sideways inside the block
  float t = clamp((0.62 * vnoise(q) + 0.38 * vnoise(q * float2(2.1, 2.7) + 7.3) - 0.2) / 0.62, 0.0, 1.0);
  // which family of glass: four soft weights from big patches across the wall
  float2 r = (w - win.xy) / float2(0.36, 0.26) + 0.35 * sh;
  float4 fw = float4(vnoise(r + 1.3), vnoise(r + 9.1), vnoise(r + 17.7), vnoise(r + 27.3));
  fw = pow(fw, (float4)5.0) * float4(1.0, 0.8, 1.0, 0.9);
  fw /= fw.x + fw.y + fw.z + fw.w + 1e-4;
  // day glass (linear light)
  float3 warm  = t < 0.5 ? lerp(float3(1.00, 0.72, 0.26), float3(1.00, 0.40, 0.08), t * 2.0) : lerp(float3(1.00, 0.40, 0.08), float3(0.78, 0.25, 0.10), t * 2.0 - 1.0);
  float3 pale  = t < 0.5 ? lerp(float3(1.00, 0.95, 0.84), float3(1.00, 0.82, 0.60), t * 2.0) : lerp(float3(1.00, 0.82, 0.60), float3(0.58, 0.50, 0.42), t * 2.0 - 1.0);
  float3 green = t < 0.5 ? lerp(float3(0.78, 0.80, 0.34), float3(0.50, 0.58, 0.20), t * 2.0) : lerp(float3(0.50, 0.58, 0.20), float3(0.16, 0.42, 0.26), t * 2.0 - 1.0);
  float3 dark  = t < 0.5 ? lerp(float3(0.62, 0.30, 0.12), float3(0.40, 0.17, 0.08), t * 2.0) : lerp(float3(0.40, 0.17, 0.08), float3(0.42, 0.10, 0.10), t * 2.0 - 1.0);
  // the same glass at night: cold
  float3 nwarm  = t < 0.5 ? lerp(float3(0.62, 0.80, 1.00), float3(0.38, 0.55, 1.00), t * 2.0) : lerp(float3(0.38, 0.55, 1.00), float3(0.42, 0.40, 0.95), t * 2.0 - 1.0);
  float3 npale  = t < 0.5 ? lerp(float3(0.90, 0.95, 1.00), float3(0.75, 0.84, 0.98), t * 2.0) : lerp(float3(0.75, 0.84, 0.98), float3(0.48, 0.52, 0.62), t * 2.0 - 1.0);
  float3 ngreen = t < 0.5 ? lerp(float3(0.45, 0.88, 0.85), float3(0.22, 0.68, 0.72), t * 2.0) : lerp(float3(0.22, 0.68, 0.72), float3(0.12, 0.42, 0.55), t * 2.0 - 1.0);
  float3 ndark  = t < 0.5 ? lerp(float3(0.42, 0.30, 0.72), float3(0.28, 0.20, 0.58), t * 2.0) : lerp(float3(0.28, 0.20, 0.58), float3(0.14, 0.14, 0.42), t * 2.0 - 1.0);
  float3 cd = fw.x * warm + fw.y * pale + fw.z * green + fw.w * dark;
  float3 cn = fw.x * nwarm + fw.y * npale + fw.z * ngreen + fw.w * ndark;
  float3 c = lerp(cd, cn, uGlassNight);
  float l = dot(c, float3(0.2126, 0.7152, 0.0722));
  return clamp(lerp((float3)l, c, 1.3), 0.0, 1.2);                // a little richer than the photo: light on a pale wall washes colour out
}
float glassCaustic(float2 w, float3 s, float4 win){
  float2 g = (w - win.xy) / 0.19, id = floor(g), f = frac(g);
  float h1 = hash(id), h2 = hash(id + 3.7), h3 = hash(id + 7.1), h4 = hash(id + 11.3);
  float side = clamp(s.z / max(-s.x, 0.25), -2.0, 2.0), up = clamp(s.y / max(-s.x, 0.25), -2.0, 2.0);
  // the flutes: about 1 cm apart, straight, each block at its own offset; they creep sideways with the sun
  float ph = (w.x + 0.0003 * sin(w.y * 41.0 + 6.3 * h1) + 0.004 * side * (0.7 + 0.6 * h2)) / 0.0105 + 3.0 * h1;
  float rib = floor(ph), c = 0.5 + 0.5 * cos(6.2832 * ph);
  float seam = smoothstep(0.80, 1.0, frac(ph + 0.5)) * smoothstep(1.0, 0.90, frac(ph + 0.5));   // thin dark seam
  float lines = 0.45 + 1.15 * pow(c, 6.0) - 0.15 * seam;       // the glass also glows between the lines
  // lumps along each line (uneven glass), drifting with the sun's height
  float along = 0.65 + 0.70 * vnoise(float2(rib * 1.7 + 13.0 * h3, w.y / 0.018 + 3.0 * up));
  // soft horizontal bands, stretched across the block, different in every block, drifting with the sun
  float2 q = float2(f.x / 0.55 + 2.0 * side * (0.5 + h2), f.y / 0.11 + 1.5 * up * (0.5 + h1)) + 17.0 * float2(h3, h4);
  float n = 0.65 * vnoise(q) + 0.35 * vnoise(q * float2(1.9, 2.3) + 5.0);
  float bands = 0.20 + 1.75 * smoothstep(0.15, 0.85, n);
  float v = lines * along * bands * (0.85 + 0.30 * h4);
  return 2.0 * tanh(v / 2.0);                                   // the brightest lines stay below white, never clip
}
// Where the ray from a wall point towards the light crosses the window's side wall: (across, up, distance).
float3 hitWin(float2 p, float3 d, float D, float extra){
  float t = (D + extra) / max(-d.x, 1e-3);
  return float3(t * d.z, p.y + t * d.y, t);
}
// For a point on our wall, look back towards the light: first through the window in the side wall,
// then at the plant standing outside it.
float3 room(float2 p, float3 s, float4 win, float rot, inout float3 gGlass){
  float3 a = normalize(cross(s, float3(0.0, 1.0, 0.0))), b = cross(s, a);
  float D = p.x - uCorner, t0 = D / max(-s.x, 1e-3), px = 1.2 * uWallH / uRes.y;
  float Rw = max(SUN_R * uSrc * (uScene == 2 ? 0.55 : uScene == 8 ? 0.9 : uScene == 6 ? 1.7 : uWeather > 0 ? 0.55 : 1.4), px / max(t0, 1e-3));
  float sw = 0.0;
  // Moon Gate has a loop of its own, and the old scenes keep their own way of writing the sums (the sketch writes
  // them through hitWin()): so the old scenes round exactly as before update 1.4
  if (uScene == 6)
  for (int i6 = 0; i6 < N; i6++){ float2 e = disc(i6, rot);   // the opening's edge is soft; lattice and vase sit nearer, a little sharper
    float3 d = normalize(s + (a * e.x + b * e.y) * Rw);
    float3 d2 = normalize(s + (a * e.x + b * e.y) * Rw * 0.5);
    sw += roundOpen(hitWin(p, d, D, 0.0).xy, win) * lattice(hitWin(p, d2, D, 0.0).xy, win); }
  // update 1.4 (design/window-motion.html): in motion every third point of the sun's disc is enough (8 of 24): the frame
  // is redrawn 30 times a second, and the texture blur is raised to match, so the soft edges stay soft. Only in the
  // moving library; the still one compiles exactly the code of 1.4.
  else
#if WALL_MOVING
  {
  for (int i3 = 0; i3 < N; i3 += 3){ float2 e = disc(i3, rot);
    float3 d = normalize(s + (a * e.x + b * e.y) * Rw);
    float t = D / max(-d.x, 1e-3);
    sw += windowMaskMoving(float2(t * d.z, p.y + t * d.y), win); }
  sw *= float(N) / float(N / 3);
  // for speed (Ed's option 1, 25 November 2026): where no light comes through the window (sw = 0) the frame is 0
  // whatever the rain, the snow or the plant do, so they are worked out only inside the patch of light
  if (uWeather == 1 && sw > 0.0){
    // in motion the drops on the glass are worked out at 2 points of the sun's disc instead of all 24 (the still
    // picture keeps all 24; the pixel-by-pixel turn of the disc softens them the same)
    float rn = 0.0;
    for (int i4 = 0; i4 < 2; i4++){ float2 e = disc(8 + i4 * 10, rot);
      float3 d = normalize(s + (a * e.x + b * e.y) * Rw);
      float t = D / max(-d.x, 1e-3);
      rn += rainLive(float2(t * d.z, p.y + t * d.y), win); }
    sw *= rn * 0.5;
    sw *= rainfall(float2(t0 * s.z, p.y + t0 * s.y));        // and the rain itself falling outside
  }
  }
#else
#if WALL_NEWYEAR
  if (uScene == 9)                                               // Mac update 1.5, Holiday Tree: the gap in the curtains
  for (int i9 = 0; i9 < N; i9++){ float2 e = disc(i9, rot);
    float3 d = normalize(s + (a * e.x + b * e.y) * Rw);
    float t = D / max(-d.x, 1e-3);
    sw += curtainMask(float2(t * d.z, p.y + t * d.y), win); }
  else
#endif
  for (int i = 0; i < N; i++){ float2 e = disc(i, rot);
    float3 d = normalize(s + (a * e.x + b * e.y) * Rw);
    float t = D / max(-d.x, 1e-3);
    sw += windowMask(float2(t * d.z, p.y + t * d.y), win); }
#endif
  if (uScene == 8){ float2 wc = hitWin(p, s, D, 0.0).xy;
    sw *= glassCaustic(wc, s, win);                            // the fine lines from the central ray: sharp
    gGlass = glassTint(wc, win); }
  float plant = 1.0;
  for (int L = 0; L < 3; L++){
    if (L >= uLayers) break;
    float Dp = D + uDepth[L], Rp = SUN_R * uSrc * (uScene == 6 ? 0.85 : uScene == 2 ? 0.7 + 0.5 * float(L) : 0.6 + 0.55 * float(L));
    float2 sh = (uDepth[L] - uDepth.x) * float2(1.19, 0.30);
    float4 rc = uPlantRect + float4(sh, sh);
    float lod = log2(max(Dp / max(-s.x, 1e-3) * Rp * uTex / (rc.z - rc.x) / sqrt(float(N)) * 1.6, 1.0));
    if (uScene == 6) lod = max(lod - 1.0, 0.0);                  // the sun's disc already softens it; don't blur the mask twice
    float sp = 0.0;
#if WALL_MOVING
    if (sw <= 0.0) break;                                          // no light here: the plant changes nothing (see above)
    {
    float ns = float(N / 3);
    lod = log2(max(Dp / max(-s.x, 1e-3) * Rp * uTex / (rc.z - rc.x) / sqrt(ns) * 1.6, 1.0));
    for (int i5 = 0; i5 < N; i5 += 3){ float2 e = disc(i5, rot + 1.7 * float(L + 1));
      float3 d = normalize(s + (a * e.x + b * e.y) * Rp);
      float t = Dp / max(-d.x, 1e-3);
      float2 n = (float2(t * d.z, p.y + t * d.y) - rc.xy) / (rc.zw - rc.xy);
      float3 tx = uPlant.SampleLevel(sClamp, float2(n.x, 1.0 - n.y), lod).rgb;
      sp += (n.x < 0.0 || n.x > 1.0 || n.y < 0.0 || n.y > 1.0) ? 1.0 : (L == 0 ? tx.r : L == 1 ? tx.g : tx.b); }
    sp *= float(N) / ns;                                         // so the line below divides as the still picture does
    }
#else
    for (int i2 = 0; i2 < N; i2++){ float2 e = disc(i2, rot + 1.7 * float(L + 1));
      float3 d = normalize(s + (a * e.x + b * e.y) * Rp);
      float t = Dp / max(-d.x, 1e-3);
      float2 n = (float2(t * d.z, p.y + t * d.y) - rc.xy) / (rc.zw - rc.xy);
      float3 tx = uPlant.SampleLevel(sClamp, float2(n.x, 1.0 - n.y), lod).rgb;
      sp += (n.x < 0.0 || n.x > 1.0 || n.y < 0.0 || n.y > 1.0) ? 1.0 : (L == 0 ? tx.r : L == 1 ? tx.g : tx.b); }
#endif
    float lo = uScene == 6 ? 0.02 : uScene == 2 ? (L == 0 ? 0.16 : L == 1 ? 0.45 : 0.66) : (L == 0 ? 0.12 : L == 1 ? 0.36 : 0.58);
    plant *= lerp(lo, 1.0, sp / float(N));
  }
  float clear = 1.0;
  if (uWeather == 2){
    float2 wf = float2(t0 * s.z, p.y + t0 * s.y);
    float2 nf = float2((wf.x - win.x) / (win.z - win.x), (win.w - wf.y) / (win.w - uFrostBottom));
    uint fw, fh; uFrost.GetDimensions(fw, fh);
    float tpm = float(fw) / (win.z - win.x);
    if (nf.x >= 0.0 && nf.x <= 1.0 && nf.y >= 0.0 && nf.y <= 1.0)
      clear = uFrost.SampleLevel(sClamp, nf, log2(max(t0 * Rw * tpm * 0.2, 1.0))).r;
  }
#if WALL_MOVING
  float flakes = 1.0;                                            // Metal: uWeather == 2 && sw > 0.0 ? snowfall(...) : 1.0
  if (uWeather == 2 && sw > 0.0) flakes = snowfall(float2(t0 * s.z, p.y + t0 * s.y));   // lost where frost scatters the light
  float v = sw / float(N) * (clear * plant * flakes + (1.0 - clear) * 0.24);
#else
  float v = sw / float(N) * (clear * plant + (1.0 - clear) * 0.24);
#endif
  float2 w0 = float2(t0 * s.z, p.y + t0 * s.y), n0 = (w0 - win.xy) / (win.zw - win.xy) - 0.5;
  float2 out2 = max(max(win.xy - w0, w0 - win.zw), 0.0);
  return float3(v * (1.0 - 0.30 * clamp(dot(n0, n0) * 2.0, 0.0, 1.0)), exp(-dot(out2, out2) / 0.16), 0.0);
}

// Большое дерево (update 1.4). The tree is a real object in front of the wall; its shadow under the current sun is in
// uTreeMap (drawn by treeMapVertex/treeMapFragment). Here it is softened: each patch of light is an image of the sun,
// long along the beam and soft when the sun is low. The edge of a house's shadow on the left crosses the wall over the
// day; the shaded strip on the left edge is the shadow of something else.
// as v but never past ±L: unchanged up to ±a, then bends smoothly towards the limit
float softLimit(float v, float a, float L){ float m = abs(v); return m <= a ? v : sign(v) * (a + (L - a) * tanh((m - a) / (L - a))); }
float treeShadow(float2 p, float3 s, float rot){
  float z = max(s.z, 0.30);
  float Ws = 0.5 * uWallH * uRes.x / uRes.y;
  float k = 2.0 * Ws / 865.0;                                                 // metres per pixel of the photo
  float2 lo = float2(-Ws - 20.0 * k, -435.0 * k), sz = float2(970.0, 900.0) * k;  // photo x 20..885 across the screen
  float low = 1.0 - smoothstep(0.0, 0.6, s.y);                              // 1 when the sun is near the horizon
  float2 along = normalize(s.xy + float2(1e-4, 0.0)), across = float2(-along.y, along.x);
  float R0 = SUN_R * uSrc * 0.3 / z;
  float Ra = 0.002 + 0.008 * low, Rc = 0.0015 + 0.0015 * low;
  // the shadow picture's pixels per photo height: 1800 as in the sketch (a test of a half-size picture gives 900)
  float lod0 = log2(max(R0 * 900.0 / sz.y, 1.0)), lod1 = log2(max(Rc * 1800.0 / sz.y, 1.0));
  float3 a = normalize(cross(s, float3(0.0, 1.0, 0.0))), b = cross(s, a);
  float st = 0.0, tr = 0.0;
  // from the photo's own coordinates to the picture with its 240 px margin (970 x 900 inside 1450 x 1380)
  float2 mg = float2(240.0, 240.0), tot = float2(1450.0, 1380.0);
  for (int i = 0; i < N; i++){ float2 e = disc(i, rot), ab = a.xy * e.x + b.xy * e.y;
    float2 n0 = (p + ab * R0 - lo) / sz, n1 = (p + across * (e.x * Rc) + along * (e.y * Ra) - lo) / sz;
    float2 t0 = (float2(n0.x, 1.0 - n0.y) * float2(970.0, 900.0) + mg) / tot, t1 = (float2(n1.x, 1.0 - n1.y) * float2(970.0, 900.0) + mg) / tot;
    st += uTree.SampleLevel(sMirror, t0, lod0).b;
    tr += uTreeMap.SampleLevel(sClamp, t1, lod1).r; }
  // a house off to the left: the edge of its shadow crosses the wall against the sun, evenly with the light's way
  float xl = (-0.13 + 0.53 * uPhaseDay) * Ws, edge = 0.04 + 0.05 * low;
  float band = smoothstep(xl - edge, xl + edge, p.x);
  return (st / float(N)) * (tr / float(N)) * band;
}
// Призма. Sunlight through cut glass lands on the wall as blades of light, each from one face of the glass, placed by
// real refraction through a 60° prism; near the angle where a face stops letting light out, its colours spread into
// a rainbow. See the sketch for the whole story.
float prismBend(float i, float n){                      // how far a ray is bent by a 60° prism; -1 when it cannot get out
  float A = 1.0472, r1 = asin(clamp(sin(i) / n, -1.0, 1.0)), s2 = n * sin(A - r1);
  return abs(s2) >= 1.0 ? -1.0 : i + asin(s2) - A;
}
float3 prism(float2 p, float3 s){
  float z = max(s.z, 0.35), tilt = clamp(s.x / z, -1.6, 1.6), low = 1.0 - smoothstep(0.12, 0.85, s.y);
  float W2 = 0.5 * uWallH * uRes.x / uRes.y;
  float g = 0.55 * tilt + 0.70 * s.y;                    // how the sun stands to the glass: changes through the day
  float3 sum = (float3)0.0;
  for (int k = 0; k < 11; k++){
    float fk = float(k), r1 = frac(fk * 0.618 + 0.13), r2 = frac(fk * 0.37 + 0.41), r3 = frac(fk * 0.71 + 0.07), r4 = frac(fk * 0.43 + 0.29);
    // this face's angle to the sun, and what the prism does with it
    float inc = 0.66 + (r3 - 0.35) * 0.95 + 0.42 * g * (r4 < 0.5 ? 1.0 : -0.8) + 0.16 * sin(uPhase * 3.0 + fk * 2.2);
    float dv = prismBend(inc, 1.515);
    if (dv < 0.0) continue;                              // this face lets no light out now
    float dvBlue = prismBend(inc, 1.535);
    float spread = dvBlue < 0.0 ? 3.0 : clamp((dvBlue - dv) / 0.02, 0.0, 3.0);   // how strongly the colours come apart
    float edgeOn = smoothstep(0.0, 0.10, prismBend(inc + 0.10, 1.535) < 0.0 ? 1.4 - inc : 1.0);
    float m = dv - 0.65;                                 // past or before the least bend: moves the blade, flips its curve
    bool across = k == 3 || k == 8;
    float th = (across ? 0.35 + 0.30 * r2 : 1.45 + 0.42 * sin(fk * 2.3 + 0.4)) + 0.9 * m * (r1 < 0.5 ? 1.0 : -1.0) + 0.28 * g * (r2 < 0.5 ? 1.0 : -1.0);
    float2 d = float2(cos(th), sin(th)), n = float2(-d.y, d.x);
    float2 dirO = normalize(float2(cos(fk * 2.4), sin(fk * 1.7)));
    float2 drift = normalize(float2(cos(fk * 1.3 + 0.7), 0.35 * sin(fk * 2.9)));
    float2 O = float2((r1 - 0.5) * 1.7 * W2, (r4 - 0.5) * 0.55 * uWallH) + dirO * m * 1.1 + drift * g * (0.30 + 0.35 * r2) * (r3 < 0.5 ? 1.0 : -1.0);   // every blade also slides with the sun, at its own speed
    float2 q = p - O;
    float along = dot(q, d);
    float L = (0.22 + 0.30 * r2) * (1.0 + 0.5 * low);
    float a = along / L;
    if (abs(a) > 1.0) continue;
    float curv = (0.05 + 0.22 * r3) * clamp(m * 4.0 + (r2 - 0.5), -1.0, 1.0);
    float side = r4 < 0.5 ? 1.0 : -1.0;
    float uu = side * (dot(q, n) - curv * along * along);
    float focus = 0.25 + 1.3 * abs(sin(3.2 * (inc - 0.5 - r1)));        // pinches into a sliver and opens again
    float grow = r3 < 0.5 ? (a + 1.0) * 0.5 : (1.0 - a) * 0.5;
    float W = (0.020 + 0.20 * r2 * r2 * r2) * focus * (1.0 + 0.6 * low) * pow(grow, 0.6) * pow(max(1.0 - a * a, 0.0), 0.35) + 0.001;
    float soft = 0.0020 + 0.0030 * low;
    float edge = smoothstep(-soft, soft, uu);
    float farW = 1.0 - smoothstep(0.35 * W, W, uu);          // Metal: far (an old reserved word of C compilers)
    float spike = exp(-max(uu, 0.0) / max(0.18 * W, 0.002));
    float tips = smoothstep(1.0, 0.55, abs(a));
    float bright = (0.45 + 0.9 * r1) * lerp(1.5, 0.7, smoothstep(0.05, 0.45, r2)) / sqrt(focus);   // a pinched blade is brighter
    float3 blade = (float3)(edge * farW * (0.45 + 0.85 * spike) * bright * tips);
    blade += 0.30 * bright * tips * exp(-abs(uu - 0.3 * W) / (0.08 + 0.8 * W));
    // the rainbow: outside the razor edge the light comes apart, red farthest, violet nearest.
    float bowAmt = (k == 1 ? 0.6 : 0.0) + smoothstep(1.6, 2.8, spread);
    if (bowAmt > 0.0){
      float rw = (0.014 + 0.020 * low) * (0.6 + 0.8 * spread);
      float t = -uu / rw;
      float env = smoothstep(-0.05, 0.12, t) * (1.0 - smoothstep(0.85, 1.05, t));
      float3 spec = hue(0.80 * clamp(1.0 - t, 0.0, 1.0));
      blade += min(bowAmt, 1.2) * uRainbow * tips * env * lerp((float3)1.0, spec, 0.85) * 1.05;
    }
    float on = edgeOn * smoothstep(-0.65, 0.35, sin(uPhase * 2.0 + fk * 1.9 + tilt * 1.4));
    float stroke = vnoise(float2(along * 14.0 + fk * 3.0, dot(q, n) * 140.0)) * vnoise(float2(along * 5.0 - fk, dot(q, n) * 55.0) + 7.0);
    sum += blade * on * (0.55 + 0.9 * stroke);
  }
  return sum;
}

float bumps(float2 p, float2x2 tw){ return vnoise(p * 75.0) * 0.30 + vnoise(mul(p, tw) * 170.0) * 0.35 + vnoise(mul(p, mul(tw, tw)) * 360.0) * 0.35; }

// Вода. Sunlight bent by a rippled water surface.
float caustic(float2 p, float3 s, float reach){
  float z = max(s.z, 0.42), l = length(s.xy);
  float2 ax = l > 1e-4 ? s.xy / l : float2(0.0, 1.0);
  float2 q = p + 0.12 * s.xy / z;
  q -= ax * dot(q, ax) * (1.0 - z) * 0.6;
  float ph = uPhase + uT * (0.05 + 2.25 * uWind);                 // live motion: the water keeps moving, faster in wind
  q += 0.07 * float2(sin(q.y * 3.1 + 1.0) + 0.5 * sin(q.x * 5.3 + ph), cos(q.x * 2.7 + 2.0) + 0.5 * cos(q.y * 4.7 - ph));
  float a = 0.0, b = 0.0, c = 0.0;
  for (int i = 0; i < 7; i++){
    float fi = float(i), ang = fi * 2.39996 + 0.6, f = 9.0 * pow(1.30, fi);
    float2 k = float2(cos(ang), sin(ang));
    float w = 0.62 / (1.0 + 0.28 * fi) * sin(f * dot(k, q) + fi * 1.7 + ph * (1.0 + glsl_mod(fi, 3.0)));
    a += w * k.x * k.x; b += w * k.x * k.y; c += w * k.y * k.y;
  }
  float det = (1.0 - reach * a) * (1.0 - reach * c) - reach * reach * b * b;
  return 1.0 / sqrt(det * det + 0.03 + uCalm);
}

#if WALL_NEWYEAR
// ================= Mac update 1.5: the New Year collection (wall.metal, design/new-year/ny_shader.glsl) =================
// GLSL's pow(x, 2.0) is written x * x, as in wall.metal: the same number, and defined for a negative x too.
float sq(float x){ return x * x; }
float gnoise(float2 p){
  float2 i = floor(p), f = frac(p), u = f*f*f*(f*(f*6.0-15.0)+10.0);
  float2 a = float2(hash(i), hash(i + 7.7)) * 2.0 - 1.0, b = float2(hash(i+float2(1,0)), hash(i+float2(1,0)+7.7)) * 2.0 - 1.0;
  float2 c = float2(hash(i+float2(0,1)), hash(i+float2(0,1)+7.7)) * 2.0 - 1.0, d = float2(hash(i+float2(1,1)), hash(i+float2(1,1)+7.7)) * 2.0 - 1.0;
  return lerp(lerp(dot(a, f), dot(b, f - float2(1,0)), u.x), lerp(dot(c, f - float2(0,1)), dot(d, f - float2(1,1)), u.x), u.y);
}
float h1(float n){ return frac(sin(n * 12.9898) * 43758.5453); }
// Windows 1.2: h1() is the sine of a large number times a large number, so the graphics card's last bits decide it, and
// the Mac's (Metal, fast maths) differ from Direct3D's: Sparkles' spots and Frost's signs would land elsewhere than on
// the Mac. These spots read the Mac's own numbers instead (komorebi/tools/windows-1-2-random.swift), the same on every
// graphics card. h1() itself stays for nothing else; the old scenes never use it.
// Made by komorebi/tools/windows-1-2-random.swift on Apple M2 (Metal, fast maths, as the Mac app): h1() of
// wall.metal for Sparkles' spots and Frost's signs and roofs, as the Mac's graphics card works it out. Do not edit.
static const float4 nyRandomSpots[246] = {
  float4(0.27734375, 0.5859375, 0.44921875, 0.981933594),
  float4(0.673828125, 0.8046875, 0.20703125, 0.5625),
  float4(0.4296875, 0.474609375, 0.724609375, 0.9375),
  float4(0.1640625, 0.828125, 0.277099609, 0.41015625),
  float4(0.2578125, 0.170898438, 0.873046875, 0.65625),
  float4(0.9453125, 0.279296875, 0.0546875, 0.9296875),
  float4(0.21875, 0.41796875, 0.9453125, 0.076171875),
  float4(0.763916016, 0.765625, 0.54296875, 0.02709198),
  float4(0.296875, 0.609375, 0.91796875, 0.4921875),
  float4(0.1640625, 0.24609375, 0.333984375, 0.2109375),
  float4(0.73828125, 0.439453125, 0.9296875, 0.84375),
  float4(0.01953125, 0.0206298828, 0.0107421875, 0.64453125),
  float4(0.125, 0.201171875, 0.091796875, 0.48828125),
  float4(0.18359375, 0.140625, 0.49609375, 0.904296875),
  float4(0.292480469, 0.02734375, 0.1796875, 0.07421875),
  float4(0.888671875, 0.9609375, 0.2734375, 0.6875),
  float4(0.728515625, 0.13671875, 0.017578125, 0.580078125),
  float4(0.35546875, 0.802734375, 0.995117188, 0.4765625),
  float4(0.3125, 0.889160156, 0.509033203, 0.50390625),
  float4(0.9453125, 0.78515625, 0.43359375, 0.98046875),
  float4(0.6875, 0.3984375, 0.4453125, 0.375),
  float4(0.893554688, 0.09375, 0.19140625, 0.749023438),
  float4(0.247070312, 0.48828125, 0.1015625, 0.0532226562),
  float4(0.611328125, 0.296875, 0.734375, 0.267578125),
  float4(0.3125, 0.296875, 0.6015625, 0.9375),
  float4(0.47265625, 0.24609375, 0.208984375, 0.390625),
  float4(0.39453125, 0.848632812, 0.202148438, 0.73046875),
  float4(0.9296875, 0.078125, 0.474609375, 0.60546875),
  float4(0.216796875, 0.15234375, 0.5859375, 0.888671875),
  float4(0.936767578, 0.2890625, 0.51171875, 0.157714844),
  float4(0.241210938, 0.29296875, 0.4921875, 0.076171875),
  float4(0.3515625, 0.67578125, 0.32421875, 0.115234375),
  float4(0.7265625, 0.7109375, 0.0205078125, 0.1875),
  float4(0.67578125, 0.896240234, 0.0361328125, 0.34765625),
  float4(0.48046875, 0.951171875, 0.982421875, 0.078125),
  float4(0.5, 0.83984375, 0.23828125, 0.068359375),
  float4(0.491210938, 0.2734375, 0.5703125, 0.259765625),
  float4(0.564453125, 0.484375, 0.234375, 0.787109375),
  float4(0.23046875, 0.00390625, 0.21484375, 0.0078125),
  float4(0.16796875, 0.1484375, 0.556640625, 0.4375),
  float4(0.91015625, 0.854492188, 0.140380859, 0.21484375),
  float4(0.52734375, 0.763671875, 0.826171875, 0.7265625),
  float4(0.44140625, 0.107421875, 0.201171875, 0.41796875),
  float4(0.328125, 0.15625, 0.75, 0.65234375),
  float4(0.843353271, 0.81640625, 0.16796875, 0.850097656),
  float4(0.08203125, 0.16015625, 0.984375, 0.774414062),
  float4(0.6484375, 0.28125, 0.296875, 0.81640625),
  float4(0.40625, 0.05859375, 0.9453125, 0.0703125),
  float4(0.42578125, 0.202026367, 0.899414062, 0.39453125),
  float4(0.8125, 0.3984375, 0.640625, 0.3828125),
  float4(0.755859375, 0.3359375, 0.58203125, 0.6171875),
  float4(0.118164062, 0.65625, 0.09765625, 0.801757812),
  float4(0.495117188, 0.4765625, 0.99609375, 0.080078125),
  float4(0.9375, 0.01171875, 0.587890625, 0.74609375),
  float4(0.4296875, 0.69921875, 0.068359375, 0.43359375),
  float4(0.453125, 0.567871094, 0.0523681641, 0.07421875),
  float4(0.76171875, 0.444335938, 0.748046875, 0.80078125),
  float4(0.587890625, 0.056640625, 0.234375, 0.54296875),
  float4(0.397460938, 0.76953125, 0.72265625, 0.990234375),
  float4(0.212402344, 0.72265625, 0.4921875, 0.216064453),
  float4(0.453125, 0.49609375, 0.91015625, 0.69921875),
  float4(0.18359375, 0.064453125, 0.1953125, 0.6953125),
  float4(0.58984375, 0.561523438, 0.192382812, 0.00390625),
  float4(0.7265625, 0.315917969, 0.740234375, 0.265625),
  float4(0.4609375, 0.39453125, 0.03125, 0.1875),
  float4(0.591796875, 0.61328125, 0.62890625, 0.853515625),
  float4(0.433105469, 0.36328125, 0.2578125, 0.837890625),
  float4(0.662109375, 0.52734375, 0.53515625, 0.359375),
  float4(0.552734375, 0.26171875, 0.65234375, 0.03125),
  float4(0.015625, 0.966796875, 0.5703125, 0.25),
  float4(0.4140625, 0.105957031, 0.955322266, 0.796875),
  float4(0.62109375, 0.584960938, 0.1796875, 0.94921875),
  float4(0.4609375, 0.095703125, 0.58203125, 0.8515625),
  float4(0.670898438, 0.8046875, 0.140625, 0.263671875),
  float4(0.172363281, 0.19140625, 0.91796875, 0.345214844),
  float4(0.845703125, 0.40625, 0.2734375, 0.119140625),
  float4(0.19921875, 0.416015625, 0.9921875, 0.91796875),
  float4(0.75390625, 0.181640625, 0.405273438, 0.76171875),
  float4(0.65234375, 0.923339844, 0.11328125, 0.5625),
  float4(0.69140625, 0.443359375, 0.224609375, 0.1328125),
  float4(0.69140625, 0.83203125, 0.015625, 0.517578125),
  float4(0.0361328125, 0.53125, 0.07421875, 0.401123047),
  float4(0.459960938, 0.625, 0.0859375, 0.299804688),
  float4(0.5234375, 0.453125, 0.701171875, 0.8671875),
  float4(0.97265625, 0.4140625, 0.110351562, 0.5390625),
  float4(0.0703125, 0.207763672, 0.954101562, 0.93359375),
  float4(0.74609375, 0.4765625, 0.73046875, 0.3828125),
  float4(0.486328125, 0.7890625, 0.5546875, 0.27734375),
  float4(0.98046875, 0.11328125, 0.53125, 0.3671875),
  float4(0.693359375, 0.453125, 0.828125, 0.352539062),
  float4(0.185546875, 0.63671875, 0.87109375, 0.22265625),
  float4(0.0546875, 0.064453125, 0.37109375, 0.2734375),
  float4(0.0625, 0.702148438, 0.379394531, 0.87109375),
  float4(0.21875, 0.997070312, 0.19921875, 0.8125),
  float4(0.91796875, 0.5546875, 0.83984375, 0.34765625),
  float4(0.2265625, 0.875, 0.52734375, 0.3359375),
  float4(0.852478027, 0.484375, 0.63671875, 0.610900879),
  float4(0.99609375, 0.9375, 0.08984375, 0.171875),
  float4(0.5390625, 0.04296875, 0.7578125, 0.365234375),
  float4(0.5078125, 0.287109375, 0.427734375, 0.11328125),
  float4(0.9765625, 0.748779297, 0.424804688, 0.484375),
  float4(0.8984375, 0.173828125, 0.8359375, 0.828125),
  float4(0.869140625, 0.07421875, 0.25390625, 0.67578125),
  float4(0.881835938, 0.7421875, 0.36328125, 0.076171875),
  float4(0.143554688, 0.7890625, 0.7109375, 0.440429688),
  float4(0.88671875, 0.8203125, 0.361328125, 0.3203125),
  float4(0.64453125, 0.134765625, 0.24609375, 0.07421875),
  float4(0.625, 0.489257812, 0.999633789, 0.828125),
  float4(0.36328125, 0.872070312, 0.6484375, 0.46875),
  float4(0.197265625, 0.21875, 0.63671875, 0.79296875),
  float4(0.797851562, 0.8671875, 0.0859375, 0.203125),
  float4(0.791992188, 0.375, 0.44921875, 0.655273438),
  float4(0.03125, 0.53125, 0.1171875, 0.923828125),
  float4(0.95703125, 0.205078125, 0.220703125, 0.46875),
  float4(0.90625, 0.229492188, 0.00244140625, 0.421875),
  float4(0.6171875, 0.465332031, 0.170898438, 0.6953125),
  float4(0.0234375, 0.376953125, 0.185546875, 0.03515625),
  float4(0.091796875, 0.19921875, 0.22265625, 0.91796875),
  float4(0.719238281, 0.6796875, 0.0390625, 0.896484375),
  float4(0.021484375, 0.45703125, 0.890625, 0.966796875),
  float4(0.91796875, 0.7734375, 0.66015625, 0.4375),
  float4(0.40625, 0.169921875, 0.03515625, 0.3828125),
  float4(0.48828125, 0.127929688, 0.176757812, 0.4609375),
  float4(0.9140625, 0.888671875, 0.33203125, 0.89453125),
  float4(0.302734375, 0.505859375, 0.6796875, 0.87890625),
  float4(0.427734375, 0.05078125, 0.6875, 0.240234375),
  float4(0.601074219, 0.87890625, 0.50390625, 0.442382812),
  float4(0.91796875, 0.3984375, 0.69140625, 0.126953125),
  float4(0.41796875, 0.818359375, 0.763671875, 0.19140625),
  float4(0.171875, 0.39453125, 0.123779297, 0.33203125),
  float4(0.7109375, 0.625488281, 0.0224609375, 0.5859375),
  float4(0.2578125, 0.3671875, 0.4609375, 0.55859375),
  float4(0.263671875, 0.67578125, 0.44140625, 0.380859375),
  float4(0.491699219, 0.22265625, 0.90625, 0.0939941406),
  float4(0.9296875, 0.28125, 0.21875, 0.502929688),
  float4(0.859375, 0.49609375, 0.048828125, 0.8359375),
  float4(0.2734375, 0.212890625, 0.0400390625, 0.0234375),
  float4(0.20703125, 0.696258545, 0.779785156, 0.2734375),
  float4(0.58203125, 0.908203125, 0.73046875, 0.34765625),
  float4(0.6484375, 0.091796875, 0.3671875, 0.681640625),
  float4(0.372070312, 0.859375, 0.4453125, 0.579101562),
  float4(0.426757812, 0.76171875, 0.85546875, 0.831054688),
  float4(0.54296875, 0.375, 0.685546875, 0.919921875),
  float4(0.78125, 0.3984375, 0.359375, 0.8046875),
  float4(0.27734375, 0.990234375, 0.952972412, 0.7890625),
  float4(0.8203125, 0.822265625, 0.78515625, 0.265625),
  float4(0.96875, 0.955078125, 0.4453125, 0.15625),
  float4(0.044921875, 0.2421875, 0.46875, 0.955078125),
  float4(0.702392578, 0.7890625, 0.265625, 0.814666748),
  float4(0.001953125, 0.375, 0.671875, 0.294921875),
  float4(0.94140625, 0.251953125, 0.146484375, 0.39453125),
  float4(0.35546875, 0.845703125, 0.633300781, 0.69140625),
  float4(0.31640625, 0.296875, 0.577148438, 0.70703125),
  float4(0.9453125, 0.009765625, 0.568359375, 0.95703125),
  float4(0.26171875, 0.31640625, 0.3125, 0.921875),
  float4(0.132324219, 0.5859375, 0.5078125, 0.633789062),
  float4(0.75, 0.12109375, 0.8359375, 0.563476562),
  float4(0.2734375, 0.171875, 0.248046875, 0.947265625),
  float4(0.125, 0.060546875, 0.512695312, 0.80078125),
  float4(0.6171875, 0.586425781, 0.586669922, 0.81640625),
  float4(0.52734375, 0.684570312, 0.595703125, 0.921875),
  float4(0.810546875, 0.416015625, 0.578125, 0.861328125),
  float4(0.671875, 0.84375, 0.74609375, 0.0908203125),
  float4(0.263671875, 0.74609375, 0.36328125, 0.151367188),
  float4(0.595703125, 0.3125, 0.09375, 0.01171875),
  float4(0.08203125, 0.576171875, 0.16015625, 0.6640625),
  float4(0.10546875, 0.24609375, 0.418457031, 0.9765625),
  float4(0.53515625, 0.0224609375, 0.165039062, 0.16796875),
  float4(0.375, 0.654296875, 0.033203125, 0.671875),
  float4(0.72265625, 0.21875, 0.328125, 0.88671875),
  float4(0.430175781, 0.44140625, 0.10546875, 0.0361328125),
  float4(0.013671875, 0.99609375, 0.28515625, 0.206054688),
  float4(0.90625, 0.29296875, 0.791015625, 0.30859375),
  float4(0.67578125, 0.47265625, 0.352539062, 0.86328125),
  float4(0.78125, 0.930664062, 0.122558594, 0.47265625),
  float4(0.65625, 0.434570312, 0.98046875, 0.83203125),
  float4(0.74609375, 0.4453125, 0.02734375, 0.982421875),
  float4(0.0400390625, 0.5703125, 0.625, 0.85546875),
  float4(0.309570312, 0.53125, 0.390625, 0.208007812),
  float4(0.533203125, 0.74609375, 0.12109375, 0.412109375),
  float4(0.953125, 0.328125, 0.8359375, 0.921875),
  float4(0.50390625, 0.264648438, 0.165283203, 0.375),
  float4(0.28515625, 0.0234375, 0.90625, 0.98046875),
  float4(0.044921875, 0.740234375, 0.724609375, 0.26953125),
  float4(0.099609375, 0.5859375, 0.37109375, 0.408203125),
  float4(0.112182617, 0.5390625, 0.5, 0.577026367),
  float4(0.39453125, 0.359375, 0.36328125, 0.08203125),
  float4(0.60546875, 0.033203125, 0.083984375, 0.509765625),
  float4(0.8125, 0.77734375, 0.673828125, 0.81640625),
  float4(0.38671875, 0.883911133, 0.725585938, 0.890625),
  float4(0.1484375, 0.333984375, 0.912109375, 0.390625),
  float4(0.11328125, 0.1171875, 0.69921875, 0.181640625),
  float4(0.759277344, 0.66796875, 0.37890625, 0.999023438),
  float4(0.087890625, 0.61328125, 0.46484375, 0.1640625),
  float4(0.138671875, 0.4921875, 0.169921875, 0.55078125),
  float4(0, 0.748046875, 0.392578125, 0.203125),
  float4(0.46875, 0.46484375, 0.745727539, 0.30859375),
  float4(0.7265625, 0.56640625, 0.876953125, 0.41796875),
  float4(0.888671875, 0.666015625, 0.6015625, 0.28515625),
  float4(0.915039062, 0.9921875, 0.53125, 0.7734375),
  float4(0.0837402344, 0.95703125, 0.01953125, 0.755004883),
  float4(0.720703125, 0.09375, 0.69921875, 0.69921875),
  float4(0.875, 0.439453125, 0.265625, 0.40234375),
  float4(0.0234375, 0.5625, 0.00439453125, 0.59765625),
  float4(0.11328125, 0.354003906, 0.686523438, 0.23828125),
  float4(0.1015625, 0.16796875, 0.876953125, 0.13671875),
  float4(0.658203125, 0.80859375, 0.30078125, 0.41015625),
  float4(0.207519531, 0.4609375, 0.22265625, 0.702636719),
  float4(0.013671875, 0.51953125, 0.625, 0.392578125),
  float4(0.255859375, 0.5234375, 0.388671875, 0.361328125),
  float4(0.484375, 0.490234375, 0.479492188, 0.3359375),
  float4(0.83984375, 0.197753906, 0.0708007812, 0.13671875),
  float4(0.5078125, 0.104492188, 0.7890625, 0.66015625),
  float4(0.521484375, 0.375, 0.9375, 0.173828125),
  float4(0.0703125, 0.8359375, 0.00390625, 0.666992188),
  float4(0.245117188, 0.69140625, 0.0390625, 0.290527344),
  float4(0.439453125, 0.0078125, 0.140625, 0.009765625),
  float4(0.49609375, 0.24609375, 0.55859375, 0.1484375),
  float4(0.87890625, 0.788085938, 0.305175781, 0.27734375),
  float4(0.703125, 0.233886719, 0.3984375, 0.74609375),
  float4(0.71875, 0.347167969, 0.130615234, 0.46484375),
  float4(0.8671875, 0.559570312, 0.826171875, 0.33203125),
  float4(0.662109375, 0.33984375, 0.9453125, 0.572265625),
  float4(0.434570312, 0.58984375, 0.484375, 0.490234375),
  float4(0.109375, 0.3125, 0.65625, 0.0700683594),
  float4(0.43359375, 0.90625, 0.3828125, 0.703125),
  float4(0.546875, 0.107421875, 0.78515625, 0.9140625),
  float4(0.8203125, 0.0712890625, 0.535644531, 0.40234375),
  float4(0.06640625, 0.46484375, 0.0908203125, 0.02734375),
  float4(0.5625, 0.830078125, 0.583984375, 0.8359375),
  float4(0.1484375, 0.3515625, 0.5234375, 0.146484375),
  float4(0.631103516, 0.15625, 0.39453125, 0.516113281),
  float4(0.92578125, 0.64453125, 0.06640625, 0.0517578125),
  float4(0.76953125, 0.2734375, 0.3984375, 0.001953125),
  float4(0.85546875, 0.767578125, 0.1328125, 0.171875),
  float4(0.49609375, 0.0611572266, 0.930664062, 0.72265625),
  float4(0.28125, 0.65625, 0.83203125, 0.83984375),
  float4(0.5625, 0.845703125, 0.265625, 0.216796875),
  float4(0.639648438, 0.15234375, 0.96484375, 0.947265625),
  float4(0.216796875, 0.0546875, 0.62890625, 0.770996094),
  float4(0.4609375, 0.71484375, 0.65625, 0.755859375),
  float4(0.48046875, 0.884765625, 0.7421875, 0.66796875),
  float4(0.08984375, 0.185546875, 0.457641602, 0.44921875),
  float4(0.8515625, 0.9453125, 0.5859375, 0.11328125),
  float4(0.037109375, 0.755859375, 0.71875, 0.27734375),
  float4(0.765625, 0.53515625, 0.078125, 0.880859375)
};
static const float3 nyRandomSigns[12] = {
  float3(0.9921875, 0.47265625, 0.0517578125),
  float3(0.6171875, 0.39453125, 0.73828125),
  float3(0.56640625, 0.9296875, 0.265625),
  float3(0.0234375, 0.216796875, 0.45703125),
  float3(0.2109375, 0.936767578, 0.6953125),
  float3(0.153320312, 0.241210938, 0.173828125),
  float3(0.702148438, 0.3515625, 0.54296875),
  float3(0.119140625, 0.7265625, 0.604003906),
  float3(0.171875, 0.67578125, 0.603515625),
  float3(0.6171875, 0.48046875, 0.72265625),
  float3(0.44921875, 0.5, 0.70703125),
  float3(0.20703125, 0.491210938, 0.3359375)
};
static const float nyRandomRoof[64] = {
  0.72265625, 0.052734375, 0.938476562, 0.833984375, 0.9765625, 0.0625, 0.64453125, 0.37890625,
  0.53515625, 0.921875, 0.267089844, 0.797851562, 0.99609375, 0.7734375, 0.19140625, 0.95703125,
  0.43359375, 0.75390625, 0.0375976562, 0.427734375, 0.5078125, 0.6328125, 0.43359375, 0.9296875,
  0.0703125, 0, 0.9296875, 0.0703125, 0.56640625, 0.3671875, 0.4921875, 0.572265625,
  0.962402344, 0.24609375, 0.56640625, 0.04296875, 0.80859375, 0.2265625, 0.00390625, 0.202148438,
  0.732910156, 0.078125, 0.46484375, 0.62109375, 0.35546875, 0.9375, 0.0234375, 0.166015625,
  0.0615234375, 0.947265625, 0.27734375, 0.5, 0.95703125, 0.7890625, 0.095703125, 0.562988281,
  0.11328125, 0.4765625, 0.453125, 0.171875, 0.5859375, 0.10546875, 0.179443359, 0.82421875
};
float roofRandom(float lot){ return nyRandomRoof[clamp(int(lot) + 32, 0, 63)]; }

// ---- 9. Holiday Tree (Ёлка) ----
// The tree stands a little in front of the wall, so its shadow slides against the wall by that distance times the
// slant of the light; the photo is its shadow under a light roughly like the middle of the day.
float xmasShadow(float2 p, float3 s, float rot){
  float3 s0 = float3(-0.62, 0.17, 0.77);
  float z = max(s.z, 0.25), d = 0.10;
  float2 off = d * (s.xy / z - s0.xy / s0.z);
  off = float2(softLimit(off.x, 0.03, 0.06), softLimit(off.y, 0.03, 0.06));   // the tree stands close: it shifts only a little
  float2 sz = uXmasRect.zw - uXmasRect.xy;
  float R = 0.0012 + d * SUN_R * uSrc * 1.4 / z;
  float lod = log2(max(R * 981.0 / sz.y * 0.6, 1.0));
  float sum = 0.0;
  for (int i = 0; i < N; i++){
    float2 n = (p + off + disc(i, rot) * R - uXmasRect.xy) / sz;
    sum += uXmas.SampleLevel(sClamp, float2(clamp(n.x, 0.0, 1.0), 1.0 - clamp(n.y, 0.0, 1.0)), lod).r;
  }
  return sum / float(N);
}

// ---- 10. Sparkles (Радужные блики) ----
float hexDist(float2 q){ q = abs(q); return max(q.x * 0.866 + q.y * 0.5, q.y); }
// Speed (Mac update 1.5): the wall cut into SPOT_GX × SPOT_GY patches; for each, which spots can reach it (nySpotCellsFragment)
static const int SPOT_GX = 48, SPOT_GY = 30;
int2 spotCell(float2 p, float W2, float H2){
  int cx = clamp(int(floor((p.x + W2) / (2.0 * W2) * float(SPOT_GX))), 0, SPOT_GX - 1);
  int cy = clamp(int(floor((p.y + H2) / (2.0 * H2) * float(SPOT_GY))), 0, SPOT_GY - 1);
  return int2(cx, cy);
}
// Metal's u.uSpots[k * 3 + row]
float4 spotAt(int k, int row){ return uSpots.Load(int3(k, row, 0)); }
// Metal's ctz(bits) for bits != 0: the lowest bit set, a power of two, which a float holds exactly
int lowBit(uint bits){ return int(round(log2(float(bits & (~bits + 1u))))); }
float3 glints(float2 p, float3 s){
  float W2 = 0.5 * uWallH * uRes.x / uRes.y;
  float low = 1.0 - smoothstep(0.10, 0.80, s.y);
  // the crystal hangs in a window off to the left; its spray lands round a point that follows the light across the wall
  float dark = 1.0 - smoothstep(-6.0, 2.0, uSunDeg);
  float rb = max(uRainbow, 0.55 * dark);             // by moonlight the spots keep a little colour
  float3 sum = (float3)0.0;
  // each spot's place, direction, size and whether it shows are the same for every pixel: worked out once a frame by
  // nySpotsFragment (glintSpot), read here (speed only, the sketch's numbers unchanged)
  // only the spots that can reach this patch of the wall, in the same order: the sum is the same
  int2 cell = spotCell(p, W2, 0.5 * uWallH);
  uint4 m0 = uSpotCells.Load(int3(cell.x * 2, cell.y, 0)), m1 = uSpotCells.Load(int3(cell.x * 2 + 1, cell.y, 0));
  [loop] for (int w = 0; w < 7; w++){
   uint bits = w == 0 ? m0.x : w == 1 ? m0.y : w == 2 ? m0.z : w == 3 ? m0.w : w == 4 ? m1.x : w == 5 ? m1.y : (m1.z & 0x0FFFFFFFu);   // spots 0…219
   [loop] while (bits != 0u){
    int k = w * 32 + lowBit(bits);
    bits &= bits - 1u;
    float4 g0 = spotAt(k, 0), g1 = spotAt(k, 1);
    float on = g1.x;                                   // each spot comes and goes
    if (on <= 0.0) continue;
    float2 c = g0.xy, dir = g0.zw;
    float2 q = p - c;
    if (dot(q, q) > 0.010) continue;
    float a1 = g1.y, a3 = g1.z, a4 = g1.w, r = spotAt(k, 2).x;
    float along = dot(q, dir), across = dot(q, float2(-dir.y, dir.x));
    float3 m;
    if (a4 > lerp(0.90, 0.977, dark)){                 // a few large soft spots (fewer at night), hexagonal like the crystal's facets
      float R = 0.018 + 0.03 * a3, hd = hexDist(mul(q, float2x2(0.8, -0.6, 0.6, 0.8)));
      float spot = smoothstep(R, R * 0.8, hd) * (0.55 + 0.45 * smoothstep(R * 0.4, R, hd));
      m = spot * lerp((float3)1.0, hue(a1) * 1.4, 0.75 * rb) * 0.28;
    } else {
      float len = (0.0022 + 0.007 * a3 * a3 + 0.010 * step(0.85, a3)) * (0.6 + 0.9 * r / W2) * (1.0 + 0.6 * low);
      float wid = 0.0020 + 0.0030 * a4;
      float3 sh = float3(0.75, 0.0, -0.75) * (0.55 * len + 0.0030) * rb;   // red lands furthest out, violet nearest
      m = float3(exp(-sq((along - sh.x) / len) - sq(across / wid)),
                 exp(-sq((along - sh.y) / len) - sq(across / wid)),
                 exp(-sq((along - sh.z) / len) - sq(across / wid)));
      m *= 0.7 + 1.8 * a1 * a1;
      if (a4 < 0.05){                                 // a bright star with rays, as in the sparkler photo
        float d2 = dot(q, q);
        m += float3(1.0, 0.97, 0.9) * (1.6 * exp(-d2 / 0.0000045)
             + 0.6 * exp(-abs(across) / 0.0006 - along * along / 0.00025)
             + 0.6 * exp(-abs(along) / 0.0006 - across * across / 0.00025));
      }
    }
    sum += m * on;
   }
  }
  // at night the spray gathers tight; a few stray spots still reach the edges of the screen
  if (dark > 0.0){
    [loop] for (int w2 = 6; w2 < 8; w2++){
     uint bits2 = w2 == 6 ? (m1.z & 0xF0000000u) : (m1.w & 0x003FFFFFu);                 // stray spots 220…245
     [loop] while (bits2 != 0u){
      int k2 = w2 * 32 + lowBit(bits2) - 220;
      bits2 &= bits2 - 1u;
      // each stray spot slides along its edge through the night and comes and goes on its own schedule (edgeSpot)
      float4 e0 = spotAt(220 + k2, 0), e1 = spotAt(220 + k2, 1);
      float on2 = e1.x;
      if (on2 <= 0.0) continue;
      float2 c2 = e0.xy;
      float2 q2 = p - c2;
      if (dot(q2, q2) > 0.004) continue;
      float2 dir2 = e0.zw;
      float b3 = e1.y, b4 = e1.z;
      float along2 = dot(q2, dir2), across2 = dot(q2, float2(-dir2.y, dir2.x));
      float len2 = 0.004 + 0.010 * b3 * b3, wid2 = 0.0020 + 0.0025 * b4;
      float3 sh2 = float3(0.75, 0.0, -0.75) * (0.55 * len2 + 0.0030) * rb;
      float3 m2 = float3(exp(-sq((along2 - sh2.x) / len2) - sq(across2 / wid2)),
                         exp(-sq((along2 - sh2.y) / len2) - sq(across2 / wid2)),
                         exp(-sq((along2 - sh2.z) / len2) - sq(across2 / wid2)));
      sum += m2 * (0.6 + 1.2 * b3) * dark * on2;
     }
    }
  }
  // the window's own light along the left edge, moving a little with the sun
  float gx = (p.x + W2) / W2 - 0.12 * (uPhaseDay + 1.0);
  float glow = 0.85 * exp(-gx * gx / 0.09) * (0.75 + 0.25 * smoothstep(-0.5, 0.4, p.y));
  float lm = dot(sum, (float3)0.333);
  sum = max(lerp((float3)lm, sum, 1.0 + 0.7 * rb), 0.0);           // the spots' colours, a little richer
  return (float3)glow + 1.9 * sum;
}

// ---- 11. Snow (Снег) ----
// A close look at sunlit snow with the shadow of one fir branch on it (Ed: the branch and the glitter, nothing else).
// uFir: a fir branch seen from above (white = light); uSnow: grain of real snow from Ed's photo (0.5 = flat).
float3 snowScene(float2 fc, float2 p, float3 s){
  float2 g = p * 0.55;                                          // a close look: under a metre of snow across the screen
  float el = asin(clamp(s.y, 0.02, 1.0)), tanEl = tan(el);
  float2 toSun = normalize(float2(s.x, -s.z) + float2(0.0, -1e-4));
  toSun = mul(toSun, float2x2(0.82, 0.57, -0.57, 0.82));       // we look at the snow turned a little, so shadows fall at a slant
  // A low branch of a fir reaches in from the right, over the snow. It is a real object: it grows out of the tree
  // (off the screen on the right) right at the snow, and rises towards its tip, as spruce branches turn up, to about
  // 7 cm above the snow. A point of the branch h above the snow throws its shadow h / tan(sun height) away from the sun,
  // so the shadow stays fixed where the branch grows out of the tree and its free end swings round with the sun and
  // grows long when the sun is low. Higher parts throw softer shadows.
  float tl = clamp(tanEl, 0.0, 0.40) * 0.55 + 0.42;          // never so low that the free end leaves the screen
  float2 away = toSun / tl;                                    // shadow offset per metre of height
  float4 fr = float4(-0.16, -0.49, 0.50, 0.17);
  float vis = 0.0;
  for (int i = 0; i < 6; i++){
    float a = float(i) * 2.39996 + ign(fc) * 6.2832;
    float hb = 0.04;
    for (int k = 0; k < 4; k++){                               // find the point of the branch this shadow point belongs to
      float2 b = g + away * hb;
      hb = lerp(0.07, 0.005, clamp((b.x - fr.x) / (fr.z - fr.x), 0.0, 1.0));
    }
    float pen = 0.0015 + hb * 0.02 / tl;                       // higher parts throw softer shadows
    float2 nb = (g + away * hb + float2(cos(a), sin(a)) * pen * sqrt((float(i) + 0.5) / 6.0) - fr.xy) / (fr.zw - fr.xy);
    // Metal's ?: reads the branch only inside its picture; here it is read anyway (clamped) and the same side is taken
    float br = uFir.SampleLevel(sClamp, float2(1.0 - nb.x, 1.0 - nb.y), 0.5).r;
    vis += (nb.x < 0.0 || nb.x > 1.0 || nb.y < 0.0 || nb.y > 1.0) ? 1.0 : br;
  }
  vis /= 6.0;
  // the grain, taken from the photo, two copies shifted against each other and swapped in big patches so it never visibly repeats
  float2 t1 = g / 0.24, t2 = g / 0.24 + float2(0.37, 0.61);    // same size and angle (two turned copies would ripple into rings)
  float w = smoothstep(0.40, 0.60, vnoise(g * 2.6 + 4.0));
  float fine = lerp(uSnow.Sample(sRepeat, t1).r, uSnow.Sample(sRepeat, t2).r, w) - 0.5;
  fine /= sqrt(w * w + (1.0 - w) * (1.0 - w)) * 1.0;           // blending two grains must not flatten them
  float clump = 0.35 * gnoise(g / 0.06 + 1.3) + 0.25 * gnoise(g / 0.025 + 7.1);   // small clumps a few centimetres across
  // gentle drifts across the clearing
  float e = 0.01, h0 = gnoise(g / 0.6) + 0.5 * gnoise(g / 0.25 + 3.0);
  float2 grad = float2(gnoise((g + float2(e, 0)) / 0.6) + 0.5 * gnoise((g + float2(e, 0)) / 0.25 + 3.0) - h0,
                       gnoise((g + float2(0, e)) / 0.6) + 0.5 * gnoise((g + float2(0, e)) / 0.25 + 3.0) - h0) / e * 0.05;
  float3 n = normalize(float3(-grad, 1.0)), L = normalize(float3(toSun * cos(el), sin(el)));
  float dif = clamp(dot(n, L) / max(L.z, 0.3), 0.3, 1.8);
  // in the sun the grain shows strongly: bright crystals, little blue pits; in the shade it is soft
  float litG = clamp(1.0 + 1.8 * fine + 0.9 * clump, 0.12, 2.6);
  float skyG = 1.0 + 0.35 * fine + 0.30 * clump + 0.10 * n.z;
  float3 light = uAmb * skyG + uC1 * vis * dif * litG;
  float dark = 1.0 - smoothstep(-6.0, 2.0, uSunDeg);
  light *= 1.0 + 1.6 * dark;                                  // at night snow still shines under the moon
  float3 col = uWall * light;
  // glitter: single crystals flash like little stars, plenty in the sun, a few in the shade; which ones changes with the sun
  float2 cp = fc / 4.0, cid = floor(cp), cf = frac(cp) - 0.5;
  float hsh = hash(cid + floor(12.0 * dot(toSun, float2(0.7, 0.3)) + 6.0 * el));
  float flash = smoothstep(0.962, 0.994, hsh);
  float star = exp(-dot(cf, cf) * 26.0) + 0.45 * exp(-abs(cf.x) * 22.0 - cf.y * cf.y * 60.0) + 0.45 * exp(-abs(cf.y) * 22.0 - cf.x * cf.x * 60.0);
  float3 tint = lerp(float3(1.0, 0.97, 0.92), hue(hash(cid + 3.3)), 0.22);
  col += tint * flash * star * smoothstep(-0.1, 0.25, fine) * (vis * 5.5 * length(uC1) + 0.45 * length(uAmb) * (1.0 - vis));
  // and now and then a bigger one, a small star with rays
  float2 bp = fc / 14.0, bid = floor(bp), bf = (frac(bp) - 0.5) * 14.0 / 3.0;
  float bh = hash(bid + 41.0 + floor(9.0 * dot(toSun, float2(0.4, 0.9)) + 5.0 * el));
  float big = smoothstep(0.985, 0.998, bh);
  float bstar = exp(-dot(bf, bf) * 3.0) + 0.6 * exp(-abs(bf.x) * 2.2 - bf.y * bf.y * 14.0) + 0.6 * exp(-abs(bf.y) * 2.2 - bf.x * bf.x * 14.0);
  col += float3(1.0, 0.98, 0.94) * big * bstar * (vis * 2.2 * length(uC1) + 0.15 * length(uAmb) * (1.0 - vis));
  return col;
}

// ---- 12. Frost (Морозное стекло) ----
float3 winterView(float2 q, float2 sunP, float3 moon, float day, float gold, float dusk, float night){
  // sky
  float y = q.y;
  float3 topD = float3(0.26, 0.45, 0.58), horD = float3(0.74, 0.80, 0.84);
  float3 topG = float3(0.30, 0.38, 0.62), horG = float3(1.00, 0.60, 0.36);
  float3 topK = float3(0.12, 0.13, 0.32), horK = float3(0.80, 0.42, 0.50);
  float3 topN = float3(0.014, 0.024, 0.065), horN = float3(0.05, 0.07, 0.15);
  float k = smoothstep(-0.15, 0.45, y);
  float3 sky = lerp(horN, topN, k) * night + lerp(horK, topK, k) * dusk + lerp(horG, topG, k) * gold + lerp(horD, topD, k) * day;
  sky = lerp(sky, (float3)dot(sky, float3(0.3, 0.55, 0.15)) * 1.05, 0.55 * uCalm / 0.12);
  // the sun (or the moon) as a soft glow
  float d = length(q - sunP), dm = length(q - moon.xy);
  float3 sunC = lerp(float3(1.0, 0.92, 0.78), float3(1.0, 0.55, 0.25), gold + dusk) * (day + gold + dusk);
  float3 moonC = float3(0.55, 0.65, 0.95) * (night + 0.5 * dusk) * 0.6 * moon.z;   // the moon keeps its own path (rises in the east)
  float clear = 1.0 - 0.75 * uCalm / 0.12;
  sky += sunC * (2.2 * exp(-d * d / 0.0025) + 0.55 * exp(-d / 0.16)) * clear;
  sky += moonC * (2.2 * exp(-dm * dm / 0.0025) + 0.55 * exp(-dm / 0.16)) * clear;
  // a far line of trees and houses, and snow in front
  float top = -0.07 + 0.05 * vnoise(float2(q.x * 3.0, 1.0)) + 0.02 * vnoise(float2(q.x * 9.0, 4.0));
  float band = 0.75 * smoothstep(top + 0.05, top - 0.05, y) * smoothstep(-0.27, -0.16, y);
  float3 bandC = lerp(float3(0.34, 0.38, 0.44), float3(0.40, 0.32, 0.34), gold + dusk) * (day + gold + dusk * 0.6) + float3(0.012, 0.015, 0.03) * night;
  float ground = smoothstep(-0.15, -0.25, y);
  float3 snowC = lerp(float3(0.90, 0.84, 0.86), float3(1.0, 0.78, 0.66), gold) * (day + gold) + float3(0.55, 0.42, 0.52) * dusk + float3(0.05, 0.065, 0.13) * night;
  float3 c = lerp(sky, bandC, band);
  c = lerp(c, snowC, ground);
  return c;
}
float townRoof(float x){
  // how high the lights reach: a low band along the horizon, a little higher towards the sides
  float s = abs(x) / 0.80;
  float lot = floor(x / lerp(0.03, 0.08, s));
  return lerp(-0.135, -0.095, smoothstep(0.05, 1.0, s)) + 0.015 * (roofRandom(lot) - 0.5);
}
// Small lights, drawn apart from the view: through the ripples they stay small and only wobble. Only the lights are
// drawn, no houses (Ed): in clusters up both sides, small and many towards the middle (far away), bigger and fewer
// towards the edges; a few tall coloured ones; a row low down. townRoof() only sets how high the lights reach.
// As wall.metal's WALL_SPOTS winterLamps(): the signs and lamps read from nySpotsFragment's picture.
float3 winterLamps(float2 q, float lamps){
  float3 c = (float3)0.0;
  float s = clamp(abs(q.x) / 0.80, 0.0, 1.0);
  float fog = lerp(0.45, 1.0, smoothstep(0.0, 0.8, s));                    // the far end fades into the snow haze
  // windows: a grid on the house fronts, finer further away; lit ones come in small groups
  float2 cell = float2(lerp(0.009, 0.030, s), lerp(0.006, 0.012, s));
  float2 gq = q / cell, id = floor(gq);
  // every window is between -0.175 and the highest roof, -0.095 + 0.0075 (townRoof); when no window of the 3 × 3 cells
  // round this one can be there, the loop would add nothing, so it is not run (speed only, the same picture)
  bool near = (id.y - 0.8) * cell.y <= -0.0875 + 0.0005 && (id.y + 1.8) * cell.y >= -0.175 - 0.0005;
  if (near) for (int j = -1; j <= 1; j++) for (int i = -1; i <= 1; i++){
    float2 cid = id + float2(float(i), float(j)), cc = (cid + 0.2 + 0.6 * float2(hash(cid + 4.1), hash(cid + 6.3))) * cell;
    if (cc.y > townRoof(cc.x) || cc.y < -0.175) continue;
    float group = step(0.60, vnoise(cid * float2(0.37, 0.55) + 3.0));        // lit windows cluster on some floors and houses
    if (group * step(0.55, hash(cid + 1.7)) == 0.0) continue;
    float t = hash(cid + 9.3);
    float3 lc = t < 0.70 ? float3(1.0, 0.62, 0.28) : t < 0.86 ? float3(1.0, 0.85, 0.65) : float3(0.45, 0.85, 1.0);
    float dd = length(q - cc), r = 0.16 * cell.x;
    c += lc * (0.75 * exp(-dd * dd / (r * r)) + 0.008 * exp(-dd / (2.5 * cell.x)));
  }
  // neon signs: tall narrow glows on the house fronts
  for (int i2 = 0; i2 < 12; i2++){
    // where each sign is, its size and colour: the same for every pixel, worked out by nySpotsFragment (townSign)
    float4 g0 = spotAt(i2, 0), g1 = spotAt(i2, 1);
    float ss = g1.w;
    float2 c0 = g0.xy, hs = g0.zw;
    float3 lc2 = g1.xyz;
    float2 dq = (q - c0) / hs;
    float box = exp(-sq(max(abs(dq.x) - 0.6, 0.0)) * 6.0 - sq(max(abs(dq.y) - 0.7, 0.0)) * 6.0);
    c += lc2 * (0.9 * box + 0.08 * exp(-length(q - c0) / (0.03 * lerp(0.5, 1.2, ss))));
  }
  // street lamps, low on both sides, closer together towards the far end
  for (int i3 = 0; i3 < 14; i3++){
    float4 g = spotAt(12 + i3, 0);            // streetLamp, worked out by nySpotsFragment
    float2 c1 = g.xy;
    float dd2 = length(q - c1), r2 = g.z;
    c += float3(1.0, 0.70, 0.40) * (1.0 * exp(-dd2 * dd2 / (r2 * r2)) + 0.05 * exp(-dd2 / 0.02));
  }
  return c * lamps * fog;
}
float glassH(float2 u){
  float2 q = u / 3.8; q += float2(gnoise(q * 0.3 + 3.1), gnoise(q * 0.3 + 9.7)) * 1.3;
  float r1 = 1.0 - abs(gnoise(q) * 1.7), r2 = 1.0 - abs(gnoise(q * 2.13 + 5.2) * 1.7);
  return r1 * r1 * 0.55 + r2 * r2 * 0.2 + gnoise(u / 34.0) * 0.6;
}
float3 frozenGlass(float2 fc, float2 p, float3 s){
  float W2 = 0.5 * uWallH * uRes.x / uRes.y;
  float2 u = fc / (uRes.y / 900.0);                            // the glass's own fine texture, the same size on any screen
  float e = 0.6, hx = glassH(u + float2(e, 0)) - glassH(u - float2(e, 0)), hy = glassH(u + float2(0, e)) - glassH(u - float2(0, e));
  float2 n = normalize(float3(-hx * 1.1, -hy * 1.1, 1.0)).xy;
  float day = smoothstep(4.0, 12.0, uSunDeg), gold = smoothstep(-1.0, 4.0, uSunDeg) - day;
  float dusk = smoothstep(-8.0, -1.0, uSunDeg) - smoothstep(-1.0, 4.0, uSunDeg), night = 1.0 - smoothstep(-8.0, -1.0, uSunDeg);
  float2 sunP = float2(0.85 * uPhaseDay * W2, -0.10 + clamp(abs(uSunDeg), 0.0, 40.0) * 0.010);
  float3 moon = float3(0.85 * uMoon.x * W2, -0.10 + clamp(uMoon.y, 0.0, 40.0) * 0.010, uMoon.z * smoothstep(0.0, 4.0, uMoon.y));
  float2 big = float2(gnoise(u / 240.0), gnoise(u / 240.0 + 17.0)), mid = float2(gnoise(u / 26.0 + 5.0), gnoise(u / 26.0 + 31.0));
  float2 off = (n * 9.0 + mid * 9.0 + big * 42.0) * (uWallH / 900.0);
  float3 col = (float3)0.0;
  float jit = ign(fc) * 6.2832;                                // each pixel turns the blur a little, so small lights stay round
  for (int i = 0; i < 12; i++){
    float a = float(i) * 2.39996 + jit, r = sqrt((float(i) + 0.5) / 12.0) * 0.030;
    col += winterView(p + off + float2(cos(a), sin(a)) * r, sunP, moon, day, gold, dusk, night);
  }
  col /= 12.0;
  float lamps = smoothstep(0.2, 0.9, night + 0.6 * dusk);       // the town's lights come on once it gets dark
  lamps *= lerp(1.0, smoothstep(-6.0, -11.0, uSunDeg), uMorning);  // and go out before dawn
  if (lamps > 0.0){
    float3 lc = (float3)0.0;
    for (int i2 = 0; i2 < 4; i2++){
      float a2 = float(i2) * 1.5708 + jit, r2 = 0.0035;
      lc += winterLamps(p + off * 1.3 + float2(cos(a2), sin(a2)) * r2, lamps);
    }
    col += lc * 0.25;
  }
  float Lm = dot(col, float3(0.2126, 0.7152, 0.0722));
  float emb = dot(n, normalize(float2(-0.55, 0.83)));
  col *= 1.0 + 0.22 * emb;
  col += float3(0.86, 0.93, 1.0) * sq(max(emb, 0.0)) * (0.02 + 0.20 * Lm);
  float sheen = smoothstep(0.15, 0.9, 0.5 + 0.5 * gnoise(float2(u.x * 0.7 + u.y, u.y - u.x * 0.4) / 520.0));
  col += float3(0.85, 0.92, 1.0) * sheen * 0.03 * (0.3 + Lm);
  return col;
}

// ---- Speed (Mac update 1.5): what does not depend on the pixel, once a frame ----
// Sparkles' 220 spots and 26 stray ones, and Frost's 12 signs and 14 street lamps, are the same for every pixel of a
// frame, but the sketch works them out again for each pixel: most of those scenes' time. nySpotsFragment works them
// out once, into a picture of 246 × 3 exact numbers (Metal: nySpotsKernel, a list), and glints() and winterLamps()
// read them. The formulas below are the sketch's, moved here unchanged; the picture on the wall is the same.
float4 glintSpot(int k, int row, float W2, float3 s, float phase, float phaseDay){
  float low = 1.0 - smoothstep(0.10, 0.80, s.y);
  float2 O = float2(lerp(-0.70, 0.25, 0.5 + 0.5 * phaseDay) * W2, 0.06 - 0.22 * s.y);
  float spread = (0.55 + 0.45 * low) * W2;
  float turn = 0.9 * phaseDay;
  float4 rk = nyRandomSpots[k];
  float fk = float(k), a1 = rk.x, a2 = rk.y, a3 = rk.z, a4 = rk.w;   // h1(fk + 0.5), h1(fk + 17.3), h1(fk + 31.1), h1(fk + 47.9)
  float on = smoothstep(-0.25, 0.55, sin(phase * (2.0 + 3.0 * a3) + fk * 1.7 + 2.5 * phaseDay));   // each spot comes and goes
  float ang = 6.2832 * a1 + turn * (a2 - 0.5) * 1.6;
  float r = spread * (0.04 + 0.96 * pow(a2, 1.15));
  float2 dir = float2(cos(ang), sin(ang) * 0.82), c = O + dir * r;
  dir = normalize(dir);
  return row == 0 ? float4(c, dir) : row == 1 ? float4(on, a1, a3, a4) : float4(r, 0.0, 0.0, 0.0);
}
float4 edgeSpot(int k, int row, float W2, float H2, float3 s, float phase, float phaseDay){
  float2 O = float2(lerp(-0.70, 0.25, 0.5 + 0.5 * phaseDay) * W2, 0.06 - 0.22 * s.y);
  float4 rk = nyRandomSpots[220 + k];
  float fk = float(k) + 300.0, a1 = rk.x, a2 = rk.y, a3 = rk.z, a4 = rk.w;   // h1(fk + 0.5), h1(fk + 17.3), h1(fk + 31.1), h1(fk + 47.9)
  float on = smoothstep(-0.2, 0.6, sin(phase * (3.0 + 4.0 * a3) + fk * 1.7));
  int side = k % 4;
  float t = clamp(a1 * 2.0 - 1.0 + 0.45 * sin(phase * (2.0 + 3.0 * a2) + fk * 2.3), -0.97, 0.97);
  float inset = 0.03 + 0.12 * a2 * a2 * (0.6 + 0.4 * sin(phase * (1.5 + 2.0 * a4) + fk));
  float2 c = side == 0 ? float2(-W2 + inset, t * H2) : side == 1 ? float2(W2 - inset, t * H2) : side == 2 ? float2(t * W2, H2 - inset) : float2(t * W2, -H2 + inset);
  float2 dir = normalize(c - O);
  return row == 0 ? float4(c, dir) : float4(on, a3, a4, 0.0);
}
float4 townSign(int i, int row){
  float3 ri = nyRandomSigns[i];
  float fi = float(i), r1 = ri.x, r2 = ri.y, r3 = ri.z;   // h1(fi + 21.1), h1(fi + 25.5), h1(fi + 28.8)
  float side = i % 2 == 0 ? -1.0 : 1.0, ss = 0.15 + 0.8 * r1;
  float2 c0 = float2(side * ss * 0.80, lerp(-0.16, townRoof(side * ss * 0.80) - 0.01, r2));
  float2 hs = float2(0.004, 0.014) * lerp(0.5, 1.2, ss);
  float3 lc = r3 < 0.35 ? float3(0.25, 0.95, 1.0) : r3 < 0.65 ? float3(1.0, 0.35, 0.75) : r3 < 0.85 ? float3(1.0, 0.45, 0.20) : float3(1.0, 0.20, 0.18);
  return row == 0 ? float4(c0, hs) : float4(lc, ss);
}
float4 streetLamp(int i){
  float fi = float(i), side = i % 2 == 0 ? -1.0 : 1.0, t = pow((fi + 0.5) / 14.0, 1.6);
  float2 c0 = float2(side * lerp(0.05, 0.70, t), lerp(-0.162, -0.180, t));
  return float4(c0, lerp(0.0015, 0.0035, t), 0.0);
}
float4 nySpot(int k, int row){
  int scene = int(wallScene.w);
  float wallH = resWallHTex.z;
  float W2 = 0.5 * wallH * resWallHTex.x / resWallHTex.y;
  // an if, not ?: (HLSL's ?: works out both sides)
  if (scene == 10){
    if (k < 220) return glintSpot(k, row, W2, l1Rough.xyz, srcCornerPhaseCalm.z, newScenes.x);
    return edgeSpot(k - 220, row, W2, 0.5 * wallH, l1Rough.xyz, srcCornerPhaseCalm.z, newScenes.x);
  }
  if (scene == 12){
    if (k < 12) return townSign(k, row);
    return streetLamp(k - 12);
  }
  return (float4)0.0;
}
// Drawn with wallVertex into a 246 × 3 picture: pixel (k, row) is Metal's out[k * 3 + row].
float4 nySpotsFragment(float4 position : SV_Position) : SV_Target
{
  return nySpot(int(position.x), int(position.y));
}
// For each patch of the wall, the spots (bit k of 8 words) whose reach, sqrt(0.010) for the spray and sqrt(0.004) for the
// stray ones, touches it, with room to spare. A spot left out could not have lit any pixel of the patch.
// Drawn into a 96 × 30 picture: pixel (2 gx, gy) holds Metal's words 0–3 of patch (gx, gy), pixel (2 gx + 1, gy) words 4–7.
uint4 nySpotCellsFragment(float4 position : SV_Position) : SV_Target
{
  int px = int(position.x), gx = px / 2, hf = px - 2 * gx, gy = int(position.y);
  float wallH = resWallHTex.z, W2 = 0.5 * wallH * resWallHTex.x / resWallHTex.y, H2 = 0.5 * wallH;
  float2 size = float2(2.0 * W2 / float(SPOT_GX), 2.0 * H2 / float(SPOT_GY));
  float2 lo = float2(-W2, -H2) + float2(float(gx), float(gy)) * size, hi = lo + size;
  if (gx == 0) lo.x = -1.0e9;
  if (gx == SPOT_GX - 1) hi.x = 1.0e9;                         // the patches at the edges reach on past the wall
  if (gy == 0) lo.y = -1.0e9;
  if (gy == SPOT_GY - 1) hi.y = 1.0e9;
  uint4 w = uint4(0u, 0u, 0u, 0u);
  int first = hf * 128, last = min(246, first + 128);
  [loop] for (int k = first; k < last; k++){
    float4 g0 = uSpots.Load(int3(k, 0, 0)), g1 = uSpots.Load(int3(k, 1, 0));
    if (g1.x <= 0.0) continue;                                // not shown in this frame
    float reach = (k < 220 ? 0.1 : 0.0633) * 1.05 + 0.002 * max(W2, H2);
    float2 d = max(max(lo - g0.xy, g0.xy - hi), 0.0);
    if (dot(d, d) <= reach * reach){
      int word = (k >> 5) - hf * 4;
      uint bit = 1u << uint(k & 31);
      if (word == 0) w.x |= bit; else if (word == 1) w.y |= bit; else if (word == 2) w.z |= bit; else w.w |= bit;
    }
  }
  return w;
}
#endif

float4 wallFragment(float4 position : SV_Position) : SV_Target
{
  uRes = resWallHTex.xy; uWallH = resWallHTex.z; uTex = resWallHTex.w;
  uSrc = srcCornerPhaseCalm.x; uCorner = srcCornerPhaseCalm.y; uPhase = srcCornerPhaseCalm.z; uCalm = srcCornerPhaseCalm.w;
  uDepth = depthWT.xyz; uWT = depthWT.w; uLayers = int(ambLayers.w); uWeather = int(weatherMotion.x);
  uPlantRect = plantRectU; uScene = int(wallScene.w);
  uL1 = l1Rough.xyz; uRough = l1Rough.w; uC1 = c1FrostBottom.xyz; uFrostBottom = c1FrostBottom.w; uWin1 = win1U;
  uWall = wallScene.xyz; uAmb = ambLayers.xyz;
  uT = weatherMotion.y; uWind = weatherMotion.z; uWindLeaves = weatherMotion.w;
  uPhaseDay = newScenes.x; uGlassNight = newScenes.y; uRainbow = newScenes.z;
#if WALL_NEWYEAR
  uSunDeg = newScenes.w; uMoon = moonMorning.xyz; uMorning = moonMorning.w; uXmasRect = xmasRect;
#endif

  float3 gGlass = (float3)1.0;
  // gl_FragCoord: pixel centres at .5, rows counted from the bottom
  float2 at = position.xy - mirrorOrigin.yz;
  float2 fc = float2(at.x, uRes.y - at.y);
  if (mirrorOrigin.x > 0.5) fc.x = uRes.x - fc.x;                    // Light from: Right (Mac update 1.3), as wall.html
  float2 p = (fc - 0.5 * uRes) / uRes.y * uWallH;                     // position on the wall, metres
  float rot = ign(fc) * 6.2831853;
  float3 light = uAmb;
  float sun = 0.5;
#if WALL_NEWYEAR
  // Mac update 1.5: only the New Year scenes come to this shader (the app picks it by the scene)
  if (uScene == 11 || uScene == 12){                            // Snow and Frost draw their own colour, no plaster
    float3 cc;
    if (uScene == 11) cc = snowScene(fc, p, uL1); else cc = frozenGlass(fc, p, uL1);
    float2 ed = p / (0.5 * uWallH * float2(uRes.x / uRes.y, 1.0));
    cc *= 1.0 - 0.18 * smoothstep(0.35, 1.25, length(ed));
    cc = pow(clamp(cc, 0.0, 1.0), float3(1.0 / 2.2, 1.0 / 2.2, 1.0 / 2.2));
    cc += ((hash(fc + 3.7) - 0.5) * 0.022 + (hash(floor(fc / 2.0) + 9.1) - 0.5) * 0.008);
    return float4(cc, 1.0);
  }
  if (uScene == 10){                                            // Sparkles light the whole wall
    float3 k = glints(p, uL1);
    light = uAmb * 0.88 + uC1 * (0.06 + k);
    sun = clamp(k.g, 0.0, 1.0);
  } else if (uScene == 9){
    // Holiday Tree: the sketch's branch with the tree's shadow in the gap
    if (uC1.r + uC1.g + uC1.b > 0.002){
      float3 r = room(p, uL1, uWin1, rot, gGlass);
      r.x *= 1.25 * xmasShadow(p, uL1, rot);
      float2 nt = (p - uXmasRect.xy) / (uXmasRect.zw - uXmasRect.xy);   // the tree also keeps a little of the room's light off the wall
      light *= 0.80 + 0.20 * uXmas.SampleLevel(sClamp, float2(clamp(nt.x, 0.0, 1.0), 1.0 - clamp(nt.y, 0.0, 1.0)), 5.0).r;
      float v = r.x; sun = v;
      light += uC1 * v + uC1 * float3(0.10, 0.04, -0.03) * (v * (1.0 - v) * 4.0);   // warm edge where light meets shade
      light += uC1 * r.y * 0.08;
    }
  }
#else
  if (uScene == 4){
    float3 k = min(prism(p, uL1), 3.5);
    light = uAmb * 0.72 + uC1 * (0.02 + 1.7 * k);              // deeper shade between the blades
  } else if (uScene == 3){
    float3 k = float3(caustic(p, uL1, 2.3), caustic(p, uL1, 2.4), caustic(p, uL1, 2.52));
    k = min(k, 6.0) * 0.17;
    float pool = 0.75 + 0.25 * sin(p.x * 2.3 + 0.7) * sin(p.y * 1.9 - 0.4);
    light += uC1 * (0.22 + k * pool);
  } else if (uC1.r + uC1.g + uC1.b > 0.002){
    // Metal: r = uScene == 0 ? float3(dapples(...), 0, 0) : uScene == 7 ? float3(treeShadow(...), 0, 0) : room(...);
    // an if here, so only the scene's own function is worked out (HLSL's ?: works out every side)
    float3 r;
    if (uScene == 0) r = float3(dapples(p * 1.3, uL1, rot), 0.0, 0.0);
    else if (uScene == 7) r = float3(treeShadow(p, uL1, rot), 0.0, 0.0);
    else r = room(p, uL1, uWin1, rot, gGlass);
    float v = r.x; sun = v;
    if (uScene == 8){                                              // the old scenes keep their own line, as wall.html
    float3 tc = uScene == 8 ? gGlass : (float3)1.0;                 // coloured glass colours the light it lets through
    light += uC1 * v * tc + uC1 * tc * float3(0.10, 0.04, -0.03) * (v * (1.0 - v) * 4.0);   // warm edge where light meets shade
    } else
    light += uC1 * v + uC1 * float3(0.10, 0.04, -0.03) * (v * (1.0 - v) * 4.0);   // warm edge where light meets shade
    light += uC1 * r.y * 0.08;
    if (uScene == 8) light += uC1 * 0.10 * r.y;                // glass blocks scatter: the wall around the patch glows a little more
    if (uScene == 1){
      float2 q = p - float2(0.30 * uWallH * uRes.x / uRes.y, -0.20); q = mul(q, float2x2(0.64, -0.77, 0.77, 0.64));
      light += uC1 * 0.13 * exp(-q.x * q.x / 0.0016 - q.y * q.y / 0.03);
    }
  }
#endif
  float2 edge = p / (0.5 * uWallH * float2(uRes.x / uRes.y, 1.0));
  light *= 1.0 - 0.24 * smoothstep(0.35, 1.25, length(edge));
  float3 col = uWall * light;
  float2x2 tw = float2x2(0.80, 0.60, -0.60, 0.80);
  float2 lit2 = normalize(uL1.xy + float2(1e-4, 0.0)), dq = lit2 * 0.0012;
  float h0 = bumps(p, tw), relief = (bumps(p + dq, tw) - h0) * 0.5;
  float strokes = vnoise(float2(p.x * 260.0, p.y * 9.0)) - 0.5;
  col *= 1.0 + ((h0 - 0.5) * 0.045 + relief * (0.30 + 0.50 * sun) + strokes * 0.02) * uRough;
  col = pow(clamp(col, 0.0, 1.0), float3(1.0 / 2.2, 1.0 / 2.2, 1.0 / 2.2));
  col += ((hash(fc + 3.7) - 0.5) * 0.028 + (hash(floor(fc / 2.0) + 9.1) - 0.5) * 0.010) * min(uRough, 1.4);
  return float4(col, 1.0);
}

// ---------- Update 1.4: the Tree's shadow under the current sun (the sketch's initTree3D() and drawTreeMap()) ----------
// The tree is a real object: every point of it stands at its own distance from the wall (treeDepth). Its two layers,
// branches and leaves, are drawn as fine meshes over the picture; each point moves by its distance times the sun's
// slant (shift), and while the tree rustles it sways a little more the further it hangs from the wall. The two layers
// are multiplied into the shadow picture (blending: destination × source), which treeShadow() above reads.
// The picture's rows run as in WebGL's framebuffer: row 0 at clip y = -1, so y is turned over here (Direct3D's clip
// space and rows are Metal's).

struct TreeMapData {
    float2 shift;       // uShift: picture units per metre from the wall
    float2 px;          // uPx: one photo pixel in picture units
    float time;         // uTime: seconds
    float wind;         // uWind: 0..1, 0 = still
    float which;        // uWhich: 0 branches, 1 leaves (an int in Metal; here a float, read as int(which + 0.5))
    float unused;
};
cbuffer TreeMapUniforms : register(b1) { TreeMapData tm; };   // read by treeMapVertex and treeMapFragment

Buffer<float2> treeGrid : register(t0);       // treeMapVertex: the mesh's points (picture units), by SV_VertexID
Texture2D<float4> treeDepth : register(t1);   // treeMapVertex: each point's distance from the wall, read exactly (Load)
Texture2D treeLayers : register(t0);          // treeMapFragment: branches in red, leaves in green
SamplerState sLayers : register(s0);          // treeMapFragment: mirrored repeat

struct TreeOut { float4 position : SV_Position; float2 uv : TEXCOORD0; };

float h3(float3 p){ p = frac(p * 0.1031); p += dot(p, p.zyx + 31.32); return frac((p.x + p.y) * p.z); }
float vnoise3(float3 p){ float3 i = floor(p), f = frac(p); f = f * f * (3.0 - 2.0 * f);
  return lerp(lerp(lerp(h3(i), h3(i + float3(1,0,0)), f.x), lerp(h3(i + float3(0,1,0)), h3(i + float3(1,1,0)), f.x), f.y),
             lerp(lerp(h3(i + float3(0,0,1)), h3(i + float3(1,0,1)), f.x), lerp(h3(i + float3(0,1,1)), h3(i + float3(1,1,1)), f.x), f.y), f.z); }
// Rustling: every bit of the crown sways a little in the wind, the further from the wall the more (the trunk not at
// all). Slow sway of whole clumps, a quicker flutter of single leaves, and gusts rolling across the tree. Branches and
// leaves at the same place move together, so nothing comes apart.
float2 rustle(float2 px, float d){
  if (tm.wind <= 0.0) return (float2)0.0;
  // leaves sway everywhere (more where the crown hangs further out); branches only away from the trunk
  float a = int(tm.which + 0.5) == 1 ? lerp(0.45, 1.0, smoothstep(0.03, 0.12, d)) : smoothstep(0.035, 0.12, d);
  float gust = 0.55 + 0.45 * sin(tm.time * 0.45 - px.x * 0.006 + 0.8 * sin(tm.time * 0.17));
  float2 sway = float2(vnoise3(float3(px / 70.0, tm.time * 0.7)), vnoise3(float3(px / 70.0 + 17.3, tm.time * 0.7))) - 0.5;
  float2 flut = float2(vnoise3(float3(px / 22.0, tm.time * 2.6)), vnoise3(float3(px / 22.0 + 5.1, tm.time * 2.6))) - 0.5;
  return a * tm.wind * gust * (40.0 * sway + 16.0 * flut);                      // photo pixels (1 px = 1.7 mm)
}

TreeOut treeMapVertex(uint vid : SV_VertexID)
{
  float2 uv = treeGrid[vid];
  uint dw, dh; treeDepth.GetDimensions(dw, dh);
  int2 n = int2(dw, dh);
  float4 d4 = treeDepth.Load(int3(clamp(int2(uv * float2(n)), int2(0, 0), n - 1), 0));
  float d = int(tm.which + 0.5) == 0 ? (d4.r * 65280.0 + d4.g * 255.0) / 65535.0 * 0.5 : d4.b * 0.5;   // metres from the wall
  float2 w = rustle(uv / tm.px, d) * tm.px;
  float2 c = (uv + d * tm.shift + w) * 2.0 - 1.0;   // the shadow map covers the same picture
  TreeOut o; o.position = float4(c.x, -c.y, 0.0, 1.0); o.uv = uv; return o;
}

float4 treeMapFragment(TreeOut i) : SV_Target
{
  float4 c = treeLayers.SampleLevel(sLayers, i.uv, 0.0); float t = int(tm.which + 0.5) == 0 ? c.r : c.g; return float4(t, t, t, 1.0);
}

#if WALL_MOVING
// Update 1.4, the window and the blinds in motion (design/window-motion/window-motion.html): the plant in the wind is
// drawn into its picture before the frame, and the frame reads that picture instead of the still one.
//
// rigVertex/rigFragment: the sketch's rigInit() shaders. Every piece of a photo plant (WindowLeaves.swift poses them)
// is a box of the photo, turned and shifted; only the photo's pixels that belong to that piece (its number in the map
// of pieces) are kept. Drawn three times, one depth layer into each of red, green and blue, darkest wins (MIN).
// WebGL's row 0 is at the bottom of its clip space, Metal's (and Direct3D's) at the top: y is turned over so the rows
// are the same.
struct RigPlaceData { float4 place; float2 size; float2 unused; };
cbuffer RigPlace : register(b1) { RigPlaceData P; };   // read by rigVertex and rigFragment

Buffer<float> rigInst : register(t0);         // rigVertex: 11 floats per piece (instance)
Texture2D rigPhoto : register(t0);            // rigFragment: the photo
Texture2D<uint4> rigIds : register(t1);       // rigFragment: the map of pieces (R8G8_UINT), read exactly (Load)
SamplerState sRig : register(s0);             // rigFragment

struct RigOut { float4 position : SV_Position; float2 uv : TEXCOORD0; nointerpolation int id : TEXCOORD1; };

RigOut rigVertex(uint vid : SV_VertexID, uint iid : SV_InstanceID)
{
  uint base = iid * 11;                               // Metal: I = inst + iid * 11
  float I[11];
  for (uint k = 0; k < 11; k++) I[k] = rigInst[base + k];
  float2 c = float2(float(vid & 1u), float(vid >> 1));
  float2 q = lerp(float2(I[0], I[1]) - 1.0, float2(I[2], I[3]) + 1.0, c);
  float2 p = float2(dot(float3(I[4], I[5], I[6]), float3(q, 1.0)), dot(float3(I[7], I[8], I[9]), float3(q, 1.0)));
  float x = P.place.w > 0.0 ? P.place.y + P.place.w - p.x * P.place.x : P.place.y + p.x * P.place.x;
  float y = P.place.z + p.y * P.place.x;
  RigOut o; o.position = float4(x / 512.0 - 1.0, -(y / 512.0 - 1.0), 0.0, 1.0); o.uv = q; o.id = int(I[10] + 0.5);
  return o;
}

float4 rigFragment(RigOut i) : SV_Target
{
  int2 c = int2(floor(i.uv));
  if (c.x < 0 || c.y < 0 || c.x >= int(P.size.x) || c.y >= int(P.size.y)) discard;
  uint4 e = rigIds.Load(int3(c, 0));
  if (int(e.r) + 256 * int(e.g) != i.id) discard;
  return (float4)rigPhoto.Sample(sRig, i.uv / P.size).r;
}

// ficusVertex/ficusFragment: the drawn ficus of makeFicus() in the wind, the canvas's strokes with round ends and its
// leaves (leafPath(), two curves, its half width along the leaf in `profile`). Each shape darkens its own colour channel
// by how much of the pixel it covers, as the canvas's 'multiply' with the inks #0ff, #f0f, #ff0 does.
Buffer<float> ficusShapes : register(t0);     // ficusVertex: 8 floats per shape (instance)
Buffer<float> ficusProfile : register(t0);    // ficusFragment: the leaf's half width, 257 floats

struct FicusOut { float4 position : SV_Position; nointerpolation float4 a : TEXCOORD0; nointerpolation float4 b : TEXCOORD1; };

FicusOut ficusVertex(uint vid : SV_VertexID, uint iid : SV_InstanceID)
{
  uint base = iid * 8;                                // Metal: S = shapes + iid * 8
  float S[8];
  for (uint k = 0; k < 8; k++) S[k] = ficusShapes[base + k];
  float2 c = float2(float(vid & 1u), float(vid >> 1));
  float2 q;
  if (S[0] < 0.5) {                                   // a stroke: from (2, 3) to (4, 5), half width 6
    float2 a = float2(S[2], S[3]), b = float2(S[4], S[5]); float r = S[6] + 1.5;
    float2 d = b - a; float L = length(d); float2 t = L > 1e-6 ? d / L : float2(1.0, 0.0), n = float2(-t.y, t.x);
    q = a + t * lerp(-r, L + r, c.x) + n * lerp(-r, r, c.y);
  } else {                                            // a leaf: from (2, 3), turned by 4, length 5, half width 6
    float2 o = float2(S[2], S[3]); float L = S[5], w = S[6];
    float2 t = float2(cos(S[4]), sin(S[4])), n = float2(-t.y, t.x);
    q = o + t * lerp(-1.5, L + 1.5, c.x) + n * lerp(-w - 1.5, w + 1.5, c.y);
  }
  FicusOut o; o.position = float4(q.x / 512.0 - 1.0, -(q.y / 512.0 - 1.0), 0.0, 1.0);
  o.a = float4(S[0], S[1], S[2], S[3]); o.b = float4(S[4], S[5], S[6], S[7]);
  return o;
}

float4 ficusFragment(FicusOut i) : SV_Target
{
  float2 p = i.position.xy;                           // the canvas pixel's centre
  float d;                                            // signed distance to the edge, pixels, inside positive
  if (i.a.x < 0.5) {
    float2 a = i.a.zw, ba = i.b.xy - a, pa = p - a;
    float h = clamp(dot(pa, ba) / max(dot(ba, ba), 1e-12), 0.0, 1.0);
    d = i.b.z - length(pa - ba * h);
  } else {
    float2 r = p - i.a.zw; float cs = cos(i.b.x), sn = sin(i.b.x), L = i.b.y, w = i.b.z;
    float u = r.x * cs + r.y * sn, v = abs(-r.x * sn + r.y * cs);
    if (u <= 0.0) d = -length(float2(u, v));
    else if (u >= L) d = -length(float2(u - L, v));
    else {
      float s = u / L * 256.0; int k = min(int(s), 255); float f = s - float(k);
      float y0 = ficusProfile[k], y1 = ficusProfile[k + 1];
      float slope = w * (y1 - y0) * 256.0 / L;
      d = (w * lerp(y0, y1, f) - v) / sqrt(1.0 + slope * slope);
    }
  }
  float cover = clamp(0.5 + d, 0.0, 1.0);
  if (cover <= 0.0) discard;
  int layer = int(i.a.y + 0.5);
  return float4(layer == 0 ? 1.0 - cover : 1.0, layer == 1 ? 1.0 - cover : 1.0, layer == 2 ? 1.0 - cover : 1.0, 1.0);
}
#endif
