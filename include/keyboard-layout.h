/* SPDX-License-Identifier: GPL-2.0-only */
#ifndef LABWC_KEYBOARD_LAYOUT_H
#define LABWC_KEYBOARD_LAYOUT_H

#include <stdbool.h>
#include <xkbcommon/xkbcommon.h>

struct view;

enum keyboard_layout_how {
	KEYBOARD_LAYOUT_LAST = 0,
	KEYBOARD_LAYOUT_NEXT,
	KEYBOARD_LAYOUT_PREV,
};

/* The dodo_keyboard_layout_v1 global and the memory of the previous layout */
void keyboard_layout_init(void);
void keyboard_layout_finish(void);

/* A layout index as written in rc.xml: digits only, at most UINT32_MAX */
bool keyboard_layout_parse_index(const char *text, xkb_layout_index_t *index);

/* Switch the seat's layout; false when there is no such layout */
bool keyboard_layout_set(xkb_layout_index_t index);
void keyboard_layout_set_relative(enum keyboard_layout_how how);

/*
 * A window keeps the previous layout next to its own (rc.kb_layout_per_window);
 * activated gives both back
 */
void keyboard_layout_view_deactivated(struct view *view);
void keyboard_layout_view_activated(struct view *view);

/* <layoutOnLock>: first is false when a new lock replaces an abandoned one */
void keyboard_layout_lock(bool first);
void keyboard_layout_unlock(void);

#endif /* LABWC_KEYBOARD_LAYOUT_H */
