cmake_minimum_required(VERSION 3.16)
project(CustomOptPass CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

# E1: LLVM_DIR must point at the LLVM 18 cmake dir:
#   cmake -G Ninja -S . -B build -DLLVM_DIR=$(llvm-config-18 --cmakedir)
if(NOT LLVM_DIR)
  message(FATAL_ERROR "LLVM_DIR is not set. Configure with -DLLVM_DIR=$(llvm-config-18 --cmakedir)")
endif()
# E1: a wrong LLVM_DIR must fail. Without this check, find_package() ignores a
# directory that has no LLVMConfig.cmake, searches the system instead, and
# silently overwrites LLVM_DIR with whatever LLVM it finds there.
set(USER_LLVM_DIR "${LLVM_DIR}")
if(NOT IS_DIRECTORY "${USER_LLVM_DIR}" OR NOT EXISTS "${USER_LLVM_DIR}/LLVMConfig.cmake")
  message(FATAL_ERROR "LLVM_DIR=${USER_LLVM_DIR} is not a directory containing LLVMConfig.cmake. "
    "Configure with -DLLVM_DIR=$(llvm-config-18 --cmakedir). "
    "If this LLVM_DIR came from an old CMakeCache.txt, use a fresh build directory.")
endif()
find_package(LLVM REQUIRED CONFIG)
# REALPATH resolves symlinks and trailing slashes, so the same directory written
# two ways is not reported as "changed".
get_filename_component(USER_LLVM_DIR_REAL "${USER_LLVM_DIR}" REALPATH)
get_filename_component(FOUND_LLVM_DIR_REAL "${LLVM_DIR}" REALPATH)
if(NOT USER_LLVM_DIR_REAL STREQUAL FOUND_LLVM_DIR_REAL)
  message(FATAL_ERROR "find_package(LLVM) used ${LLVM_DIR}, not the LLVM_DIR you gave (${USER_LLVM_DIR}). "
    "If this LLVM_DIR came from an old CMakeCache.txt, use a fresh build directory.")
endif()
if(NOT LLVM_VERSION_MAJOR EQUAL 18)
  message(FATAL_ERROR "LLVM 18 is required, found ${LLVM_PACKAGE_VERSION} in ${LLVM_DIR}")
endif()
message(STATUS "Found LLVM ${LLVM_PACKAGE_VERSION} in ${LLVM_DIR}")

# SYSTEM: keep -Wall -Wextra warnings for our code, not for LLVM's own headers.
include_directories(SYSTEM ${LLVM_INCLUDE_DIRS})
separate_arguments(LLVM_DEFINITIONS_LIST NATIVE_COMMAND ${LLVM_DEFINITIONS})
add_definitions(${LLVM_DEFINITIONS_LIST})

# MODULE = a plugin that is dlopen()ed by opt, not linked into anything.
add_library(CustomOptPass MODULE
  lib/Plugin.cpp
  lib/NopPass.cpp
  lib/StrengthReduction.cpp
  lib/SimpleDCE.cpp
  lib/SimpleLICM.cpp)

# E2: a plugin built with RTTI fails to load into an opt built without it, so
# follow LLVM's own setting. (apt LLVM 18.1.3 on Ubuntu 24.04 has RTTI on.)
if(NOT LLVM_ENABLE_RTTI)
  target_compile_options(CustomOptPass PRIVATE -fno-rtti)
endif()
target_compile_options(CustomOptPass PRIVATE -Wall -Wextra)

# Output: build/lib/libCustomOptPass.so (path used by test/lit.cfg.py).
set_target_properties(CustomOptPass PROPERTIES
  LIBRARY_OUTPUT_DIRECTORY ${CMAKE_BINARY_DIR}/lib)
# LLVM symbols are resolved from the running opt binary, so no LLVM libraries are linked.
