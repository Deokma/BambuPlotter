# Fail instead of silently continuing when Git skips the locale patch.
file(READ "${BOOST_SOURCE_DIR}/libs/locale/CMakeLists.txt" locale_cmake)
string(FIND "${locale_cmake}" "list(REMOVE_ITEM sources_inc \"include/boost/locale.hpp\")" locale_patch)
if (locale_patch EQUAL -1)
    message(FATAL_ERROR "Boost.Locale source-group patch was not applied")
endif ()
message(STATUS "Verified Boost.Locale source-group patch")
