# Cross-compilation CMake toolchain for Linux LoongArch64 (ABI2.0 / ABI1.0)
set(CMAKE_SYSTEM_NAME Linux)
set(CMAKE_SYSTEM_PROCESSOR loongarch64)

set(CMAKE_SYSROOT "$ENV{LOONG64_SYSROOT}")
set(CMAKE_C_COMPILER "$ENV{LOONG64_CC}")
set(CMAKE_CXX_COMPILER "$ENV{LOONG64_CXX}")
set(CMAKE_ASM_COMPILER "$ENV{LOONG64_CC}")

# Statically link libstdc++ and libgcc into libonnxruntime.so so it only depends
# on glibc (libc/libm/libdl/libpthread) and avoids GLIBCXX mismatches across distros.
set(CMAKE_SHARED_LINKER_FLAGS_INIT "-static-libstdc++ -static-libgcc")

set(CMAKE_FIND_ROOT_PATH "$ENV{LOONG64_SYSROOT}")
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE ONLY)
