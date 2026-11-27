find_package(Freetype REQUIRED)  # TB front end text (Brady Bunch TTF), tb_front.cpp
add_executable(bbtime main.cpp level_hook.cpp music.cpp play.cpp tb_front.cpp)
target_compile_definitions(bbtime PRIVATE BBTIME_VERSION="${PROJECT_VERSION}")
if(BBTIME_GA36)
  target_link_libraries(bbtime PRIVATE bb_render bb_audio bb_settings bb_game Freetype::Freetype)
  target_compile_definitions(bbtime PRIVATE BBTIME_NO_VULKAN BBTIME_GA36)
  return()
endif()
target_link_libraries(bbtime PRIVATE bb_render bb_render_vk bb_audio bb_settings bb_game Freetype::Freetype)

add_executable(test_fixed_step test_fixed_step.cpp)
target_compile_options(test_fixed_step PRIVATE -UNDEBUG)
add_test(NAME bbtime.fixed_step COMMAND test_fixed_step)
