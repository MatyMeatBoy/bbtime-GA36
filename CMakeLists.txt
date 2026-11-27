cmake_minimum_required(VERSION 3.28)
project(bbtime VERSION 0.12.4 LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 26)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_EXPORT_COMPILE_COMMANDS ON)

option(BBTIME_SANITIZE "Build with ASan/UBSan" OFF)
if(BBTIME_SANITIZE)
  add_compile_options(-fsanitize=address,undefined -fno-omit-frame-pointer)
  add_link_options(-fsanitize=address,undefined)
endif()
add_compile_options(-Wall -Wextra)

enable_testing()

# BBTIME_GA36: handheld build (GA36-MB A33 / Mali-400, later R36S RK3326): OpenGL ES 2 renderer, no Vulkan, no Qt
# launcher, no tests. platform/ga36/README.md.
option(BBTIME_GA36 "Handheld build: GLES2 renderer, game executable only" OFF)

# Ownership: each subdirectory owns its own CMakeLists.txt.
if(BBTIME_GA36)
  set(BB_EXCLUDE EXCLUDE_FROM_ALL)  # libraries only as the game needs them: no tests / dev tools in the handheld build
endif()
add_subdirectory(engine/core ${BB_EXCLUDE})    # bb::core  — formats, BZE, LZSS, importer lib (no GPU deps)
add_subdirectory(engine/audio ${BB_EXCLUDE})   # bb::audio — .xa IMA-ADPCM decode + OpenAL playback
add_subdirectory(engine/render ${BB_EXCLUDE})  # bb::render — SDL3 + OpenGL renderer
add_subdirectory(engine/game ${BB_EXCLUDE})    # bb::game — 30 Hz simulation: input, player, collision, camera, entities
if(BBTIME_GA36)
  add_library(bb_stb STATIC third_party/stb/stb_impl.c third_party/stb/stb_vorbis.c)
  target_include_directories(bb_stb PUBLIC third_party/stb)
  target_compile_options(bb_stb PRIVATE -w)
  add_library(bb_settings STATIC apps/bbtime/settings.cpp)
  target_include_directories(bb_settings PUBLIC apps/bbtime)
  add_subdirectory(apps/bbtime)
  add_executable(bbimport tools/bbimport.cpp)
  target_link_libraries(bbimport PRIVATE bb_core)
  return()
endif()
find_program(GLSLC glslc REQUIRED)
find_package(Vulkan REQUIRED)
add_subdirectory(third_party)       # FidelityFX FSR 3.1.4 (Vulkan backend)
add_subdirectory(engine/render_vk) # bb::render_vk — Vulkan backend (same interface as bb_render)
add_subdirectory(apps/launcher)  # Qt 6 launcher + signed updater
add_subdirectory(apps/bbtime)    # collection executable (game-select menu)
add_subdirectory(tools)          # CLI tools (bbimport, bzedump, ...)
add_subdirectory(tests)
