#pragma once

#include <gtk/gtk.h>
#include <stdint.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>

#include "goose.h"

#pragma pack(push, 1)
typedef struct {
    const uint8_t *data;
    int64_t len;
} gs_gtk4_bytes;

typedef struct {
    int32_t kind;
    uint32_t source;
    int32_t tag;
    int32_t int_val;
    double f64_val;
} gs_gtk4_event;
#pragma pack(pop)

GObject *gs_gtk4_resolve_obj(uint32_t h);
uint32_t gs_gtk4_register_obj(GObject *obj, bool is_window);
void gs_gtk4_release_slot(uint32_t h);
char *gs_gtk4_dup_cstr(gs_gtk4_bytes b);
void gs_gtk4_append_cstr(gs_rref out, const char *text);
