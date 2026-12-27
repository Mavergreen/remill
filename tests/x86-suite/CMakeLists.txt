# Upstream remill's tests/X86, built outside remill's own build, against an installed remill.
#   REMILL_SRC  the patched source that remill was built from
#   GTEST_SRC   GoogleTest's source
#   EXTRA_TESTS gen-tests.py's output
# For x86, lift-<arch>-tests writes the bitcode of the lifted tests. run-<arch>-tests runs each test's own machine code and
# its lifted form, which it looks up by name, so whoever runs it loads the lifted code, compiled, into the process.
# For arm64 there is only run-<arch>-tests, which compares the lifted form with what an x86 CPU did (--replay).
cmake_minimum_required(VERSION 3.21)
project(x86_suite C CXX)
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
find_package(remill CONFIG REQUIRED)
include_directories(SYSTEM ${LLVM_INCLUDE_DIRS} "${GTEST_SRC}/googletest/include")

set(for_x86 ON)
if(CMAKE_OSX_ARCHITECTURES STREQUAL "arm64")
  set(for_x86 OFF)
else()
  enable_language(ASM)
endif()

add_library(suite_gtest STATIC "${GTEST_SRC}/googletest/src/gtest-all.cc")
target_include_directories(suite_gtest PRIVATE "${GTEST_SRC}/googletest")

set(X86 "${REMILL_SRC}/tests/X86")
file(GLOB test_sources "${X86}/*.S" "${X86}/*/*.S")
foreach(arch amd64 amd64_avx)
  set(avx 0)
  if(arch STREQUAL amd64_avx)
    set(avx 1)
  endif()
  add_executable(run-${arch}-tests "${X86}/Run.cpp")
  set(programs run-${arch}-tests)
  if(for_x86)
    add_executable(lift-${arch}-tests "${X86}/Lift.cpp")
    # spec: tests/X86/CMakeLists.txt in remill's source, whose definitions these are.
    target_compile_definitions(lift-${arch}-tests PRIVATE IN_TEST_GENERATOR)
    list(APPEND programs lift-${arch}-tests)
  endif()
  foreach(program ${programs})
    if(for_x86)
      target_sources(${program} PRIVATE "${X86}/Tests.S")
    endif()
    target_include_directories(${program} PRIVATE "${REMILL_SRC}")
    target_compile_definitions(${program} PRIVATE ADDRESS_SIZE_BITS=64 HAS_FEATURE_AVX=${avx} HAS_FEATURE_AVX512=0
      GTEST_HAS_RTTI=0 "EXTRA_TESTS=\"${EXTRA_TESTS}\"")
    set_target_properties(${program} PROPERTIES OBJECT_DEPENDS "${test_sources};${EXTRA_TESTS}")
    target_link_libraries(${program} PRIVATE remill suite_gtest)
    if(NOT APPLE)
      # The lifted code calls functions that run-<arch>-tests defines, which a Mac program shows by default.
      set_target_properties(${program} PROPERTIES ENABLE_EXPORTS ON)
    endif()
  endforeach()
endforeach()
