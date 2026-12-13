# Project-level configuration.
cmake_minimum_required(VERSION 3.13)
project(runner LANGUAGES CXX)

# The name of the executable created for the application. Change this to change
# the on-disk name of your application.
set(BINARY_NAME "lancloud")
# The unique GTK application identifier for this application. See:
# https://wiki.gnome.org/HowDoI/ChooseApplicationID
set(APPLICATION_ID "com.lancloud.lancloud")

# Explicitly opt in to modern CMake behaviors to avoid warnings with recent
# versions of CMake.
cmake_policy(SET CMP0063 NEW)

# Load bundled libraries from the lib/ directory relative to the binary.
set(CMAKE_INSTALL_RPATH "$ORIGIN/lib")

# Root filesystem for cross-building.
if(FLUTTER_TARGET_PLATFORM_SYSROOT)
  set(CMAKE_SYSROOT ${FLUTTER_TARGET_PLATFORM_SYSROOT})
  set(CMAKE_FIND_ROOT_PATH ${CMAKE_SYSROOT})
  set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
  set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE ONLY)
  set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
  set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
endif()

# Define build configuration options.
if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
  set(CMAKE_BUILD_TYPE "Debug" CACHE
    STRING "Flutter build mode" FORCE)
  set_property(CACHE CMAKE_BUILD_TYPE PROPERTY STRINGS
    "Debug" "Profile" "Release")
endif()

# Compilation settings that should be applied to most targets.
#
# Be cautious about adding new options here, as plugins use this function by
# default. In most cases, you should add new options to specific targets instead
# of modifying this function.
function(APPLY_STANDARD_SETTINGS TARGET)
  target_compile_features(${TARGET} PUBLIC cxx_std_14)
  target_compile_options(${TARGET} PRIVATE -Wall -Werror)
  target_compile_options(${TARGET} PRIVATE "$<$<NOT:$<CONFIG:Debug>>:-O3>")
  target_compile_definitions(${TARGET} PRIVATE "$<$<NOT:$<CONFIG:Debug>>:NDEBUG>")
endfunction()

# Flutter library and tool build rules.
set(FLUTTER_MANAGED_DIR "${CMAKE_CURRENT_SOURCE_DIR}/flutter")
add_subdirectory(${FLUTTER_MANAGED_DIR})

# System-level dependencies.
find_package(PkgConfig REQUIRED)
pkg_check_modules(GTK REQUIRED IMPORTED_TARGET gtk+-3.0)
pkg_check_modules(POLKIT REQUIRED IMPORTED_TARGET polkit-gobject-1)

# Application build; see runner/CMakeLists.txt.
add_subdirectory("runner")

# Run the Flutter tool portions of the build. This must not be removed.
add_dependencies(${BINARY_NAME} flutter_assemble)

# Only the install-generated bundle's copy of the executable will launch
# correctly, since the resources must in the right relative locations. To avoid
# people trying to run the unbundled copy, put it in a subdirectory instead of
# the default top-level location.
set_target_properties(${BINARY_NAME}
  PROPERTIES
  RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/intermediates_do_not_run"
)


# Generated plugin build rules, which manage building the plugins and adding
# them to the application.
include(flutter/generated_plugins.cmake)


# === Installation ===
# By default, "installing" just makes a relocatable bundle in the build
# directory.
set(BUILD_BUNDLE_DIR "${PROJECT_BINARY_DIR}/bundle")
# CMake 4.x 在部分 Linux 发行版上不再把默认前缀标记为 initialized；
# 显式固定到 bundle，避免尝试安装到 /usr/local。
set(CMAKE_INSTALL_PREFIX "${BUILD_BUNDLE_DIR}" CACHE PATH "..." FORCE)

