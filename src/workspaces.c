// SPDX-License-Identifier: GPL-2.0-only
#define _POSIX_C_SOURCE 200809L
#include "workspaces.h"
#include <assert.h>
#include <cairo.h>
#include <pango/pangocairo.h>
#include <errno.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <wlr/types/wlr_ext_workspace_v1.h>
#include <wlr/types/wlr_output_layout.h>
#include <scenefx/types/wlr_scene.h>
#include "buffer.h"
#include "common/font.h"
#include "common/graphic-helpers.h"
#include "common/list.h"
#include "common/mem.h"
#include "common/buf.h"
#include "common/scene-helpers.h"
#include "common/string-helpers.h"
#include "config/rcxml.h"
#include "cycle.h"
#include "desktop-overview.h"
#include "input/keyboard.h"
#include "labwc.h"
#include "output.h"
#include "show-desktop.h"
#include "theme.h"
#include "translate.h"
#include "view.h"
#include "workspace-slide.h"

#define EXT_WORKSPACES_VERSION 1

/* Internal helpers */
static size_t
parse_workspace_index(const char *name)
{
	/*
	 * We only want to get positive numbers which span the whole string.
	 *
	 * More detailed requirement:
	 *  .---------------.--------------.
	 *  |     Input     | Return value |
	 *  |---------------+--------------|
	 *  | "2nd desktop" |      0       |
	 *  |    "-50"      |      0       |
	 *  |     "0"       |      0       |
	 *  |    "124"      |     124      |
	 *  |    "1.24"     |      0       |
	 *  `------------------------------´
	 *
	 * As atoi() happily parses any numbers until it hits a non-number we
	 * can't really use it for this case. Instead, we use strtol() combined
	 * with further checks for the endptr (remaining non-number characters)
	 * and returned negative numbers.
	 */
	long index;
	char *endptr;
	errno = 0;
	index = strtol(name, &endptr, 10);
	if (errno || *endptr != '\0' || index < 0) {
		return 0;
	}
	return index;
}

static bool
per_output(void)
{
	return server.workspaces.per_output;
}

static bool
dynamic(void)
{
	return server.workspaces.dynamic;
}

static size_t
workspace_index(struct workspace *workspace)
{
	size_t index = 0;
	struct workspace *w;
	wl_list_for_each(w, &workspace->group->workspaces, link) {
		if (w == workspace) {
			return index;
		}
		index++;
	}
	return 0;
}

/* Name of the workspace at index (0-based): from <names>, else "<prefix> N" */
static char *
name_for_index(size_t index)
{
	size_t i = 0;
	struct workspace_config *conf;
	wl_list_for_each(conf, &rc.workspace_config.workspaces, link) {
		if (i++ == index) {
			return xstrdup(conf->name);
		}
	}
	const char *prefix = rc.workspace_config.prefix
		? rc.workspace_config.prefix : _("Workspace");
	struct buf b = BUF_INIT;
	if (!string_null_or_empty(prefix)) {
		buf_add_fmt(&b, "%s ", prefix);
	}
	buf_add_fmt(&b, "%zu", index + 1);
	char *name = xstrdup(b.data);
	buf_reset(&b);
	return name;
}

static void
set_name(struct workspace *workspace, const char *name)
{
	if (!strcmp(workspace->name, name)) {
		return;
	}
	xstrdup_replace(workspace->name, name);
	if (workspace->ext_workspace) {
		wlr_ext_workspace_handle_v1_set_name(
			workspace->ext_workspace, workspace->name);
	}
}

static void
set_active(struct workspace *workspace, bool active)
{
	if (workspace->ext_workspace) {
		wlr_ext_workspace_handle_v1_set_active(
			workspace->ext_workspace, active);
	}
}

static void
rounded_rect(cairo_t *cairo, double x, double y, double w, double h, double r)
{
	r = MIN(r, MIN(w, h) / 2);
	cairo_new_sub_path(cairo);
	cairo_arc(cairo, x + w - r, y + r, r, -G_PI / 2, 0);
	cairo_arc(cairo, x + w - r, y + h - r, r, 0, G_PI / 2);
	cairo_arc(cairo, x + r, y + h - r, r, G_PI / 2, G_PI);
	cairo_arc(cairo, x + r, y + r, r, G_PI, 3 * G_PI / 2);
	cairo_close_path(cairo);
}

/*
 * <desktops popupStyle="dots">: a pill near the bottom of the output, one
 * dot per workspace, the current one drawn long, and its name, as on macOS
 * phones and Dodo's mockups. Colours come from the OSD theme, the accent
 * from the active item of the window switcher.
 */
