-- shaders3d: the GLSL that `modules.3d.render3d` draws with, as data.
--
-- Kept apart from the renderer so the two can change separately, and so the source can be
-- read, tested for what it declares, and (later) extended with more material features
-- without touching the code that drives it.
--
--   local Shaders3D = require("modules.3d.shaders3d")
--   local source = Shaders3D.build("lit", { glsl3 = true, shadows = true, max_lights = 8 })
--   local shader = graphics.newShader(source)          -- LÖVE's graphics module
--
-- Five programs:
--   "lit"    meshes and billboards: texture x colour, a sun with an optional shadow map,
--            point lights (two of them with shadows), ambient, distance and height fog,
--            alpha test, an emissive amount, triplanar texturing.
--   "depth"  what the shadow map is drawn with (alpha-tested, so sprites cast their shape).
--   "sky"    a gradient from horizon to zenith with a sun disc, drawn behind everything.
--   "range"  what a shadow-casting point light is drawn with: how far it sees each way.
--   "ao"     ambient occlusion from the depth buffer, applied as the picture is put on screen.
--
-- The programs that draw meshes share a skinning chunk: a vertex with joints and weights
-- (`Mesh3D.SKINNED_FORMAT`) is moved by a blend of up to four of `uJoints`, at most
-- `Shaders3D.MAX_JOINTS` (48) bones a mesh, when `uSkinned` is 1.
--
-- Two things about LÖVE that this code owns, so nothing else has to know them:
--   * LÖVE's own projection is bypassed (we supply ours), so a frame drawn into a Canvas
--     comes out upside down unless clip-space Y is flipped: `uFlipY`.
--   * A depth Canvas sampled with a compare mode gives the reverse of OpenGL's sense in
--     LÖVE 11, so the renderer asks for "gequal" where GL would say "lequal".
--
-- Boundaries: pure data and string building. No LÖVE.
local Shaders3D = {}

Shaders3D.MAX_LIGHTS = 8

Shaders3D.MAX_JOINTS = 48

-- Skinning, shared by every program that draws meshes: a vertex is moved by a blend of
-- the bones it follows.
local SKIN = [[
uniform float uSkinned;
uniform mat4 uJoints[MAX_JOINTS];
#ifdef VERTEX
attribute vec4 VertexJoints;
attribute vec4 VertexWeights;
mat4 skin_matrix() {
  if (uSkinned < 0.5) return mat4(1.0);
  return VertexWeights.x * uJoints[int(VertexJoints.x + 0.5)] + VertexWeights.y * uJoints[int(VertexJoints.y + 0.5)]
    + VertexWeights.z * uJoints[int(VertexJoints.z + 0.5)] + VertexWeights.w * uJoints[int(VertexJoints.w + 0.5)];
}
#endif
]]