# Start with a clean build bundle directory every time.
install(CODE "
  file(REMOVE_RECURSE \"${BUILD_BUNDLE_DIR}/\")
  " COMPONENT Runtime)

set(INSTALL_BUNDLE_DATA_DIR "${CMAKE_INSTALL_PREFIX}/data")
set(INSTALL_BUNDLE_LIB_DIR "${CMAKE_INSTALL_PREFIX}/lib")
set(INSTALL_BUNDLE_SHARE_DIR "${CMAKE_INSTALL_PREFIX}/share")
set(INSTALL_BUNDLE_APPLICATIONS_DIR
  "${INSTALL_BUNDLE_SHARE_DIR}/applications")
set(INSTALL_BUNDLE_ICON_ROOT_DIR "${INSTALL_BUNDLE_SHARE_DIR}/icons/hicolor")

# Desktop entries cannot reliably resolve a relocatable executable name that
# is not installed into PATH. The preview bundle therefore carries the current
# absolute bundle path; a future system package should regenerate this entry
# for its final install prefix.
set(DESKTOP_FILE_NAME "${APPLICATION_ID}.desktop")
set(DESKTOP_FILE_TEMPLATE
  "${CMAKE_CURRENT_SOURCE_DIR}/${DESKTOP_FILE_NAME}.in")
set(DESKTOP_FILE "${CMAKE_CURRENT_BINARY_DIR}/${DESKTOP_FILE_NAME}")
set(LANCLOUD_BUNDLE_EXECUTABLE "${CMAKE_INSTALL_PREFIX}/${BINARY_NAME}")
configure_file("${DESKTOP_FILE_TEMPLATE}" "${DESKTOP_FILE}" @ONLY)

install(TARGETS ${BINARY_NAME} RUNTIME DESTINATION "${CMAKE_INSTALL_PREFIX}"
  COMPONENT Runtime)

install(FILES "${DESKTOP_FILE}"
  DESTINATION "${INSTALL_BUNDLE_APPLICATIONS_DIR}"
  COMPONENT Runtime)

install(FILES
  "${CMAKE_CURRENT_SOURCE_DIR}/../assets/images/logo/app_icon.png"
  DESTINATION "${INSTALL_BUNDLE_ICON_ROOT_DIR}/192x192/apps"
  RENAME "${APPLICATION_ID}.png"
  COMPONENT Runtime)

install(FILES
  "${CMAKE_CURRENT_SOURCE_DIR}/icons/com.lancloud.lancloud.svg"
  DESTINATION "${INSTALL_BUNDLE_ICON_ROOT_DIR}/scalable/apps"
  RENAME "${APPLICATION_ID}.svg"
  COMPONENT Runtime)

install(FILES "${FLUTTER_ICU_DATA_FILE}" DESTINATION "${INSTALL_BUNDLE_DATA_DIR}"
  COMPONENT Runtime)

install(FILES "${FLUTTER_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
  COMPONENT Runtime)

foreach(bundled_library ${PLUGIN_BUNDLED_LIBRARIES})
  install(FILES "${bundled_library}"
    DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
    COMPONENT Runtime)
endforeach(bundled_library)

# Copy the native assets provided by the hook/build.dart from all packages.
set(NATIVE_ASSETS_DIR "${PROJECT_BUILD_DIR}native_assets/linux/")
install(DIRECTORY "${NATIVE_ASSETS_DIR}"
   DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
   COMPONENT Runtime)

# Fully re-copy the assets directory on each build to avoid having stale files
# from a previous install.
set(FLUTTER_ASSET_DIR_NAME "flutter_assets")
install(CODE "
  file(REMOVE_RECURSE \"${INSTALL_BUNDLE_DATA_DIR}/${FLUTTER_ASSET_DIR_NAME}\")
  " COMPONENT Runtime)
install(DIRECTORY "${PROJECT_BUILD_DIR}/${FLUTTER_ASSET_DIR_NAME}"
  DESTINATION "${INSTALL_BUNDLE_DATA_DIR}" COMPONENT Runtime)

# Install the AOT library on non-Debug builds only.
if(NOT CMAKE_BUILD_TYPE MATCHES "Debug")
  install(FILES "${AOT_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
    COMPONENT Runtime)
endif()

# This batch intentionally has no MimeType handler. Running the standard tool
# still validates the bundle's applications directory and clears stale cache
# entries when desktop-file-utils is available.
find_program(UPDATE_DESKTOP_DATABASE_EXECUTABLE update-desktop-database)
if(UPDATE_DESKTOP_DATABASE_EXECUTABLE)
  install(CODE "
    execute_process(
      COMMAND \"${UPDATE_DESKTOP_DATABASE_EXECUTABLE}\"
              \"${INSTALL_BUNDLE_APPLICATIONS_DIR}\"
      RESULT_VARIABLE update_desktop_database_result
    )
    if(NOT update_desktop_database_result EQUAL 0)
      message(WARNING
        \"update-desktop-database failed with exit code \"
        \"\${update_desktop_database_result}\")
    endif()
  " COMPONENT Runtime)
else()
  install(CODE
    "message(WARNING \"update-desktop-database not found; skipping bundle desktop cache update\")"
    COMPONENT Runtime)
endif()