static void
_osd_update_dots(struct workspace_group *group)
{
	struct theme *theme = rc.theme;
	const int shadow = 14, height = 36, pad = 18, dot = 8, active = 26;
	const int gap = 7, text_gap = 12;

	size_t count = wl_list_length(&group->workspaces);
	int dots_width = (count - 1) * (dot + gap) + active;
	int text_width = font_width(&rc.font_osd, group->current->name);
	int pill_width = pad * 2 + dots_width + text_gap + text_width;
	int width = pill_width + shadow * 2;
	int full_height = height + shadow * 2;
	float *accent = theme->osd_window_switcher_thumbnail.item_active_border_color;
	float *text = theme->osd_label_text_color;

	struct output *output;
	wl_list_for_each(output, &server.outputs, link) {
		if (!output_is_usable(output)
				|| workspaces_group_for_output(output) != group) {
			continue;
		}
		struct lab_data_buffer *buffer = buffer_create_cairo(width,
			full_height, output->wlr_output->scale);
		if (!buffer) {
			wlr_log(WLR_ERROR, "Failed to allocate buffer for workspace OSD");
			continue;
		}
		cairo_t *cairo = cairo_create(buffer->surface);

		/* A soft shadow, a little lower than the pill */
		for (int i = shadow; i > 0; i -= 2) {
			cairo_set_source_rgba(cairo, 0.055, 0.15, 0.125,
				0.018 * (shadow - i + 2) / 2.0);
			rounded_rect(cairo, shadow - i, shadow - i + 4,
				pill_width + 2 * i, height + 2 * i - 4, height / 2.0 + i);
			cairo_fill(cairo);
		}

		/* The pill */
		rounded_rect(cairo, shadow + 0.5, shadow + 0.5, pill_width - 1,
			height - 1, height / 2.0);
		set_cairo_color(cairo, theme->osd_bg_color);
		cairo_fill_preserve(cairo);
		cairo_set_source_rgba(cairo, text[0], text[1], text[2], 0.14);
		cairo_set_line_width(cairo, 1);
		cairo_stroke(cairo);

		/* The dots */
		double x = shadow + pad;
		double y = shadow + (height - dot) / 2.0;
		struct workspace *workspace;
		wl_list_for_each(workspace, &group->workspaces, link) {
			bool current = workspace == group->current;
			if (current) {
				set_cairo_color(cairo, accent);
			} else {
				cairo_set_source_rgba(cairo,
					text[0], text[1], text[2], 0.3);
			}
			int w = current ? active : dot;
			rounded_rect(cairo, x, y, w, dot, dot / 2.0);
			cairo_fill(cairo);
			x += w + gap;
		}

		/* The name of the current workspace */
		set_cairo_color(cairo, text);
		PangoLayout *layout = pango_cairo_create_layout(cairo);
		PangoFontDescription *desc = font_to_pango_desc(&rc.font_osd);
		pango_font_description_set_weight(desc, PANGO_WEIGHT_SEMIBOLD);
		pango_layout_set_font_description(layout, desc);
		pango_font_description_free(desc);
		pango_layout_set_text(layout, group->current->name, -1);
		int text_height;
		pango_layout_get_pixel_size(layout, NULL, &text_height);
		cairo_move_to(cairo, x - gap + text_gap,
			shadow + (height - text_height) / 2.0);
		pango_cairo_show_layout(cairo, layout);
		g_object_unref(layout);

		cairo_surface_flush(cairo_get_target(cairo));
		cairo_destroy(cairo);

		if (!output->workspace_osd) {
			output->workspace_osd = lab_wlr_scene_buffer_create(
				&server.scene->tree, NULL);
		}
		/* Centred, an eighth of the output above its bottom edge */
		struct wlr_box box;
		wlr_output_layout_get_box(server.output_layout,
			output->wlr_output, &box);
		wlr_scene_node_set_position(&output->workspace_osd->node,
			box.x + (box.width - width) / 2,
			box.y + box.height - box.height / 8 - full_height);
		wlr_scene_buffer_set_buffer(output->workspace_osd, &buffer->base);
		wlr_scene_buffer_set_dest_size(output->workspace_osd,
			buffer->logical_width, buffer->logical_height);
		wlr_buffer_drop(&buffer->base);
	}
}

