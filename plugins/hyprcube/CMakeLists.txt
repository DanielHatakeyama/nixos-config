cmake_minimum_required(VERSION 3.27)
project(hyprcube CXX)

set(CMAKE_CXX_STANDARD 26)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

find_package(PkgConfig REQUIRED)
pkg_check_modules(DEPS REQUIRED IMPORTED_TARGET hyprland pixman-1 libdrm libinput libudev pangocairo wayland-server xkbcommon)

# Set by default.nix: transition length, perspective depth, sound player and file.
set(CUBE_DURATION_MS 1400 CACHE STRING "Transition length in milliseconds")
set(CUBE_DEPTH 1.6 CACHE STRING "Camera distance in cube widths")
set(CUBE_PLAYER "" CACHE STRING "Audio player executable")
set(CUBE_SOUND "" CACHE STRING "Sound file played with each transition")
set(CUBE_FALLBACK_ANIMATION "workspaces, 1, 4, default, slide" CACHE STRING "Workspace animation restored while the cube is off")

add_library(hyprcube SHARED src/main.cpp)
target_link_libraries(hyprcube PRIVATE PkgConfig::DEPS)
target_compile_options(hyprcube PRIVATE -Wno-narrowing)
target_compile_definitions(hyprcube PRIVATE
  CUBE_DURATION_MS=${CUBE_DURATION_MS}
  CUBE_DEPTH=${CUBE_DEPTH}
  CUBE_PLAYER="${CUBE_PLAYER}"
  CUBE_SOUND="${CUBE_SOUND}"
  CUBE_FALLBACK_ANIMATION="${CUBE_FALLBACK_ANIMATION}")

install(TARGETS hyprcube LIBRARY DESTINATION lib)
