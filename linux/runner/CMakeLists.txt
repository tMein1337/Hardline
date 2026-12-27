cmake_minimum_required(VERSION 3.13)
project(runner LANGUAGES CXX)

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
# Any new source files that you add to the application should be added here.
add_executable(${BINARY_NAME}
  "chat_windows.cc"
  "main.cc"
  "my_application.cc"
  "overlay_bridge.cc"
  "overlay_window.cc"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
)

# Apply the standard set of build settings. This can be removed for applications
# that need different build settings.
apply_standard_settings(${BINARY_NAME})

# Add preprocessor definitions for the application ID.
add_definitions(-DAPPLICATION_ID="${APPLICATION_ID}")

# Add dependency libraries. Add any application-specific dependencies here.
target_link_libraries(${BINARY_NAME} PRIVATE flutter)
target_link_libraries(${BINARY_NAME} PRIVATE PkgConfig::GTK)

target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")

# The call overlay (overlay_window.h). Xlib for the X11 parts: GDK uses it,
# but does not pass it on to what links against GDK.
pkg_check_modules(X11 REQUIRED IMPORTED_TARGET x11)
target_link_libraries(${BINARY_NAME} PRIVATE PkgConfig::X11)

# XRes tells which process made a window, as the host numbers it, where
# _NET_WM_PID has a sandbox's own number. Optional: without it the
# overlay falls back to _NET_WM_PID, which is right outside sandboxes.
pkg_check_modules(XRES IMPORTED_TARGET xres)
if(XRES_FOUND)
  target_link_libraries(${BINARY_NAME} PRIVATE PkgConfig::XRES)
  target_compile_definitions(${BINARY_NAME} PRIVATE HARDLINE_XRES)
endif()

# XInput 2 reports mouse buttons pressed in other programs, for the hotkeys
# bound to one. Optional: without it those are refused, and keys still work.
pkg_check_modules(XINPUT IMPORTED_TARGET xi)
if(XINPUT_FOUND)
  target_link_libraries(${BINARY_NAME} PRIVATE PkgConfig::XINPUT)
  target_compile_definitions(${BINARY_NAME} PRIVATE HARDLINE_XINPUT)
endif()

# Layer shell puts the overlay above everything on Wayland. Optional: without
# it the app still builds, and says on Wayland that the overlay is
# unavailable, as it does on compositors that have no layer shell.
pkg_check_modules(GTK_LAYER_SHELL IMPORTED_TARGET gtk-layer-shell-0)
if(GTK_LAYER_SHELL_FOUND)
  target_link_libraries(${BINARY_NAME} PRIVATE PkgConfig::GTK_LAYER_SHELL)
  target_compile_definitions(${BINARY_NAME} PRIVATE HARDLINE_LAYER_SHELL)
else()
  message(WARNING "gtk-layer-shell not found: no call overlay on Wayland.")
endif()
