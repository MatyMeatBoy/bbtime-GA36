# bbtime PC (Linux x86_64): build and performance notes

`build.sh` builds the desktop game in the Debian trixie chroot of the handheld ports (amd64 g++-14, CMake, Vulkan,
Qt 6 from apt; SDL 3.4 from ReKHCoM's amd64 build). `prof.sh "GAME DIR" LEVEL original|enhanced FRAMES` runs it
offscreen (Mesa llvmpipe) with `BBTIME_PROFILE=1`: draw counts and CPU phases are meaningful there, GPU times are not.

## What the GA36 work brought to the OpenGL renderer

| level | mode | draws before | after batching | after texture arrays |
|---|---|---|---|---|
| LS01 | original | 526 | ~185 | ~135 |
| L05A1 | original | ~1200 | ~490 | ~240 |
| L05A1 | enhanced | ~1900 | ~780 | ~540 |

- Opaque / alpha-tested meshes sorted by GL state at upload; consecutive draws with one state go out as one
  `glMultiDrawElementsBaseVertex`, and a state (uniform, bind, blend) is only sent where it changes.
- Translucent layer (bugs.exe per-triangle order): fog range per vertex (`aFogLayer.x`, factor computed in the vertex
  shader), back faces of one-sided triangles dropped on the CPU, and the sorted triangles copied each frame into one
  vertex stream drawn with `glDrawArrays` (scene and actor triangles no longer split it).
- Texture arrays: scene textures of one size (2+) are also layers of a `GL_TEXTURE_2D_ARRAY` (mipmaps, REPEAT per
  layer: same sampling), the layer per vertex (`aFogLayer.y`); texture switches between them no longer split batches.
- Texture bleed (transparent texels coloured from their neighbours) runs on every core at level load.
- Debug switches: `BBTIME_NOSORT`, `BBTIME_GPUCULL`, `BBTIME_NOARRAY`.

CPU per frame outside the renderer is small on a PC (tick ~0.1–0.5 ms, actor posing ~0.6–1.5 ms), so splitting it
over more cores would not lower the frame time measurably. The Vulkan renderer is unchanged.

## On a real GPU (RTX 4060 Laptop through WSLg, `gpu-host.sh`)

`gpu-host.sh` runs the chroot build on the WSL host with WSLg's Mesa d3d12 driver (OpenGL 4.2 on D3D12), 1280x960:

| level | mode | scene (GL renderer CPU) | game frame (tick + pose + draw) | present |
|---|---|---|---|---|
| L05A1 | original | 0.4-0.7 ms, ~100 draws | 2.3-3.5 ms | 23-26 ms |
| L05A1 | enhanced | 1.8 ms, ~520 draws | ~3.3 ms | ~22 ms |

The game's own work per frame is a few ms; what is left is WSLg's window presentation (RDP-style copy of every
frame), which a native Linux desktop does not have. More threads or a Vulkan rework would not change what a player
sees on a PC, so the PC work stops here.
