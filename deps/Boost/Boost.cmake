
set(_context_abi_line "")
set(_context_arch_line "")
set(_context_impl_line "")
if (APPLE AND CMAKE_OSX_ARCHITECTURES)
    if (CMAKE_OSX_ARCHITECTURES MATCHES "x86")
        set(_context_abi_line "-DBOOST_CONTEXT_ABI:STRING=sysv")
    elseif (CMAKE_OSX_ARCHITECTURES MATCHES "arm")
        set (_context_abi_line "-DBOOST_CONTEXT_ABI:STRING=aapcs")
    endif ()
    set(_context_arch_line "-DBOOST_CONTEXT_ARCHITECTURE:STRING=${CMAKE_OSX_ARCHITECTURES}")
    message(STATUS "BOOST param: ${_context_abi_line} ${_context_arch_line}")
endif ()

if (MSVC)
    set(_msvc_target_arch "")
    if (CMAKE_GENERATOR_PLATFORM)
        set(_msvc_target_arch "${CMAKE_GENERATOR_PLATFORM}")
    elseif (CMAKE_VS_PLATFORM_NAME)
        set(_msvc_target_arch "${CMAKE_VS_PLATFORM_NAME}")
    elseif (DEFINED DEP_PLATFORM)
        set(_msvc_target_arch "${DEP_PLATFORM}")
    elseif (CMAKE_SYSTEM_PROCESSOR)
        set(_msvc_target_arch "${CMAKE_SYSTEM_PROCESSOR}")
    endif ()
    string(TOUPPER "${_msvc_target_arch}" _msvc_target_arch)
    if (_msvc_target_arch STREQUAL "ARM64" OR _msvc_target_arch STREQUAL "AARCH64")
        set(_context_abi_line "-DBOOST_CONTEXT_ABI:STRING=aapcs")
        set(_context_arch_line "-DBOOST_CONTEXT_ARCHITECTURE:STRING=arm64")
        set(_context_impl_line "-DBOOST_CONTEXT_IMPLEMENTATION:STRING=winfib")
        message(STATUS "BOOST param: ${_context_abi_line} ${_context_arch_line} ${_context_impl_line}")
    endif ()
endif ()

# git apply runs inside the extracted archive, which can be nested in the
# main repository. Without the repository-relative prefix Git silently skips
# the patch paths outside its current subdirectory.
set(Boost_DIRECTORY_FLAG "")
if (BINARY_DIR_REL)
    set(Boost_DIRECTORY_FLAG --directory "${BINARY_DIR_REL}/dep_Boost-prefix/src/dep_Boost")
endif ()

bambustudio_add_cmake_project(Boost
    URL "https://github.com/boostorg/boost/releases/download/boost-1.84.0/boost-1.84.0.tar.gz"
    URL_HASH SHA256=4d27e9efed0f6f152dc28db6430b9d3dfb40c0345da7342eaa5a987dde57bd95
    LIST_SEPARATOR |
    PATCH_COMMAND git apply ${Boost_DIRECTORY_FLAG} --verbose --ignore-space-change --whitespace=fix ${CMAKE_CURRENT_LIST_DIR}/0001-FIX-OBS-cannot-start-streaming-on-MAC.patch
        ${CMAKE_CURRENT_LIST_DIR}/0002-Fix-locale-header-source-group.patch
        COMMAND ${CMAKE_COMMAND} "-DBOOST_SOURCE_DIR=<SOURCE_DIR>" -P "${CMAKE_CURRENT_LIST_DIR}/VerifyLocalePatch.cmake"
    CMAKE_ARGS
        -DBOOST_EXCLUDE_LIBRARIES:STRING=contract|fiber|numpy|wave|test
        -DBOOST_LOCALE_ENABLE_ICU:BOOL=OFF # do not link to libicu, breaks compatibility between distros
        -DBUILD_TESTING:BOOL=OFF
        "${_context_abi_line}"
        "${_context_arch_line}"
        "${_context_impl_line}"
)

set(DEP_Boost_DEPENDS ZLIB)
