cmake_minimum_required(VERSION 3.22.1)
project(axil_android_app C)

set(CI_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/../..")
set(EMBED_DIR "${CI_ROOT}/embed")

add_library(app SHARED
    ${EMBED_DIR}/axil_embed.c
    ${CMAKE_CURRENT_SOURCE_DIR}/jni_bridge.c
)

target_include_directories(app PRIVATE ${EMBED_DIR})
target_compile_options(app PRIVATE -Wall -Wextra -Werror)

if(NOT DEFINED APP_NDK_PREFIX AND DEFINED SITE_NDK_PREFIX)
    set(APP_NDK_PREFIX "${SITE_NDK_PREFIX}")
endif()

if(DEFINED APP_NDK_PREFIX AND EXISTS "${APP_NDK_PREFIX}/${ANDROID_ABI}/lib/libaxil.a")
    set(ABI_PREFIX "${APP_NDK_PREFIX}/${ANDROID_ABI}")
    target_compile_definitions(app PRIVATE AXIL_EMBED_LINK_AXIL=1)
    target_include_directories(app PRIVATE "${ABI_PREFIX}/include")

    if(EXISTS "${ABI_PREFIX}/xy_static_mods.c" AND EXISTS "${ABI_PREFIX}/xy_static_mods.cflags")
        file(READ "${ABI_PREFIX}/xy_static_mods.cflags" STATIC_MOD_FLAGS_RAW)
        string(STRIP "${STATIC_MOD_FLAGS_RAW}" STATIC_MOD_FLAGS_STR)
        separate_arguments(STATIC_MOD_FLAGS UNIX_COMMAND "${STATIC_MOD_FLAGS_STR}")
        target_compile_options(app PRIVATE ${STATIC_MOD_FLAGS})
        target_sources(app PRIVATE "${ABI_PREFIX}/xy_static_mods.c")
    endif()

    file(GLOB APP_STATIC_LIBS "${ABI_PREFIX}/lib/lib*.a")
    list(SORT APP_STATIC_LIBS)
    target_link_libraries(app
        -Wl,--start-group
        ${APP_STATIC_LIBS}
        -Wl,--end-group
        log dl m
    )
else()
    target_link_libraries(app log)
endif()