local LIT = [[
uniform mat4 uViewProj;
uniform mat4 uModel;
uniform float uFlipY;
uniform vec4 uUV;                 // offset xy, scale zw: which part of the texture
varying vec3 vWorld;
varying vec3 vNormal;
uniform vec3 uSunDir;              // towards the sun
#ifdef SHADOWS
uniform mat4 uLightVP;
uniform float uNormalBias;
uniform float uShadowPush;        // metres towards the sun: a sprite must not sit in its own shadow
varying vec4 vShadow;
#endif

#ifdef VERTEX
attribute vec3 VertexNormal;
vec4 position(mat4 unused, vec4 vertex) {
  mat4 skin = skin_matrix();
  vec4 world = uModel * (skin * vec4(vertex.xyz, 1.0));
  vWorld = world.xyz;
  vNormal = mat3(uModel) * (mat3(skin) * VertexNormal);
  VaryingTexCoord.xy = uUV.xy + VaryingTexCoord.xy * uUV.zw;
#ifdef SHADOWS
  vShadow = uLightVP * vec4(world.xyz + normalize(vNormal) * uNormalBias + uSunDir * uShadowPush, 1.0);
#endif
  vec4 clip = uViewProj * world;
  clip.y *= uFlipY;
  return clip;
}
#endif

#ifdef PIXEL
uniform vec3 uCamera;
uniform vec3 uAmbient;
uniform vec3 uSunColor;
uniform vec4 uLightPos[MAX_LIGHTS];     // xyz, radius
uniform vec3 uLightColor[MAX_LIGHTS];
uniform float uLightCount;
uniform vec4 uFog;                // near, far, amount (0 = off)
uniform vec3 uFogColor;
uniform vec2 uFogHeight;          // base altitude, how fast it thins above that (0 = the same at every height)
#ifdef TORCH
uniform CubeImage uTorchMap;      // how far a shadow-casting light sees in every direction, as a share of its radius
uniform CubeImage uTorchMap2;     // and a second one
uniform float uTorchIndex;        // which lights those are (-1: none)
uniform float uTorchIndex2;
#endif
uniform float uWrap;              // 0: lit by facing; 1: lit from every side (sprites)
uniform float uEmissive;          // 0..1: how much it ignores the lighting
uniform float uAlphaTest;
uniform float uTriplanar;         // > 0: texture by world position from three sides, this many repeats a metre
#ifdef SHADOWS
uniform sampler2DShadow uShadowMap;
uniform float uShadowOn;
uniform float uShadowTexel;
uniform float uShadowBias;        // in depth units: a few centimetres of the light's range
#endif

#ifdef TORCH
// How much of a shadow-casting light reaches here: in its shadow when something nearer to
// it lies the same way. Four taps round the direction soften the edge.
float torch_lit(CubeImage map, vec3 away, float mine, float range) {
  vec3 side = normalize(cross(away, vec3(0.31, 0.83, 0.47))) * range * 0.012;
  vec3 up = normalize(cross(away, side)) * range * 0.012;
  float lit = step(mine - 0.03, Texel(map, away + side).r) + step(mine - 0.03, Texel(map, away - side).r)
    + step(mine - 0.03, Texel(map, away + up).r) + step(mine - 0.03, Texel(map, away - up).r);
  return lit * 0.25;
}
#endif

vec4 effect(vec4 color, Image tex, vec2 uv, vec2 screen) {
  vec3 n = normalize(vNormal);
  if (!gl_FrontFacing) n = -n;
  vec4 albedo;
  if (uTriplanar > 0.0) {
    // ground with no texture coordinates of its own (voxels, cliffs): the texture is laid on
    // from above and from both sides, and each takes over where the surface faces it
    vec3 w = pow(abs(n), vec3(4.0));
    w /= (w.x + w.y + w.z);
    vec3 p = vWorld * uTriplanar;
    albedo = (Texel(tex, p.zy) * w.x + Texel(tex, p.xz) * w.y + Texel(tex, p.xy) * w.z) * color;
  } else {
    albedo = Texel(tex, uv) * color;
  }
  if (albedo.a < uAlphaTest) discard;

  float facing = mix(max(dot(n, uSunDir), 0.0), 0.75, uWrap);
  float lit = 1.0;
#ifdef SHADOWS
  if (uShadowOn > 0.5 && facing > 0.0) {
    vec3 p = vShadow.xyz / vShadow.w * 0.5 + 0.5;
    if (p.x > 0.0 && p.x < 1.0 && p.y > 0.0 && p.y < 1.0 && p.z < 1.0) {
      float sum = 0.0;
      for (int y = -1; y <= 1; y++)
        for (int x = -1; x <= 1; x++)
          sum += texture(uShadowMap, vec3(p.xy + vec2(float(x), float(y)) * uShadowTexel, p.z - uShadowBias));
      lit = sum / 9.0;
    }
  }
#endif
  vec3 light = uAmbient * (0.8 + 0.2 * n.y) + uSunColor * facing * lit;
  for (int i = 0; i < MAX_LIGHTS; i++) {
    if (float(i) >= uLightCount) break;
    vec3 to = uLightPos[i].xyz - vWorld;
    float range = length(to);
    float reach = clamp(1.0 - range / uLightPos[i].w, 0.0, 1.0);
    float towards = mix(max(dot(n, to / max(range, 0.0001)), 0.0), 0.75, uWrap);
#ifdef TORCH
    if (reach > 0.0) {
      if (float(i) == uTorchIndex) reach *= torch_lit(uTorchMap, -to, range / uLightPos[i].w, range);
      else if (float(i) == uTorchIndex2) reach *= torch_lit(uTorchMap2, -to, range / uLightPos[i].w, range);
    }
#endif
    light += uLightColor[i] * (reach * reach * towards);
  }
  vec3 rgb = albedo.rgb * mix(light, vec3(1.0), uEmissive);
  float fog = clamp((length(uCamera - vWorld) - uFog.x) / max(uFog.y - uFog.x, 0.0001), 0.0, 1.0) * uFog.z;
  if (uFogHeight.y > 0.0) fog *= clamp(exp(-(vWorld.y - uFogHeight.x) * uFogHeight.y), 0.0, 1.0);
  return vec4(mix(rgb, uFogColor, fog), albedo.a);
}
#endif
]]

