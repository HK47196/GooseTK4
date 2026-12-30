cmake_minimum_required(VERSION 3.20)
project(goose_gtk4_wake_package C)

find_package(PkgConfig REQUIRED)
pkg_check_modules(GLIB REQUIRED IMPORTED_TARGET glib-2.0)

add_library(goose_gtk4_wake STATIC
    src/gtk4_wake.c
)
target_link_libraries(goose_gtk4_wake PUBLIC PkgConfig::GLIB)
set_target_properties(goose_gtk4_wake PROPERTIES
    C_STANDARD 99
    C_STANDARD_REQUIRED ON
    POSITION_INDEPENDENT_CODE ON
    INTERPROCEDURAL_OPTIMIZATION OFF
)
