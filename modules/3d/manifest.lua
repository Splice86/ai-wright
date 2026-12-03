-- Machine-readable index of modules/3d, in the shape of modules/core/manifest.lua.
--
--   local Manifest = require("modules.3d.manifest")
--   for _, module in ipairs(Manifest.modules) do print(module.name, module.summary) end
--
-- Optional: a 3D game copies modules/3d beside modules/core. Dependencies without a prefix
-- are modules in this package; "core.x" is modules/core.
--- kind: "pure" (no love.*, no I/O), "adapter" (GPU, files, threads)
local Manifest = {}

Manifest.version = "0.1.0"
Manifest.audience = "3d"

Manifest.modules = {
  {
    name = "3d.math3d", path = "modules/3d/math3d.lua", kind = "pure", deterministic = true,
    summary = "3D arithmetic and the toolkit's conventions (Y up, -Z forward, metres, quaternion orientation): vec3 as numbers, mat4 as flat column-major tables, quat, directions from yaw and pitch.",
    entry = "math3d.vec3.*; math3d.mat4.new/multiply/compose/place/perspective/ortho/look_at/invert/project; math3d.quat.from_euler/multiply/rotate/slerp/look/to_euler; forward(yaw, pitch); yaw_pitch; plane_point",
    dependencies = { "none" }, tests = "modules/3d/tests/math3d_suite.lua",
  },
  {
    name = "3d.camera3d", path = "modules/3d/camera3d.lua", kind = "pure", deterministic = true,
    summary = "A 3D eye as arithmetic: position and quaternion orientation (or yaw/pitch, look_at, orbit), perspective or ortho, view and projection matrices, frustum culling, world to screen and picking rays. Never draws.",
    entry = "Camera3D.new(opts); set_position/set_rotation/set_angles/look_at/orbit/set_viewport; view/projection/view_projection; sees_sphere/sees_box; to_screen; ray; snapshot",
    dependencies = { "math3d" }, tests = "modules/3d/tests/camera3d_suite.lua",
  },
  {
    name = "3d.collide3d", path = "modules/3d/collide3d.lua", kind = "pure", deterministic = true,
    summary = "Solid 3D level geometry as convex brushes behind a grid, and one query: trace a box (or a ray) from A towards B. Walking, bullets, line of sight and fit tests are all traces.",
    entry = "Collide3D.new({cell=}); add_box; add_brush(planes); remove; move(id, dx, dy, dz); set_enabled; trace(s, e, half extents) -> fraction, normal, id, start_solid; ray; stuck; clear; snapshot/restore; Collide3D.ray_box/ray_sphere",
    dependencies = { "math3d" }, tests = "modules/3d/tests/collide3d_suite.lua",
  },
  {
    name = "3d.mover3d", path = "modules/3d/mover3d.lua", kind = "pure", deterministic = true,
    summary = "A character controller as one pure function: walk, friction, air control, gravity, jump, slide along walls, climb steps, follow slopes, crouch, climb walls and pull over the top, hang from a moving point, fly. The body is plain data; the level is anything with a trace.",
    entry = "Mover.new(opts) -> body; Mover.step(body, input, dt, world); Mover.eye(body) (eased over steps); Mover.box(body); Mover.DEFAULTS",
    dependencies = { "none (a world with :trace is passed in)" }, tests = "modules/3d/tests/mover3d_suite.lua",
  },
  {
    name = "3d.meshgen", path = "modules/3d/meshgen.lua", kind = "pure", deterministic = true,
    summary = "3D shapes as plain arrays: quads, boxes, planes, cylinders, cones, spheres, any convex solid from its planes; colour, world-tiled texture coordinates, append and transform. Placeholder art and generated geometry with no files.",
    entry = "MeshGen.new(); color; vertex/triangle/quad; box; plane; cylinder; sphere; tube(points, radius); convex(planes); append(other, matrix); transform; simplified(cell); bounds; vertices/indices/count",
    dependencies = { "math3d" }, tests = "modules/3d/tests/meshgen_suite.lua",
  },
  {
    name = "3d.level3d", path = "modules/3d/level3d.lua", kind = "pure", deterministic = true,
    summary = "A 3D level from a text map: walls, floors and ceilings at any height, stairs, open sky, low crawlways, extra solids; gives geometry per material, collision solids, spawns and lights that agree with each other. With an origin and edge = false it is a building standing in open land, with outer walls, doorways out and a roof to stand on.",
    entry = "Level3D.build(data, {world=, geometry=}) -> level { geometry, materials, spawns, lights, cells }; cell_at; center; floor_at; walk_cost(level, step) for pathfind",
    dependencies = { "meshgen", "math3d", "collide3d (passed in)" }, tests = "modules/3d/tests/level3d_suite.lua",
  },
  {
    name = "3d.scene3d", path = "modules/3d/scene3d.lua", kind = "pure", deterministic = true,
    summary = "One frame of a 3D world as data: meshes at places, camera-facing sprites, point lights, a held viewmodel, debug lines, and the sun, fog and sky; culling; assertable with no window.",
    entry = "Scene3D.new(); set_environment; clear; set_camera; mesh/billboard/light/line/viewmodel; cull; count/list/find; nearest_lights; stats",
    dependencies = { "math3d", "camera3d (passed in)" }, tests = "modules/3d/tests/scene3d_suite.lua",
  },
  {
    name = "3d.nav3d", path = "modules/3d/nav3d.lua", kind = "pure", deterministic = true,
    summary = "Where a body can stand and the way between two places, on any ground with a trace (brushes, voxels, open land, or all combined): several floors per column for caves, one-way drops, partial rebuild when the ground changes, A* with a node budget.",
    entry = "Nav3D.new({world=, cell=, radius=, height=, step=, drop=}); build(min, max); rebuild(min, max); find(a, b, {max_nodes=}) -> path | nil, why; nearest; size; version",
    dependencies = { "core.heap", "a world with :trace (passed in)" }, tests = "modules/3d/tests/nav3d_suite.lua",
  },
  {
    name = "3d.platforms3d", path = "modules/3d/platforms3d.lua", kind = "pure", deterministic = true,
    summary = "Doors, lifts and moving platforms as solids of a collide3d world: open, close, loop with waits; whoever stands on one is carried, and one does not move into a body in its way.",
    entry = "Platforms3D.new({world=, which=}); add(name, solid_id, {to=, speed=, mode=, wait=}); open/close/toggle; update(dt, bodies); state; at; snapshot/restore",
    dependencies = { "collide3d (passed in)" }, tests = "modules/3d/tests/platforms3d_suite.lua",
  },
  {
    name = "3d.zones3d", path = "modules/3d/zones3d.lua", kind = "pure", deterministic = true,
    summary = "Trigger volumes: box and sphere zones that report which things entered and left each tick, in a fixed order; who is inside; which zones hold a point.",
    entry = "Zones3D.new(); box(id, min, max, data); sphere(id, x, y, z, r, data); update(things) -> events; inside(id); at(x, y, z); remove; snapshot/restore",
    dependencies = { "none" }, tests = "modules/3d/tests/nav3d_suite.lua",
  },
  {
    name = "3d.terrain3d", path = "modules/3d/terrain3d.lua", kind = "pure", deterministic = true,
    summary = "Large open land from a height function: chunks built as meshes around the viewer at a detail that halves with distance, skirts to hide the joins, streaming as the viewer moves, culling, and the same trace as every other ground so characters walk on it cheaply.",
    entry = "Terrain3D.new({height=, size=, chunk=, radius=, detail=, color=}); update(x, z, {max=}) -> { add, remove, pending }; build(chunk) -> geometry; draw(scene); add_hole(x0, z0, x1, z1) for voxel caves; height; normal; trace/ray/clear; unstick; lod_at",
    dependencies = { "meshgen", "scene3d (passed in)" }, tests = "modules/3d/tests/terrain3d_suite.lua",
  },
  {
    name = "3d.verlet", path = "modules/3d/verlet.lua", kind = "pure", deterministic = true,
    summary = "Points joined by fixed-length links: ropes, chains, rope bridges. Gravity, damping, pins, shoves, heavy weights, tethers that stop stretch, and collision with any world that has a trace.",
    entry = "Verlet.new({gravity=, damping=, iterations=}); point; link; rope(a, b, segments, opts); tether; step(dt, world); position; push; move; pin/unpin; nearest; along(rope, distance); snapshot/restore",
    dependencies = { "none (a world with :trace is passed in)" }, tests = "modules/3d/tests/verlet_suite.lua",
  },
  {
    name = "3d.particles3d", path = "modules/3d/particles3d.lua", kind = "pure", deterministic = true,
    summary = "Particle effects in 3D as data: bursts and steady emitters, life, speed, spread, gravity, drag, size and colour over life; flat arrays, an injected random source, a cap; drawn into a scene3d as camera-facing sprites.",
    entry = "Particles3D.new({rng=, max=}); define(name, spec); burst(name, x, y, z, {direction=, count=}); emitter(name, x, y, z, {rate=}); update(dt); draw(scene); count; clear",
    dependencies = { "core.rng", "scene3d (passed in)" }, tests = "modules/3d/tests/particles3d_suite.lua",
  },
  {
    name = "3d.voxel", path = "modules/3d/voxel.lua", kind = "pure", deterministic = true,
    summary = "Terrain as a field of density and material: a generator function plus recorded edits (dig, fill), sparse chunks, dirty tracking, a pure 3D noise, and the same trace as collide3d so characters walk on it. Voxel.combine joins it with a level of brushes.",
    entry = "Voxel.new({size=, min=, max=, generator=, edits=, crumble=}); dig/fill; add_box/add_brush/cut_box/cut_brush; density; normal; trace/ray/clear; unstick; take_dirty; all_chunks; update(x, y, z, radius) to stream a field with no edges; edits; Voxel.noise3; Voxel.height(fn); Voxel.combine({worlds})",
    dependencies = { "none" }, tests = "modules/3d/tests/voxel_suite.lua",
  },
  {
    name = "3d.voxelmesh", path = "modules/3d/voxelmesh.lua", kind = "pure", deterministic = true,
    summary = "The smooth surface of a voxel chunk as meshgen geometry (surface nets): vertices where the surface crosses, smooth normals, colour by material, seamless between chunks.",
    entry = "VoxelMesh.build(field, cx, cy, cz, {palette=, tile=, into=}) -> geometry; VoxelMesh.id(prefix, chunk)",
    dependencies = { "voxel (passed in)", "meshgen" }, tests = "modules/3d/tests/voxel_suite.lua",
  },
  {
    name = "3d.obj", path = "modules/3d/obj.lua", kind = "pure", deterministic = true,
    summary = "Reads a Wavefront .obj model from its text into meshgen geometry, one part per material; errors name the line. 3d.models loads assets/models/*.obj with it.",
    entry = "Obj.parse(text, {scale=, flip_v=}) -> { parts = { { material, geometry } }, bounds, radius, triangles } | nil, why",
    dependencies = { "meshgen", "math3d" }, tests = "modules/3d/tests/obj_suite.lua",
  },
  {
    name = "3d.gltf", path = "modules/3d/gltf.lua", kind = "pure", deterministic = true,
    summary = "Reads glTF 2.0 (.gltf and .glb) into parts by node and material, the node tree and its animations; pose(model, clip, time) gives every node's matrix at a moment. Rigid parts animate, and skins (one mesh bent by up to 48 bones) are read with their weights and bent on the GPU.",
    entry = "Gltf.parse(text, {read=, scale=}) -> model { parts, nodes, animations, rest, skinned } | nil, why; Gltf.pose(model, name, time, out, {once=}); Gltf.skin(model, index, pose, out); Gltf.animations(model)",
    dependencies = { "core.json", "meshgen", "math3d" }, tests = "modules/3d/tests/gltf_suite.lua",
  },
  {
    name = "3d.shaders3d", path = "modules/3d/shaders3d.lua", kind = "pure", deterministic = true,
    summary = "The GLSL render3d draws with, as data: lit (sun, shadow map, point lights, fog, alpha test), depth and sky programs, built for what the GPU supports.",
    entry = "Shaders3D.build(name, {glsl3=, shadows=, max_lights=}); Shaders3D.names()",
    dependencies = { "none" }, tests = "modules/3d/tests/render3d_suite.lua",
  },
  {
    name = "3d.mesh3d", path = "modules/3d/mesh3d.lua", kind = "adapter", deterministic = true,
    summary = "A meshgen builder as a LÖVE Mesh: one vertex format, vertices packed through FFI where the JIT runs (20x faster), tables otherwise.",
    entry = "Mesh3D.new(geometry, {usage=}) -> Mesh; Mesh3D.pack(geometry); Mesh3D.FORMAT",
    dependencies = { "meshgen", "love.graphics", "love.data" }, tests = "modules/3d/tests/render3d_suite.lua",
  },
  {
    name = "3d.meshjobs", path = "modules/3d/meshjobs.lua", kind = "adapter", deterministic = true,
    summary = "Builds terrain tiles and voxel chunks on worker threads (through jobs): the ground is named as a module function that returns the height or generator function, and the result is packed vertex data. Ready-made sources: hills, ground.",
    entry = "jobs:run('modules.3d.meshjobs', 'terrain' | 'voxel', {source={module=, fn=, params=}, ...}); Mesh3D.from_packed(job.result); MeshJobs.hills(params); MeshJobs.ground(params)",
    dependencies = { "terrain3d", "voxel", "voxelmesh", "mesh3d", "love.data" }, tests = "modules/3d/tests/meshjobs_suite.lua",
  },
  {
    name = "3d.render3d", path = "modules/3d/render3d.lua", kind = "adapter", deterministic = true,
    summary = "Draws a scene3d with love.graphics into any rectangle: sun with a real-time shadow map, point lights (two a frame casting shadows, each mesh drawn only into the cube faces it can be seen through), distance and height fog, optional ambient occlusion, sky, skinned and posed models, triplanar ground, textured meshes, alpha-tested and blended sprites, a viewmodel pass; placeholders for missing art; MSAA and a low-resolution retro mode; a fallback without shadows.",
    entry = "Render3D.new({assets=, sheets=, shadows=, torch=, ao=, msaa=, pixel_scale=, filter=}); textures and models by id from assets; set_mesh(id, geometry, {texture=, lod={distances}}) for built geometry, with coarser copies by distance; draw(scene, x, y, w, h) -> stats; render(scene, w, h) -> Canvas; release; Render3D.capabilities()",
    dependencies = { "scene3d", "core.assets", "core.sheet", "mesh3d", "shaders3d", "meshgen", "love.graphics" }, tests = "modules/3d/tests/render3d_suite.lua",
  },
  {
    name = "3d.models", path = "modules/3d/models.lua", kind = "adapter", deterministic = true,
    summary = "The core assets' loader for the model kind: .obj and glTF files read into geometry by id, with no window.",
    entry = "Assets.new({loaders = Models.loaders()}); Models.loader() -> fn | nil",
    dependencies = { "core.assets", "obj", "gltf", "love.filesystem" }, tests = "modules/3d/tests/obj_suite.lua",
  },
}

Manifest.by_name = {}
for _, module in ipairs(Manifest.modules) do Manifest.by_name[module.name] = module end

function Manifest.get(name) return Manifest.by_name[name] end

return Manifest
