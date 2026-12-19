# Lokaler Fork (third_party/llama_flutter_android, Basis 0.2.6).
#
# WARUM EIN FORK (28.11.2026): Das Paket "llama_flutter_android" ist
# MIT-lizenziert und laeuft auf Android - das passt zur App. Der Fork
# aendert drei Dinge:
#
#   1. DIE LLAMA.CPP-VERSION STEHT IN EINER ZEILE.
#      Original: llama.cpp liegt als 25-MB-Quellbaum im Paket
#      (android/src/main/cpp/llama.cpp) - ein Update waere ein
#      Riesendiff im Repository. Der Fork laedt llama.cpp beim Bauen
#      aus dem Netz und laesst nur die Versionsangabe hier stehen:
#          set(LLAMA_CPP_TAG b13501)
#      Ein neues llama.cpp = eine andere Zahl an dieser Stelle (der
#      Release-Tag von llama.cpp). Das ist der Punkt, den der
#      Betreiber genannt hat: "llama.cpp soll in der App aktualisiert
#      werden koennen".
#
#   2. DIE KOMPILIERUNG PASST ZUM AGP 9 DER APP.
#      Original: "id("kotlin-android")" im Plugins-Block und
#      compileSdk 35. Beides passt nicht zur App: der
#      Flutter-Plugin-Loader wendet das Kotlin-Plugin selbst an
#      (android.builtInKotlin=false), und compileSdk 35 wuerde vom
#      Root-Build nachtraeglich auf 37 gehoben - das schlaegt mit
#      "It is too late to set compileSdk" fehl.
#
#   3. NUR ANDROID. Das Original nennt iOS, bringt aber nur eine
#      Swift-Umsetzung mit, die einen eigenen llama.cpp-Bau braucht.
#      Die App liefert den Android-Release; die iOS-Variante bleibt
#      ohne Inferenz (bis jemand sie portiert).
#
# DIE LIZENZ BLEIBT: MIT (siehe LICENSE). Der Fork aendert Code, nicht
# die Lizenz - die MIT-Datei des Originals liegt unveraendert bei.
cmake_minimum_required(VERSION 3.22.1)

project(llama_jni)

# Set C++17
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

# Android 15 16KB page size compliance
set(CMAKE_EXE_LINKER_FLAGS "${CMAKE_EXE_LINKER_FLAGS} -Wl,-z,max-page-size=16384")
set(CMAKE_SHARED_LINKER_FLAGS "${CMAKE_SHARED_LINKER_FLAGS} -Wl,-z,max-page-size=16384")

# ARM64 optimizations
if(ANDROID_ABI STREQUAL "arm64-v8a")
    set(CMAKE_C_FLAGS "${CMAKE_C_FLAGS} -O3 -march=armv8-a+crc")
    set(CMAKE_CXX_FLAGS "${CMAKE_CXX_FLAGS} -O3 -march=armv8-a+crc")
endif()

# llama.cpp options
set(GGML_CPU_AARCH64 ON CACHE BOOL "Enable ARM64 support")
set(GGML_DOTPROD ON CACHE BOOL "Enable ARM NEON dot product")
set(GGML_VULKAN OFF CACHE BOOL "Enable Vulkan GPU backend")
set(GGML_STATIC OFF CACHE BOOL "Build as shared library")
set(BUILD_SHARED_LIBS ON CACHE BOOL "Build shared libraries")

# Disable unused features
set(LLAMA_BUILD_TESTS OFF CACHE BOOL "Disable tests")
set(LLAMA_BUILD_EXAMPLES OFF CACHE BOOL "Disable examples")
set(LLAMA_BUILD_SERVER OFF CACHE BOOL "Disable server")

# DIE LLAMA.CPP-VERSION (19.12.2026): Das ist die einzige Stelle, an
# der die Version steht. Ein Update = eine andere Zahl hier - der
# Release-Tag von llama.cpp (https://github.com/ggml-org/llama.cpp/releases).
#
# WARUM b13501 (19.12.2026, NUTZERBEFUND "Das KI Modell laesst sich
# jetzt zwar importieren aber nicht laden"): Der Nutzer importierte
# LFM3-VL-2B (Q4_K_M) - und das Laden scheiterte still. Die Ursache:
# die LFM3-Architektur kam erst am 27.10.2026 in llama.cpp
# (Pull Request 31252, Release b11920 und neuer), die App baute aber
# b10068 (18.07.2026). Diese Version meldet "unknown model
# architecture: 'lfm3'" und laedt das Modell nicht. b13501 enthaelt
# die LFM3-Unterstuetzung und die spaeteren LFM3-Nachbesserungen
# (gefaltete Gewichte, Pull Request 33387) sowie NVFP4 (b12088).
# Die JNI-Bridge benutzt nur den stabilen C-Teil von llama.cpp
# (llama_model_load_from_file, llama_init_from_model, llama_sampler_*).
#
# DER DOWNLOAD: flach (GIT_SHALLOW) - ein vollstaendiger Klon von
# llama.cpp ist rund ein Gigabyte, der flache Klon des Tags ein paar
# Megabyte.
set(LLAMA_CPP_TAG b13501)

include(FetchContent)
FetchContent_Declare(llama_cpp
    GIT_REPOSITORY https://github.com/ggml-org/llama.cpp.git
    GIT_TAG ${LLAMA_CPP_TAG}
    GIT_SHALLOW TRUE
    # DIE LANGEN PFADE (28.11.2026): llama.cpp hat sehr tiefe Pfade
    # (tools/ui/src/lib/components/app/chat/ChatAttachments/...). Im
    # .cxx-Ordner des Plugins ueberschreiten sie die Windows-Grenze von
    # 260 Zeichen - git bricht dann mit "Filename too long" ab. Diese
    # Zeile gibt dem Klon die langen Pfade mit (nur fuer diesen Klon,
    # ohne die globale Git-Konfiguration zu aendern).
    GIT_CONFIG "core.longpaths=true"
)
FetchContent_MakeAvailable(llama_cpp)

# JNI wrapper library - simplified without common library
add_library(llama_jni SHARED
    src/main/cpp/jni_wrapper.cpp
)

find_library(VULKAN_LIB vulkan)

target_link_libraries(llama_jni
    llama
    android
    log
    ${VULKAN_LIB}
)

target_include_directories(llama_jni PRIVATE
    ${llama_cpp_SOURCE_DIR}/include
    ${llama_cpp_SOURCE_DIR}/ggml/include
)
