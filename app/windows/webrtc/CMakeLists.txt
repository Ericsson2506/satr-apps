# The WebRTC library of the Windows app, with an encoder that uses the graphics card. build.ps1 downloads the parts.
cmake_minimum_required(VERSION 3.20)
project(satr_webrtc LANGUAGES CXX)

set(WEBRTC "" CACHE PATH "The static WebRTC of LiveKit")
set(WRAPPER "" CACHE PATH "The sources of webrtc-sdk/libwebrtc")

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_MSVC_RUNTIME_LIBRARY MultiThreaded)
string(REPLACE "/EHsc" "" CMAKE_CXX_FLAGS "${CMAKE_CXX_FLAGS}")

# The same definitions as in the static library. With others the two would disagree about their data.
file(STRINGS "${WEBRTC}/webrtc.ninja" line REGEX "^defines = " LIMIT_COUNT 1)
string(REGEX MATCHALL "-D[A-Za-z0-9_]+(=[^ \"]+)?" definitions "${line}")
list(FILTER definitions EXCLUDE REGEX "CR_CLANG_REVISION")
add_compile_options(${definitions} /GR- /bigobj /clang:-w)
# Windows machines on GitHub have a newer C++ library than their Clang expects.
add_compile_definitions(_ALLOW_COMPILER_AND_STL_VERSION_MISMATCH USE_LIBYUV LIB_WEBRTC_API_EXPORTS LIB_WEBRTC_API_DLL RTC_DESKTOP_DEVICE)

include_directories(
  "${CMAKE_CURRENT_SOURCE_DIR}" "${WRAPPER}" "${WRAPPER}/include" "${WRAPPER}/src"
  "${WEBRTC}/include" "${WEBRTC}/include/third_party/abseil-cpp" "${WEBRTC}/include/third_party/libyuv/include" "${WEBRTC}/include/third_party/boringssl/src/include")

set(libraries "${WEBRTC}/lib/webrtc.lib"
  msdmo wmcodecdspuuid dmoguids crypt32 iphlpapi ole32 oleaut32 secur32 winmm ws2_32 strmiids d3d11 dxgi gdi32 dwmapi shcore user32 advapi32 shell32
  mf mfplat mfuuid windowscodecs runtimeobject bcrypt)

file(GLOB sources "${WRAPPER}/src/*.cc" "${WRAPPER}/src/base/*.cc" "${WRAPPER}/src/internal/*.cc" "${WRAPPER}/src/win/wmf_h265_*.cc")
list(FILTER sources EXCLUDE REGEX "jpeg_util|custom_audio_transport")
add_library(libwebrtc SHARED ${sources} "${WEBRTC}/field_trials.cc" "${WEBRTC}/media_constraints.cc" hardware_h264_encoder.cc video_factories.cc jpeg.cc)
target_link_libraries(libwebrtc PRIVATE ${libraries})
target_link_options(libwebrtc PRIVATE /OPT:REF /OPT:ICF)

add_executable(encoder_test encoder_test.cc hardware_h264_encoder.cc video_factories.cc)
target_compile_options(encoder_test PRIVATE /Z7)
target_link_options(encoder_test PRIVATE /DEBUG)
target_link_libraries(encoder_test PRIVATE ${libraries})
