cmake_minimum_required(VERSION 3.20)
project(goose_gtk4_package C)

find_package(PkgConfig REQUIRED)
pkg_check_modules(GTK4 REQUIRED IMPORTED_TARGET gtk4>=4.12)

add_library(goose_gtk4 STATIC
    src/gtk4_internal.h
    src/gtk4_shim.c
    src/gtk4_transfer.c
    src/gtk4_runtime.c
    src/gtk4_input.c
    src/gtk4_gen.c
)

# Goose's CMakeLinkClosure omits linker flags like -Wl,--as-needed from link-cc.rsp,
# so filter PkgConfig::GTK4's resolved libraries to our 5 direct deps (falling back
# to the full target if a platform packages them differently).
get_target_property(GTK4_ALL_LIBS PkgConfig::GTK4 INTERFACE_LINK_LIBRARIES)
set(GOOSE_GTK4_DIRECT_LIBS "${GTK4_ALL_LIBS}")
list(FILTER GOOSE_GTK4_DIRECT_LIBS INCLUDE REGEX "(^|[\\\\/])(lib)?(gtk-4|pango-1.0|gio-2\\.0|gobject-2\\.0|glib-2\\.0)([^A-Za-z0-9_]|$)")
list(LENGTH GOOSE_GTK4_DIRECT_LIBS GOOSE_GTK4_DIRECT_COUNT)

if(GOOSE_GTK4_DIRECT_COUNT EQUAL 5)
    target_include_directories(goose_gtk4 PRIVATE
        "${CMAKE_CURRENT_SOURCE_DIR}/src"
        $<TARGET_PROPERTY:PkgConfig::GTK4,INTERFACE_INCLUDE_DIRECTORIES>
    )
    target_compile_options(goose_gtk4 PRIVATE
        $<TARGET_PROPERTY:PkgConfig::GTK4,INTERFACE_COMPILE_OPTIONS>
    )
    target_compile_definitions(goose_gtk4 PRIVATE
        $<TARGET_PROPERTY:PkgConfig::GTK4,INTERFACE_COMPILE_DEFINITIONS>
    )
    target_link_libraries(goose_gtk4 PUBLIC ${GOOSE_GTK4_DIRECT_LIBS})
else()
    target_include_directories(goose_gtk4 PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/src")
    target_link_libraries(goose_gtk4 PUBLIC PkgConfig::GTK4)
endif()

set_target_properties(goose_gtk4 PROPERTIES
    C_STANDARD 99
    C_STANDARD_REQUIRED ON
    POSITION_INDEPENDENT_CODE ON
    INTERPROCEDURAL_OPTIMIZATION OFF
)
