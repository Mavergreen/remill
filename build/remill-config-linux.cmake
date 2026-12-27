
# platform: Linux x86_64 -- build-remill.sh ends the Linux build's remillConfig.cmake with this; the Mac's
#           has its own part, from patches/remill/0010-*.
# remill and libLLVM.so pass each other std objects, so whatever links remill must use the libc++ libLLVM.so
# uses, and be compiled with its headers: libcxx22's. Its RUNPATH is its own to set. Both libraries are named,
# because a program that throws needs libc++abi's own symbols, which lld does not take through another library.
if(NOT TARGET remill_libcxx22)
  if(NOT REMILL_LIBCXX22_DIR)
    get_filename_component(REMILL_LIBCXX22_DIR "${CMAKE_CURRENT_LIST_DIR}/../../../../libcxx22" ABSOLUTE)
  endif()
  set(_remill_triple x86_64-unknown-linux-gnu)
  foreach(_remill_file "lib/${_remill_triple}/libc++.so.1" "lib/${_remill_triple}/libc++abi.so.1"
      "include/${_remill_triple}/c++/v1/__config_site" include/c++/v1/vector)
    if(NOT EXISTS "${REMILL_LIBCXX22_DIR}/${_remill_file}")
      message(FATAL_ERROR "remill needs libcxx22, and there is no ${REMILL_LIBCXX22_DIR}/${_remill_file}: install libcxx22 beside remill, or set REMILL_LIBCXX22_DIR to its prefix")
    endif()
  endforeach()
  unset(_remill_file)
  # The flag goes with the libraries, not in INTERFACE_LINK_OPTIONS: under policy CMP0099's OLD behavior a
  # static library that links remill PRIVATE passes on its libraries but not its options.
  add_library(remill_libcxx22 INTERFACE IMPORTED)
  set_target_properties(remill_libcxx22 PROPERTIES
    INTERFACE_LINK_LIBRARIES "-nostdlib++;${REMILL_LIBCXX22_DIR}/lib/${_remill_triple}/libc++.so.1;${REMILL_LIBCXX22_DIR}/lib/${_remill_triple}/libc++abi.so.1"
    INTERFACE_COMPILE_OPTIONS "-mcx16;$<$<COMPILE_LANGUAGE:CXX>:-nostdinc++>;$<$<COMPILE_LANGUAGE:CXX>:SHELL:-isystem \"${REMILL_LIBCXX22_DIR}/include/${_remill_triple}/c++/v1\">;$<$<COMPILE_LANGUAGE:CXX>:SHELL:-isystem \"${REMILL_LIBCXX22_DIR}/include/c++/v1\">")
  unset(_remill_triple)
  set_property(TARGET remill_settings APPEND PROPERTY INTERFACE_LINK_LIBRARIES remill_libcxx22)
endif()
