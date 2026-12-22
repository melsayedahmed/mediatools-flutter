cmake_minimum_required(VERSION 3.22)
project(mt C CXX)

set(CMAKE_C_STANDARD 11)
set(CMAKE_CXX_STANDARD 17)

# LAME 3.100, encoder only (LGPL, see lame/COPYING). mpglib_interface.c is its decoder.
file(GLOB LAME_SOURCES lame/*.c)
list(FILTER LAME_SOURCES EXCLUDE REGEX "mpglib_interface")

add_library(mt SHARED jni.cpp dsp.cpp gif.cpp frames.cpp ${LAME_SOURCES})
target_include_directories(mt PRIVATE lame)
target_compile_definitions(mt PRIVATE HAVE_CONFIG_H)
target_include_directories(mt PRIVATE config)
# Signal processing gains from -O3; everything unused is dropped and hidden.
target_compile_options(mt PRIVATE -O3 -fvisibility=hidden -ffunction-sections -fdata-sections -w)
target_compile_options(mt PRIVATE $<$<COMPILE_LANGUAGE:CXX>:-fno-exceptions$<SEMICOLON>-fno-rtti$<SEMICOLON>-ffast-math>)
target_link_options(mt PRIVATE -Wl,--gc-sections -Wl,--exclude-libs,ALL -Wl,-z,max-page-size=16384)
target_link_libraries(mt android log m)