static void
_osd_update(struct workspace_group *group)
{
	if (rc.workspace_config.popup_dots) {
		_osd_update_dots(group);
		return;
	}
	struct theme *theme = rc.theme;

	/* Settings */
	uint16_t margin = 10;
	uint16_t padding = 2;
	uint16_t rect_height = theme->osd_workspace_switcher_boxes_height;
	uint16_t rect_width = theme->osd_workspace_switcher_boxes_width;
	bool hide_boxes = theme->osd_workspace_switcher_boxes_width == 0 ||
		theme->osd_workspace_switcher_boxes_height == 0;

	/* Dimensions */
	size_t workspace_count = wl_list_length(&group->workspaces);
	uint16_t marker_width = workspace_count * (rect_width + padding) - padding;
	uint16_t width = margin * 2 + (marker_width < 200 ? 200 : marker_width);
	uint16_t height = margin * (hide_boxes ? 2 : 3) + rect_height + font_height(&rc.font_osd);

	cairo_t *cairo;
	cairo_surface_t *surface;
	struct workspace *workspace;

	struct output *output;
	wl_list_for_each(output, &server.outputs, link) {
		if (!output_is_usable(output)) {
			continue;
		}
		if (workspaces_group_for_output(output) != group) {
			continue;
		}
		struct lab_data_buffer *buffer = buffer_create_cairo(width, height,
			output->wlr_output->scale);
		if (!buffer) {
			wlr_log(WLR_ERROR, "Failed to allocate buffer for workspace OSD");
			continue;
		}

		cairo = cairo_create(buffer->surface);

		/* Background */
		set_cairo_color(cairo, theme->osd_bg_color);
		cairo_rectangle(cairo, 0, 0, width, height);
		cairo_fill(cairo);

		/* Border */
		set_cairo_color(cairo, theme->osd_border_color);
		struct wlr_fbox border_fbox = {
			.width = width,
			.height = height,
		};
		draw_cairo_border(cairo, border_fbox, theme->osd_border_width);

		/* Boxes */
		uint16_t x;
		if (!hide_boxes) {
			x = (width - marker_width) / 2;
			wl_list_for_each(workspace, &group->workspaces, link) {
				bool active = workspace == group->current;
				set_cairo_color(cairo, rc.theme->osd_label_text_color);
				struct wlr_fbox fbox = {
					.x = x,
					.y = margin,
					.width = rect_width,
					.height = rect_height,
				};
				draw_cairo_border(cairo, fbox,
					theme->osd_workspace_switcher_boxes_border_width);
				if (active) {
					cairo_rectangle(cairo, x, margin,
						rect_width, rect_height);
					cairo_fill(cairo);
				}
				x += rect_width + padding;
			}
		}

		/* Text */
		set_cairo_color(cairo, rc.theme->osd_label_text_color);
		PangoLayout *layout = pango_cairo_create_layout(cairo);
		pango_context_set_round_glyph_positions(pango_layout_get_context(layout), false);
		pango_layout_set_ellipsize(layout, PANGO_ELLIPSIZE_END);

		/* Center workspace indicator on the x axis */
		int req_width = font_width(&rc.font_osd, group->current->name);
		req_width = MIN(req_width, width - 2 * margin);
		x = (width - req_width) / 2;
		if (!hide_boxes) {
			cairo_move_to(cairo, x, margin * 2 + rect_height);
		} else {
			cairo_move_to(cairo, x, (height - font_height(&rc.font_osd)) / 2.0);
		}
		PangoFontDescription *desc = font_to_pango_desc(&rc.font_osd);
		//pango_font_description_set_weight(desc, PANGO_WEIGHT_BOLD);
		pango_layout_set_font_description(layout, desc);
		pango_layout_set_width(layout, req_width * PANGO_SCALE);
		pango_font_description_free(desc);
		pango_layout_set_text(layout, group->current->name, -1);
		pango_cairo_show_layout(cairo, layout);

		g_object_unref(layout);
		surface = cairo_get_target(cairo);
		cairo_surface_flush(surface);
		cairo_destroy(cairo);

		if (!output->workspace_osd) {
			output->workspace_osd = lab_wlr_scene_buffer_create(
				&server.scene->tree, NULL);
		}
		/* Position the whole thing */
		struct wlr_box output_box;
		wlr_output_layout_get_box(server.output_layout,
			output->wlr_output, &output_box);
		int lx = output_box.x + (output_box.width - width) / 2;
		int ly = output_box.y + (output_box.height - height) / 2;
		wlr_scene_node_set_position(&output->workspace_osd->node, lx, ly);
		wlr_scene_buffer_set_buffer(output->workspace_osd, &buffer->base);
		wlr_scene_buffer_set_dest_size(output->workspace_osd,
			buffer->logical_width, buffer->logical_height);

		/* And finally drop the buffer so it will get destroyed on OSD hide */
		wlr_buffer_drop(&buffer->base);
	}
}

static struct workspace *
workspace_find_by_name(struct workspace_group *group, const char *name)
{
	struct workspace *workspace;

	/* by index */
	size_t parsed_index = parse_workspace_index(name);
	if (parsed_index) {
		size_t index = 0;
		wl_list_for_each(workspace, &group->workspaces, link) {
			if (parsed_index == ++index) {
				return workspace;
			}
		}
	}

	/* by name */
	wl_list_for_each(workspace, &group->workspaces, link) {
		if (!strcmp(workspace->name, name)) {
			return workspace;
		}
	}

	wlr_log(WLR_ERROR, "Workspace '%s' not found", name);
	return NULL;
}

