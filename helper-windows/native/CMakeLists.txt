# Builds CascBridge, the vendored CascLib plus its C bridge (helper/Vendor/CascLib), as a shared
# library for the Windows helper's P/Invoke layer. Uses the same sources and defines as the
# CascBridge target in helper/Package.swift. Builds on Windows, macOS and Linux, so the P/Invoke
# code is tested on every platform.
cmake_minimum_required(VERSION 3.20)
project(CascBridge LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

set(CASC ${CMAKE_CURRENT_SOURCE_DIR}/../../helper/Vendor/CascLib)

file(GLOB_RECURSE CASC_SOURCES CONFIGURE_DEPENDS ${CASC}/src/*.cpp ${CASC}/src/*.c ${CASC}/bridge/*.cpp)
list(FILTER CASC_SOURCES EXCLUDE REGEX "/src/overwatch/cmf-key\\.cpp$")

add_library(CascBridge SHARED ${CASC_SOURCES})
target_include_directories(CascBridge PUBLIC ${CASC}/include)
target_compile_definitions(CascBridge PRIVATE CASC_USE_SYSTEM_ZLIB CASCLIB_NO_AUTO_LINK_LIBRARY CASCLIB_NODEBUG)
# Export the casc_bridge_* functions from the DLL without changing the vendored header.
set_target_properties(CascBridge PROPERTIES WINDOWS_EXPORT_ALL_SYMBOLS ON)

if(MSVC)
  target_compile_options(CascBridge PRIVATE /w)
else()
  target_compile_options(CascBridge PRIVATE -w)
endif()

find_package(ZLIB REQUIRED)
target_link_libraries(CascBridge PRIVATE ZLIB::ZLIB)
