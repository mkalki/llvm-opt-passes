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
find_package(LLVM REQUIRED CONFIG)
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

# E2: apt LLVM is built without RTTI; a plugin with RTTI fails to load in opt.
if(NOT LLVM_ENABLE_RTTI)
  target_compile_options(CustomOptPass PRIVATE -fno-rtti)
endif()
target_compile_options(CustomOptPass PRIVATE -Wall -Wextra)

# Output: build/lib/libCustomOptPass.so (path used by test/lit.cfg.py).
set_target_properties(CustomOptPass PROPERTIES
  LIBRARY_OUTPUT_DIRECTORY ${CMAKE_BINARY_DIR}/lib)
# LLVM symbols are resolved from the running opt binary, so no LLVM libraries are linked.