static void
handle_ext_workspace_commit(struct wl_listener *listener, void *data)
{
	struct wlr_ext_workspace_v1_commit_event *event = data;

	struct wlr_ext_workspace_v1_request *req;
	wl_list_for_each(req, event->requests, link) {
		switch (req->type) {
		case WLR_EXT_WORKSPACE_V1_REQUEST_ACTIVATE: {
			if (!req->activate.workspace) {
				break;
			}
			struct workspace *workspace = req->activate.workspace->data;
			workspaces_switch_to(workspace, /* update_focus */ true);
			wlr_log(WLR_INFO, "activating workspace %s", workspace->name);
			break;
		}
		case WLR_EXT_WORKSPACE_V1_REQUEST_CREATE_WORKSPACE:
			/* Only dynamic groups advertise the capability */
			if (req->create_workspace.group && dynamic()) {
				workspaces_add(req->create_workspace.group->data);
			}
			break;
		case WLR_EXT_WORKSPACE_V1_REQUEST_REMOVE:
			if (req->remove.workspace && dynamic()) {
				workspaces_remove(req->remove.workspace->data);
			}
			break;
		default:
			break;
		}
	}
}

/* Internal API */
static struct workspace *
add_workspace(struct workspace_group *group, const char *name)
{
	struct workspace *workspace = znew(*workspace);
	workspace->group = group;
	workspace->name = xstrdup(name);
	workspace->tree = lab_wlr_scene_tree_create(server.workspace_tree);
	workspace->view_trees[VIEW_LAYER_ALWAYS_ON_BOTTOM] =
		lab_wlr_scene_tree_create(workspace->tree);
	workspace->view_trees[VIEW_LAYER_NORMAL] =
		lab_wlr_scene_tree_create(workspace->tree);
	workspace->view_trees[VIEW_LAYER_ALWAYS_ON_TOP] =
		lab_wlr_scene_tree_create(workspace->tree);
	wl_list_append(&group->workspaces, &workspace->link);
	wlr_scene_node_set_enabled(&workspace->tree->node, false);

	if (group->ext_group) {
		uint32_t caps = EXT_WORKSPACE_HANDLE_V1_WORKSPACE_CAPABILITIES_ACTIVATE;
		if (dynamic()) {
			caps |= EXT_WORKSPACE_HANDLE_V1_WORKSPACE_CAPABILITIES_REMOVE;
		}
		workspace->ext_workspace = wlr_ext_workspace_handle_v1_create(
			server.workspaces.ext_manager, /*id*/ NULL, caps);
		workspace->ext_workspace->data = workspace;
		wlr_ext_workspace_handle_v1_set_group(
			workspace->ext_workspace, group->ext_group);
		wlr_ext_workspace_handle_v1_set_name(workspace->ext_workspace, name);
	}
	return workspace;
}

static void
destroy_workspace(struct workspace *workspace)
{
	desktop_overview_workspace_destroyed(workspace);
	wlr_scene_node_destroy(&workspace->tree->node);
	zfree(workspace->name);
	wl_list_remove(&workspace->link);

	if (workspace->ext_workspace) {
		wlr_ext_workspace_handle_v1_destroy(workspace->ext_workspace);
	}
	free(workspace);
}

/*
 * The workspace at index in group. Dynamic groups grow to have it,
 * static ones give their last workspace instead.
 */
static struct workspace *
group_workspace_at(struct workspace_group *group, size_t index)
{
	size_t i = 0;
	struct workspace *workspace;
	wl_list_for_each(workspace, &group->workspaces, link) {
		if (i++ == index) {
			return workspace;
		}
	}
	if (!dynamic()) {
		return wl_container_of(group->workspaces.prev, workspace, link);
	}
	while (i <= index) {
		char *name = name_for_index(i++);
		workspace = add_workspace(group, name);
		free(name);
	}
	return workspace;
}