local DEPTH = [[
uniform mat4 uViewProj;
uniform mat4 uModel;
uniform vec4 uUV;
uniform float uAlphaTest;
#ifdef VERTEX
vec4 position(mat4 unused, vec4 vertex) {
  VaryingTexCoord.xy = uUV.xy + VaryingTexCoord.xy * uUV.zw;
  return uViewProj * (uModel * (skin_matrix() * vec4(vertex.xyz, 1.0)));     // no flip: a shadow map is only ever sampled
}
#endif
#ifdef PIXEL
vec4 effect(vec4 color, Image tex, vec2 uv, vec2 screen) {
  if (Texel(tex, uv).a * color.a < uAlphaTest) discard;
  return vec4(1.0);
}
#endif
]]

local SKY = [[
uniform vec3 uForward;
uniform vec3 uRight;              // scaled by tan(fov / 2) * aspect
uniform vec3 uUp;                 // scaled by tan(fov / 2)
uniform vec2 uSize;
uniform vec3 uTop;
uniform vec3 uHorizon;
uniform vec3 uSunDir;
uniform vec3 uSunColor;
#ifdef PIXEL
vec4 effect(vec4 color, Image tex, vec2 uv, vec2 screen) {
  vec2 ndc = vec2(screen.x / uSize.x * 2.0 - 1.0, 1.0 - screen.y / uSize.y * 2.0);
  vec3 dir = normalize(uForward + uRight * ndc.x + uUp * ndc.y);
  vec3 sky = mix(uHorizon, uTop, pow(clamp(dir.y, 0.0, 1.0), 0.55));
  sky = mix(sky, uHorizon * 0.55, clamp(-dir.y * 3.0, 0.0, 1.0));           // below the horizon
  sky += uSunColor * pow(max(dot(dir, uSunDir), 0.0), 700.0);
  return vec4(sky, 1.0);
}
#endif
]]

local RANGE = [[
uniform mat4 uViewProj;
uniform mat4 uModel;
uniform vec4 uLight;              // the light: xyz, radius
uniform vec4 uUV;
uniform float uAlphaTest;         // for sprites: only the picture casts, not its rectangle
varying vec3 vWorld;
#ifdef VERTEX
vec4 position(mat4 unused, vec4 vertex) {
  vec4 world = uModel * (skin_matrix() * vec4(vertex.xyz, 1.0));
  vWorld = world.xyz;
  VaryingTexCoord.xy = uUV.xy + VaryingTexCoord.xy * uUV.zw;
  return uViewProj * world;
}
#endif
#ifdef PIXEL
vec4 effect(vec4 color, Image tex, vec2 uv, vec2 screen) {
  if (Texel(tex, uv).a * color.a < uAlphaTest) discard;
  return vec4(length(vWorld - uLight.xyz) / uLight.w, 0.0, 0.0, 1.0);
}
#endif
]]

