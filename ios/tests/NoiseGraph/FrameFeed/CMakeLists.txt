# macOS host, no Metal device required:
# cmake -S ios/tests/NoiseGraph/FrameFeed -B <build> && cmake --build <build> --target pmnoise-frame-feed
# ctest --test-dir <build> -R ^pmnoise-frame-feed$ --output-on-failure
cmake_minimum_required(VERSION 3.21)
project(PMNoiseFeedChecks LANGUAGES C CXX OBJCXX)
enable_testing()
if(NOT TARGET pmnoisegraph)
  add_subdirectory(.. graph EXCLUDE_FROM_ALL)
endif()
set(MOD ${CMAKE_CURRENT_LIST_DIR}/../../../PhiMod)
add_executable(pmnoise-frame-feed PMNoiseFrameFeedTest.mm ${MOD}/NoiseGraph/PMNoiseFrameFeed.mm
    ${MOD}/NoiseGraph/PMNoiseInstalled.mm ${MOD}/Sources/PMRPENSkinResource.mm)
set_target_properties(pmnoise-frame-feed PROPERTIES OBJCXX_STANDARD 17 OBJCXX_STANDARD_REQUIRED YES)
target_compile_options(pmnoise-frame-feed PRIVATE -fobjc-arc -UNDEBUG)
target_link_libraries(pmnoise-frame-feed PRIVATE pmnoisegraph pmnoise_test_miniz "-framework Foundation" "-framework Metal")
add_test(NAME pmnoise-frame-feed COMMAND pmnoise-frame-feed ${CMAKE_CURRENT_LIST_DIR}/../fixture)
