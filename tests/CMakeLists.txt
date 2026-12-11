
enable_testing()



add_subdirectory(Catch2)

set(TEST_SRC
    test_bt.cpp
    test_encoding.cpp
    test_endian.cpp
    test_rlp.cpp
)

add_executable(tests ${TEST_SRC})

find_package(Threads)

target_link_libraries(tests Catch2::Catch2WithMain oxenc)

# GCC before 12 ignores Catch2's suppression of -Wparentheses in a CHECK that is expanded inside
# another Catch2 macro's arguments.
if(CMAKE_CXX_COMPILER_ID STREQUAL "GNU" AND CMAKE_CXX_COMPILER_VERSION VERSION_LESS 12)
    target_compile_options(tests PRIVATE -Wno-error=parentheses)
endif()

add_custom_target(check COMMAND tests)

if (OXENC_BUILD_ENDIAN_SPEEDTEST)
    find_package(fmt REQUIRED)
    add_executable(endian-testing endian-testing.cpp)
    target_link_libraries(endian-testing PRIVATE fmt::fmt)
endif()