static struct workspace_group *
group_create(struct output *output, bool with_ext)
{
	struct workspace_group *group = znew(*group);
	group->output = output;
	wl_list_init(&group->workspaces);
	if (with_ext) {
		group->ext_group = wlr_ext_workspace_group_handle_v1_create(
			server.workspaces.ext_manager, dynamic()
				? EXT_WORKSPACE_GROUP_HANDLE_V1_GROUP_CAPABILITIES_CREATE_WORKSPACE
				: 0);
		group->ext_group->data = group;
	}

	struct workspace_config *conf;
	wl_list_for_each(conf, &rc.workspace_config.workspaces, link) {
		add_workspace(group, conf->name);
	}

	/*
	 * After adding workspaces, check if there is an initial workspace
	 * selected and set that as the initial workspace.
	 */
	char *initial_name = rc.workspace_config.initial_workspace_name;
	struct workspace *initial = NULL;
	if (initial_name) {
		initial = workspace_find_by_name(group, initial_name);
	}
	if (!initial) {
		initial = wl_container_of(group->workspaces.next, initial, link);
	}
	group->current = initial;
	wlr_scene_node_set_enabled(&initial->tree->node, true);
	set_active(initial, true);

	wl_list_append(&server.workspaces.groups, &group->link);
	if (output && group->ext_group) {
		wlr_ext_workspace_group_handle_v1_output_enter(
			group->ext_group, output->wlr_output);
	}
	return group;
}

static void
group_destroy(struct workspace_group *group)
{
	struct workspace *workspace, *tmp;
	wl_list_for_each_safe(workspace, tmp, &group->workspaces, link) {
		destroy_workspace(workspace);
	}
	if (group->ext_group) {
		wlr_ext_workspace_group_handle_v1_destroy(group->ext_group);
	}
	wl_list_remove(&group->link);
	free(group);
}

static struct workspace *
get_prev(struct workspace *current, struct wl_list *workspaces, bool wrap)
{
	struct wl_list *target_link = current->link.prev;
	if (target_link == workspaces) {
		/* Current workspace is the first one */
		if (!wrap) {
			return NULL;
		}
		/* Roll over */
		target_link = target_link->prev;
	}
	return wl_container_of(target_link, current, link);
}

static struct workspace *
get_next(struct workspace *current, struct wl_list *workspaces, bool wrap)
{
	struct wl_list *target_link = current->link.next;
	if (target_link == workspaces) {
		/* Current workspace is the last one */
		if (!wrap) {
			return NULL;
		}
		/* Roll over */
		target_link = target_link->next;
	}
	return wl_container_of(target_link, current, link);
}

static bool
workspace_has_views(struct workspace *workspace)
{
	struct view *view;

	for_each_view(view, &server.views, LAB_VIEW_CRITERIA_NO_OMNIPRESENT) {
		if (view->workspace == workspace) {
			return true;
		}
	}
	return false;
}

/*
 * A workspace is occupied while it holds a window, mapped or minimized.
 * Omnipresent windows belong to no workspace in particular.
 */
static bool
workspace_is_occupied(struct workspace *workspace)
{
	struct view *view;
	wl_list_for_each(view, &server.views, link) {
		if (view->workspace == workspace
				&& !view->visible_on_all_workspaces
				&& (view->mapped || view->minimized)) {
			return true;
		}
	}
	return false;
}

static struct workspace *
get_adjacent_occupied(struct workspace *current, struct wl_list *workspaces,
		bool wrap, bool reverse)
{
	struct wl_list *start = &current->link;
	struct wl_list *link = reverse ? start->prev : start->next;
	bool has_wrapped = false;

	while (true) {
		/* Handle list boundaries */
		if (link == workspaces) {
			if (!wrap) {
				break;  /* No wrapping allowed - stop searching */
			}
			if (has_wrapped) {
				break;  /* Already wrapped once - stop to prevent infinite loop */
			}
			/* Wrap around */
			link = reverse ? workspaces->prev : workspaces->next;
			has_wrapped = true;
			continue;
		}

		/* Get the workspace */
		struct workspace *target = wl_container_of(link, target, link);

		/* Check if we've come full circle */
		if (link == start) {
			break;
		}

		/* Check if it's occupied (and not current) */
		if (target != current && workspace_has_views(target)) {
			return target;
		}

		/* Move to next/prev */
		link = reverse ? link->prev : link->next;
	}

	return NULL;  /* No occupied workspace found */
}

static struct workspace *
get_prev_occupied(struct workspace *current, struct wl_list *workspaces, bool wrap)
{
	return get_adjacent_occupied(current, workspaces, wrap, true);
}

static struct workspace *
get_next_occupied(struct workspace *current, struct wl_list *workspaces, bool wrap)
{
	return get_adjacent_occupied(current, workspaces, wrap, false);
}

static int
_osd_handle_timeout(void *data)
{
	struct seat *seat = data;
	workspaces_osd_hide(seat);
	/* Don't re-check */
	return 0;
}

