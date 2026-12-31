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

#define GS_GTK4_EVENT_SIGNAL 1
#define GS_GTK4_EVENT_WINDOW_CLOSE 2
#define GS_GTK4_EVENT_CLOSE_REQUESTED 3
#define GS_GTK4_EVENT_ACTION 4
#define GS_GTK4_EVENT_DIALOG_RESULT 5
#define GS_GTK4_EVENT_TIMER 6

#define GS_GTK4_EVENT_CLIPBOARD 7
#define GS_GTK4_EVENT_KEY 8
#define GS_GTK4_EVENT_CLICK 9
#define GS_GTK4_EVENT_DROP 10

/* The queue owns all three optional payloads. Only ev crosses the ABI. */
typedef struct {
    gs_gtk4_event ev;
    char *str;
    GBytes *bytes;
    GPtrArray *paths;
    double x, y;
    uint32_t target, keyval, keycode, modifiers, button;
    uint32_t notification;
    bool require_live_source;
} gs_gtk4_qitem;

void gs_gtk4_enqueue(gs_gtk4_qitem item);
bool gs_gtk4_active(void);
GCancellable *gs_gtk4_cancel_token(void);
bool gs_gtk4_valid_text(gs_gtk4_bytes b);
uint32_t gs_gtk4_borrow_widget(GtkWidget *widget);
void gs_gtk4_disconnect_owner(uint32_t owner);
bool gs_gtk4_add_path(GPtrArray *paths, GFile *file);
GClosure *gs_gtk4_signal_closure(uint32_t owner, int32_t tag);
