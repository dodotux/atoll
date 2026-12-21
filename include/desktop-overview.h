/* SPDX-License-Identifier: GPL-2.0-only */
#ifndef LABWC_DESKTOP_OVERVIEW_H
#define LABWC_DESKTOP_OVERVIEW_H

#include <stdbool.h>
#include <xkbcommon/xkbcommon.h>

struct output;
struct overview_item;
struct wlr_scene_node;
struct workspace;

/*
 * The desktop overview, as Mission Control on macOS: a strip of thumbnails
 * of the desktops of one output at its top, over the dimmed screen. A click
 * on a thumbnail goes to that desktop, "+" adds one, the "x" shown over a
 * hovered thumbnail removes it (with <desktops dynamic>). The keyboard
 * moves with Left and Right, Return goes, Escape closes. While it is open,
 * the input mode is LAB_INPUT_STATE_OVERVIEW.
 */

/* Open on the output under the cursor, or close */
void desktop_overview_toggle(void);
/* Close, fading out or at once */
void desktop_overview_close(bool animate);
bool desktop_overview_is_open(void);

/* The overview's scene node, to be left out of snapshots (NULL if closed) */
struct wlr_scene_node *desktop_overview_node(void);

/* Every frame of the output, before it is rendered */
void desktop_overview_frame(struct output *output);
/* The output goes away */
void desktop_overview_output_removed(struct output *output);
/* A workspace is about to be destroyed */
void desktop_overview_workspace_destroyed(struct workspace *workspace);

/* Pointer input in LAB_INPUT_STATE_OVERVIEW; node is an overview item or NULL */
void desktop_overview_hover(struct wlr_scene_node *node);
void desktop_overview_press(void);
void desktop_overview_release(struct wlr_scene_node *node);
/* Keyboard input in LAB_INPUT_STATE_OVERVIEW; true if the key was used */
bool desktop_overview_key(xkb_keysym_t sym);

#endif /* LABWC_DESKTOP_OVERVIEW_H */