static void
_osd_show(struct workspace_group *group)
{
	if (!rc.workspace_config.popuptime) {
		return;
	}

	_osd_update(group);
	struct output *output;
	wl_list_for_each(output, &server.outputs, link) {
		if (output_is_usable(output) && output->workspace_osd
				&& workspaces_group_for_output(output) == group) {
			wlr_scene_node_set_enabled(&output->workspace_osd->node, true);
		}
	}
	if (keyboard_get_all_modifiers(&server.seat)
			&& !rc.workspace_config.popup_dots) {
		/* Hidden by release of all modifiers */
		server.seat.workspace_osd_shown_by_modifier = true;
	} else {
		/* Hidden by timer */
		if (!server.seat.workspace_osd_timer) {
			server.seat.workspace_osd_timer = wl_event_loop_add_timer(
				server.wl_event_loop, _osd_handle_timeout, &server.seat);
		}
		wl_event_source_timer_update(server.seat.workspace_osd_timer,
			rc.workspace_config.popuptime);
	}
}

/* Workspaces are named by their position */
static void
group_rename(struct workspace_group *group)
{
	size_t index = 0;
	struct workspace *workspace;
	wl_list_for_each(workspace, &group->workspaces, link) {
		char *name = name_for_index(index++);
		set_name(workspace, name);
		free(name);
	}
}

/* Public API */
bool
workspaces_dynamic(void)
{
	return dynamic();
}

bool
workspace_is_empty(struct workspace *workspace)
{
	return !workspace_is_occupied(workspace);
}

/*
 * Dynamic workspaces, as on macOS: they are added and removed on request
 * and stay while empty.
 */
struct workspace *
workspaces_add(struct workspace_group *group)
{
	assert(group);
	if (!dynamic()) {
		return NULL;
	}
	char *name = name_for_index(wl_list_length(&group->workspaces));
	struct workspace *workspace = add_workspace(group, name);
	free(name);
	return workspace;
}

void
workspaces_remove(struct workspace *workspace)
{
	assert(workspace);
	struct workspace_group *group = workspace->group;
	if (!dynamic() || wl_list_length(&group->workspaces) < 2) {
		return;
	}

	/* Its windows go to the workspace on the left, or on the right */
	struct workspace *neighbour = wl_container_of(
		workspace->link.prev == &group->workspaces
			? workspace->link.next : workspace->link.prev,
		neighbour, link);

	overlay_finish(&server.seat);
	/* The window switcher keeps a place in the tree of the window it shows */
	cycle_finish(/*switch_focus*/ false);
	if (group->current == workspace) {
		/*
		 * The window you work in goes along and keeps the keyboard. It
		 * is not on the neighbour yet, where the switch would look
		 * for a window to give the keyboard to.
		 */
		struct view *active_view = server.active_view;
		workspaces_switch_to(neighbour, /* update_focus */
			!active_view || active_view->workspace != workspace);
	}
	/*
	 * A window that changes workspaces is put on top there. Raising every
	 * window of the neighbour from the back brings those that come and
	 * those that were there into the order of server.views.
	 */
	struct view *view;
	wl_list_for_each_reverse(view, &server.views, link) {
		if (view->workspace == workspace) {
			view_move_to_workspace(view, neighbour);
		}
		if (view->workspace == neighbour) {
			wlr_scene_node_raise_to_top(&view->scene_tree->node);
		}
	}
	/* A fullscreen window among them hides the panel */
	desktop_update_top_layer_visibility();
	/* The switch looked for the window under the pointer before they came */
	cursor_update_focus();
	if (group->last == workspace) {
		group->last = NULL;
	}
	destroy_workspace(workspace);
	group_rename(group);
}

void
workspaces_init(void)
{
	server.workspaces.ext_manager = wlr_ext_workspace_manager_v1_create(
		server.wl_display, EXT_WORKSPACES_VERSION);

	server.workspaces.on_ext_manager.commit.notify = handle_ext_workspace_commit;
	wl_signal_add(&server.workspaces.ext_manager->events.commit,
		&server.workspaces.on_ext_manager.commit);

	/* Changing either needs a restart */
	server.workspaces.per_output = rc.workspace_config.per_output;
	server.workspaces.dynamic = rc.workspace_config.dynamic;

	wl_list_init(&server.workspaces.groups);

	/*
	 * Without perOutput the global group is the only one and spans all
	 * outputs. With it, the global group only holds views that are on
	 * no output and is not announced to clients.
	 */
	server.workspaces.global =
		group_create(NULL, /* with_ext */ !per_output());
}

struct workspace *
workspaces_current(void)
{
	if (!per_output()) {
		return server.workspaces.global->current;
	}
	return workspaces_group_for_output(output_nearest_to_cursor())->current;
}

struct workspace_group *
workspaces_group_for_output(struct output *output)
{
	if (output && output->workspace_group) {
		return output->workspace_group;
	}
	return server.workspaces.global;
}

bool
workspace_is_visible(struct workspace *workspace)
{
	return workspace && workspace == workspace->group->current;
}