-- Ambient occlusion from the depth buffer, applied as the picture is put on screen:
-- places that nearby geometry crowds (corners, the foot of a wall, under a ledge) are
-- darkened. Each sample is compared with where the surface's own slope would be, so a
-- floor seen at an angle does not shade itself.
local AO = [[
uniform Image uDepth;
uniform vec2 uPlanes;             // near, far
uniform vec2 uProject;            // tan(fov / 2) * aspect, tan(fov / 2)
uniform vec2 uTexel;              // one pixel, in texture coordinates
uniform float uRadius;            // metres
uniform float uStrength;
#ifdef PIXEL
float eye_depth(vec2 uv) {
  float z = Texel(uDepth, uv).r * 2.0 - 1.0;
  return 2.0 * uPlanes.x * uPlanes.y / (uPlanes.y + uPlanes.x - z * (uPlanes.y - uPlanes.x));
}
vec4 effect(vec4 color, Image tex, vec2 uv, vec2 screen) {
  vec3 picture = Texel(tex, uv).rgb;
  float here = eye_depth(uv);
  if (here > uPlanes.y * 0.97) return vec4(picture, 1.0);                 // the sky
  vec2 slope = vec2(eye_depth(uv + vec2(uTexel.x, 0.0)) - eye_depth(uv - vec2(uTexel.x, 0.0)),
                    eye_depth(uv + vec2(0.0, uTexel.y)) - eye_depth(uv - vec2(0.0, uTexel.y))) * 0.5;
  vec2 reach = uRadius / (here * uProject) * 0.5;                          // the radius, in texture coordinates
  float crowd = 0.0;
  // each pixel turns the pattern by its own amount: grain instead of bands
  float spin = fract(sin(dot(screen, vec2(12.9898, 78.233))) * 43758.5453) * 6.2832;
  for (int i = 0; i < 12; i++) {
    float turn = float(i) * 2.39996 + spin;                               // the golden angle: an even spiral
    vec2 offset = vec2(cos(turn), sin(turn)) * (float(i) + 0.5) / 12.0 * reach;
    float expected = here + dot(offset / uTexel, slope);                  // where this surface would be there
    float nearer = expected - eye_depth(uv + offset);                     // > 0: something stands in front of it
    crowd += smoothstep(0.02, 0.15, nearer) * (1.0 - smoothstep(uRadius, uRadius * 2.0, nearer));
  }
  return vec4(picture * (1.0 - uStrength * crowd / 12.0), 1.0);
}
#endif
]]

local SOURCES = { lit = LIT, depth = DEPTH, sky = SKY, range = RANGE, ao = AO }

--- The names of the programs: "ao", "depth", "lit", "range", "sky".
function Shaders3D.names()
  return { "ao", "depth", "lit", "range", "sky" }
end

--- Source for a program. opts.glsl3 (use GLSL 3: needed for shadows), opts.shadows,
--- opts.max_lights (default 8).
function Shaders3D.build(name, opts)
  opts = opts or {}
  local body = SOURCES[name]
  if not body then error("Shaders3D.build: no program named '" .. tostring(name) .. "' (depth, lit, range, sky)", 2) end
  local lines = {}
  if opts.glsl3 then lines[#lines + 1] = "#pragma language glsl3" end
  if opts.shadows and opts.glsl3 then lines[#lines + 1] = "#define SHADOWS 1" end
  if opts.torch then lines[#lines + 1] = "#define TORCH 1" end
  lines[#lines + 1] = "#define MAX_LIGHTS " .. tostring(opts.max_lights or Shaders3D.MAX_LIGHTS)
  lines[#lines + 1] = "#define MAX_JOINTS " .. tostring(Shaders3D.MAX_JOINTS)
  if name ~= "sky" and name ~= "ao" then lines[#lines + 1] = SKIN end
  lines[#lines + 1] = body
  return table.concat(lines, "\n")
end

return Shaders3D