void
workspaces_output_added(struct output *output)
{
	if (!per_output()) {
		output->workspace_group = server.workspaces.global;
		wlr_ext_workspace_group_handle_v1_output_enter(
			server.workspaces.global->ext_group, output->wlr_output);
		return;
	}
	if (!output->workspace_group) {
		output->workspace_group = group_create(output, /* with_ext */ true);
	}
}

void
workspaces_output_removed(struct output *output)
{
	workspace_slide_cancel(output);
	/*
	 * The window switcher keeps a place in the tree of the window it shows.
	 * The overview gives the keyboard back when it closes, and must not
	 * find the window parked below.
	 */
	cycle_finish(/*switch_focus*/ false);
	desktop_overview_close(/*animate*/ false);
	struct workspace_group *group = output->workspace_group;
	if (!group) {
		return;
	}
	output->workspace_group = NULL;

	if (!per_output()) {
		wlr_ext_workspace_group_handle_v1_output_leave(
			group->ext_group, output->wlr_output);
		return;
	}

	/*
	 * Park the views in the global group, keeping their workspace
	 * index. Rearranging the layout then moves them to the output
	 * they end up on (see workspaces_view_output_changed()).
	 */
	struct workspace_group *global = server.workspaces.global;
	struct view *view;
	wl_list_for_each(view, &server.views, link) {
		if (!view->workspace || view->workspace->group != group) {
			continue;
		}
		struct workspace *target = view->visible_on_all_workspaces
			? global->current
			: group_workspace_at(global, workspace_index(view->workspace));
		view_move_to_workspace(view, target);
	}
	group_destroy(group);
}

void
workspaces_view_output_changed(struct view *view)
{
	if (!per_output() || !view->workspace) {
		return;
	}
	struct workspace_group *target = workspaces_group_for_output(view->output);
	if (view->workspace->group == target) {
		return;
	}
	struct workspace *workspace = target->current;
	if (view->adjusting_for_layout_change && !view->visible_on_all_workspaces) {
		workspace = group_workspace_at(target, workspace_index(view->workspace));
	}
	view_move_to_workspace(view, workspace);
}

/*
 * update_focus should normally be set to true. It is set to false only
 * when this function is called from desktop_focus_view(), in order to
 * avoid unnecessary extra focus changes and possible recursion.
 */
void
workspaces_switch_to(struct workspace *target, bool update_focus)
{
	assert(target);
	struct workspace_group *group = target->group;
	if (target == group->current) {
		return;
	}
	bool forward = workspace_index(target) > workspace_index(group->current);
	workspace_slide_prepare(group);

	/* Disable the old workspace */
	wlr_scene_node_set_enabled(&group->current->tree->node, false);
	set_active(group->current, false);

	/*
	 * Move Omnipresent views to new workspace.
	 * Not using for_each_view() since it skips views that
	 * view_is_focusable() returns false (e.g. Conky).
	 */
	struct view *view;
	wl_list_for_each_reverse(view, &server.views, link) {
		if (view->visible_on_all_workspaces
				&& view->workspace && view->workspace->group == group) {
			view_move_to_workspace(view, target);
		}
	}

	/* Enable the new workspace */
	wlr_scene_node_set_enabled(&target->tree->node, true);

	/* Save the last visited workspace */
	group->last = group->current;

	/* Make sure new views will spawn on the new workspace */
	group->current = target;

	struct view *grabbed_view = server.grabbed_view;
	if (grabbed_view && grabbed_view->workspace
			&& grabbed_view->workspace->group == group) {
		view_move_to_workspace(grabbed_view, target);
	}

	/*
	 * Make sure we are focusing what the user sees. Only refocus if
	 * the focus is not already on an omnipresent view. With a group
	 * per output, focus the topmost window of the new workspace.
	 */
	if (update_focus) {
		struct view *active_view = server.active_view;
		if (!(active_view && active_view->visible_on_all_workspaces
				&& active_view->workspace->group == group)) {
			struct view *topmost = NULL;
			if (per_output()) {
				for_each_view(view, &server.views,
						LAB_VIEW_CRITERIA_CURRENT_WORKSPACE) {
					/* A passive popup keeps the keyboard, but isn't given it */
					if (view->workspace == target && !view->minimized
							&& (!view_is_passive_popup(view)
								|| view == active_view)) {
						topmost = view;
						break;
					}
				}
			}
			if (topmost) {
				desktop_focus_view(topmost, /*raise*/ true);
			} else {
				desktop_focus_topmost_view();
			}
		}
	}

	workspace_slide_start(group, forward);

	/* And finally show the OSD */
	_osd_show(group);

	/*
	 * Make sure we are not carrying around a
	 * cursor image from the previous desktop
	 */
	cursor_update_focus();

	/* Ensure that only currently visible fullscreen windows hide the top layer */
	desktop_update_top_layer_visibility();

	set_active(target, true);

	show_desktop_reset();
}

void
workspaces_osd_hide(struct seat *seat)
{
	assert(seat);
	struct output *output;
	wl_list_for_each(output, &server.outputs, link) {
		if (!output->workspace_osd) {
			continue;
		}
		wlr_scene_node_set_enabled(&output->workspace_osd->node, false);
		wlr_scene_buffer_set_buffer(output->workspace_osd, NULL);
	}
	seat->workspace_osd_shown_by_modifier = false;

	/* Update the cursor focus in case it was on top of the OSD before */
	cursor_update_focus();
}

struct workspace *
workspaces_find(struct workspace *anchor, const char *name, bool wrap)
{
	assert(anchor);
	if (!name) {
		return NULL;
	}
	struct workspace_group *group = anchor->group;
	struct wl_list *workspaces = &group->workspaces;

	if (!strcasecmp(name, "current")) {
		return anchor;
	} else if (!strcasecmp(name, "last")) {
		return group->last;
	} else if (!strcasecmp(name, "left")) {
		return get_prev(anchor, workspaces, wrap);
	} else if (!strcasecmp(name, "right")) {
		return get_next(anchor, workspaces, wrap);
	} else if (!strcasecmp(name, "left-occupied")) {
		return get_prev_occupied(anchor, workspaces, wrap);
	} else if (!strcasecmp(name, "right-occupied")) {
		return get_next_occupied(anchor, workspaces, wrap);
	}
	return workspace_find_by_name(group, name);
}

static void
group_reconfigure(struct workspace_group *group)
{
	if (dynamic()) {
		/* Names follow the positions, the number is up to the user */
		group_rename(group);
		return;
	}

	/*
	 * Compare actual workspace list with the new desired configuration to:
	 *   - Update names
	 *   - Add workspaces if more workspaces are desired
	 *   - Destroy workspaces if fewer workspace are desired
	 */

	struct wl_list *workspace_link = group->workspaces.next;

	struct workspace_config *conf;
	wl_list_for_each(conf, &rc.workspace_config.workspaces, link) {
		struct workspace *workspace = wl_container_of(
			workspace_link, workspace, link);

		if (workspace_link == &group->workspaces) {
			/* # of configured workspaces increased */
			wlr_log(WLR_DEBUG, "Adding workspace \"%s\"",
				conf->name);
			add_workspace(group, conf->name);
			continue;
		}
		if (strcmp(workspace->name, conf->name)) {
			/* Workspace is renamed */
			wlr_log(WLR_DEBUG, "Renaming workspace \"%s\" to \"%s\"",
				workspace->name, conf->name);
			set_name(workspace, conf->name);
		}
		workspace_link = workspace_link->next;
	}

	if (workspace_link == &group->workspaces) {
		return;
	}

	/* # of configured workspaces decreased */
	overlay_finish(&server.seat);
	struct workspace *first_workspace =
		wl_container_of(group->workspaces.next, first_workspace, link);

	while (workspace_link != &group->workspaces) {
		struct workspace *workspace = wl_container_of(
			workspace_link, workspace, link);

		wlr_log(WLR_DEBUG, "Destroying workspace \"%s\"",
			workspace->name);

		struct view *view;
		wl_list_for_each(view, &server.views, link) {
			if (view->workspace == workspace) {
				view_move_to_workspace(view, first_workspace);
			}
		}

		if (group->current == workspace) {
			workspaces_switch_to(first_workspace,
				/* update_focus */ true);
		}
		if (group->last == workspace) {
			group->last = first_workspace;
		}

		workspace_link = workspace_link->next;
		destroy_workspace(workspace);
	}
}

void
workspaces_reconfigure(void)
{
	/* Drawn with the old theme and maybe for groups about to change */
	desktop_overview_close(/*animate*/ false);
	if (rc.workspace_config.per_output != server.workspaces.per_output
			|| rc.workspace_config.dynamic != server.workspaces.dynamic) {
		wlr_log(WLR_ERROR, "<desktops perOutput=\"\" dynamic=\"\"> "
			"changes take effect after a restart");
	}
	struct workspace_group *group;
	wl_list_for_each(group, &server.workspaces.groups, link) {
		group_reconfigure(group);
	}
}

void
workspaces_destroy(void)
{
	struct workspace_group *group, *tmp;
	wl_list_for_each_safe(group, tmp, &server.workspaces.groups, link) {
		group_destroy(group);
	}
	assert(wl_list_empty(&server.workspaces.groups));
	server.workspaces.global = NULL;
	wl_list_remove(&server.workspaces.on_ext_manager.commit.link);
}
