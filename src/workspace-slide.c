// SPDX-License-Identifier: GPL-2.0-only
#define _POSIX_C_SOURCE 200809L
#include "workspace-slide.h"
#include <math.h>
#include <stdlib.h>
#include <time.h>
#include <wlr/render/allocator.h>
#include <wlr/render/swapchain.h>
#include <wlr/types/wlr_buffer.h>
#include <wlr/types/wlr_output_layout.h>
#include <wlr/util/log.h>
#include <scenefx/types/wlr_scene.h>
#include "common/macros.h"
#include "common/mem.h"
#include "common/scene-helpers.h"
#include "desktop-overview.h"
#include "config/rcxml.h"
#include "labwc.h"
#include "output.h"
#include "session-lock.h"
#include "workspaces.h"

struct workspace_slide {
	struct wlr_buffer *from_buffer;
	struct wlr_scene_tree *tree;
	struct wlr_scene_buffer *from;
	struct wlr_scene_buffer *to;
	struct wlr_box box; /* the output in layout coordinates */
	bool forward;
	struct timespec start;
};

/*
 * The macOS-like curve the Dodo desktop uses elsewhere too:
 * cubic-bezier(0.25, 1, 0.5, 1), quick to start and long to settle.
 */
static double
bezier(double p1, double p2, double t)
{
	double u = 1 - t;
	return 3 * u * u * t * p1 + 3 * u * t * t * p2 + t * t * t;
}

double
workspace_slide_ease(double x)
{
	double lo = 0, hi = 1, t = x;
	for (int i = 0; i < 24; i++) {
		t = (lo + hi) / 2;
		if (bezier(0.25, 0.5, t) < x) {
			lo = t;
		} else {
			hi = t;
		}
	}
	return bezier(1, 1, t);
}

static double
elapsed_ms(const struct timespec *start)
{
	struct timespec now;
	clock_gettime(CLOCK_MONOTONIC, &now);
	return (now.tv_sec - start->tv_sec) * 1000.0
		+ (now.tv_nsec - start->tv_nsec) / 1e6;
}

static bool
reject_input(struct wlr_scene_buffer *buffer, double *sx, double *sy)
{
	return false;
}

static bool
can_slide(struct output *output)
{
	return rc.workspace_config.slide_time > 0
		&& output_is_usable(output)
		&& output->wlr_output->swapchain
		&& output->wlr_output->transform == WL_OUTPUT_TRANSFORM_NORMAL
		&& !server.session_lock_manager->locked;
}

static void
set_enabled(struct wlr_scene_node *node, bool enabled, bool *was)
{
	if (!node) {
		return;
	}
	if (was) {
		*was = node->enabled;
	}
	wlr_scene_node_set_enabled(node, enabled);
}

/* The output as it looks without what stays on top while sliding */
static struct wlr_buffer *
snapshot(struct output *output)
{
	return workspace_snapshot(output, NULL);
}

struct wlr_buffer *
workspace_snapshot(struct output *output, struct workspace *workspace)
{
	struct wlr_output *wlr_output = output->wlr_output;
	if (!wlr_output->swapchain) {
		return NULL;
	}
	struct wlr_swapchain *swapchain = wlr_swapchain_create(server.allocator,
		wlr_output->width, wlr_output->height,
		&wlr_output->swapchain->format);
	if (!swapchain) {
		return NULL;
	}

	struct wlr_scene_node *hide[] = {
		&output->layer_tree[2]->node,
		&output->layer_tree[3]->node,
		&output->layer_popup_tree->node,
		&output->cycle_osd_tree->node,
		&server.menu_tree->node,
		&server.cycle_preview_tree->node,
		output->workspace_osd ? &output->workspace_osd->node : NULL,
		desktop_overview_node(),
		/* A slide still running is drawn over the workspace trees */
		output->workspace_slide && output->workspace_slide->tree
			? &output->workspace_slide->tree->node : NULL,
	};
	bool was[ARRAY_SIZE(hide)] = { 0 };
	for (size_t i = 0; i < ARRAY_SIZE(hide); i++) {
		set_enabled(hide[i], false, &was[i]);
	}

	/* Another workspace of the group is shown in place of the current one */
	struct workspace *current = workspace ? workspace->group->current : NULL;
	bool swap = current && workspace != current;
	bool workspace_was = false;
	if (swap) {
		wlr_scene_node_set_enabled(&current->tree->node, false);
		set_enabled(&workspace->tree->node, true, &workspace_was);
	}

	/* A software cursor would be drawn in, and slide along */
	bool cursor_visible[16] = { 0 };
	size_t n = 0;
	struct wlr_output_cursor *cursor;
	wl_list_for_each(cursor, &wlr_output->cursors, link) {
		if (n < ARRAY_SIZE(cursor_visible)) {
			cursor_visible[n++] = cursor->visible;
			cursor->visible = false;
		}
	}

	struct wlr_output_state state;
	wlr_output_state_init(&state);
	struct wlr_scene_output_state_options options = { .swapchain = swapchain };
	struct wlr_buffer *buffer = NULL;
	/*
	 * Always render into our swapchain: with direct scanout, an output
	 * covered by one client buffer (the wallpaper of an empty workspace)
	 * would hand out that buffer itself
	 */
	bool scanout = server.scene->WLR_PRIVATE.direct_scanout;
	server.scene->WLR_PRIVATE.direct_scanout = false;
	if (wlr_scene_output_build_state(output->scene_output, &state, &options)
			&& state.buffer) {
		buffer = wlr_buffer_lock(state.buffer);
	}
	server.scene->WLR_PRIVATE.direct_scanout = scanout;
	wlr_output_state_finish(&state);
	wlr_swapchain_destroy(swapchain);

	if (swap) {
		wlr_scene_node_set_enabled(&workspace->tree->node, workspace_was);
		wlr_scene_node_set_enabled(&current->tree->node, true);
	}
	for (size_t i = 0; i < ARRAY_SIZE(hide); i++) {
		set_enabled(hide[i], was[i], NULL);
	}
	n = 0;
	wl_list_for_each(cursor, &wlr_output->cursors, link) {
		if (n < ARRAY_SIZE(cursor_visible)) {
			cursor->visible = cursor_visible[n++];
		}
	}
	/* The real output has not seen this render: draw it all again */
	struct wlr_scene_output *scene_output = output->scene_output;
	wlr_damage_ring_add_whole(&scene_output->damage_ring);
	pixman_region32_union_rect(&scene_output->WLR_PRIVATE.pending_commit_damage,
		&scene_output->WLR_PRIVATE.pending_commit_damage, 0, 0,
		wlr_output->width, wlr_output->height);
	wlr_output_schedule_frame(wlr_output);
	return buffer;
}

static void
slide_destroy(struct output *output)
{
	struct workspace_slide *slide = output->workspace_slide;
	if (!slide) {
		return;
	}
	if (slide->tree) {
		wlr_scene_node_destroy(&slide->tree->node);
	}
	if (slide->from_buffer) {
		wlr_buffer_unlock(slide->from_buffer);
	}
	free(slide);
	output->workspace_slide = NULL;
}

void
workspace_slide_cancel(struct output *output)
{
	slide_destroy(output);
}

void
workspace_slide_prepare(struct workspace_group *group)
{
	struct output *output;
	wl_list_for_each(output, &server.outputs, link) {
		if (workspaces_group_for_output(output) != group) {
			continue;
		}
		/* A slide still running ends where it is going */
		slide_destroy(output);
		if (!can_slide(output)) {
			continue;
		}
		struct wlr_buffer *from = snapshot(output);
		if (!from) {
			continue;
		}
		struct workspace_slide *slide = znew(*slide);
		slide->from_buffer = from;
		output->workspace_slide = slide;
	}
}

static void
place(struct workspace_slide *slide, double progress)
{
	struct wlr_box *box = &slide->box;
	int off = (int)lround(progress * box->width);
	int rest = box->width - off;
	double from_w = slide->from->buffer->width;
	double to_w = slide->to->buffer->width;
	double from_h = slide->from->buffer->height;
	double to_h = slide->to->buffer->height;
	double from_scale = from_w / box->width;
	double to_scale = to_w / box->width;

	wlr_scene_node_set_enabled(&slide->from->node, rest > 0);
	wlr_scene_node_set_enabled(&slide->to->node, off > 0);
	if (rest > 0) {
		/* The old workspace keeps the part that has not left yet */
		struct wlr_fbox src = {
			.x = slide->forward ? off * from_scale : 0,
			.width = rest * from_scale,
			.height = from_h,
		};
		wlr_scene_buffer_set_source_box(slide->from, &src);
		wlr_scene_buffer_set_dest_size(slide->from, rest, box->height);
		wlr_scene_node_set_position(&slide->from->node,
			box->x + (slide->forward ? 0 : off), box->y);
	}
	if (off > 0) {
		/* The new one shows the part that has come in */
		struct wlr_fbox src = {
			.x = slide->forward ? 0 : rest * to_scale,
			.width = off * to_scale,
			.height = to_h,
		};
		wlr_scene_buffer_set_source_box(slide->to, &src);
		wlr_scene_buffer_set_dest_size(slide->to, off, box->height);
		wlr_scene_node_set_position(&slide->to->node,
			box->x + (slide->forward ? rest : 0), box->y);
	}
}

void
workspace_slide_start(struct workspace_group *group, bool forward)
{
	struct output *output;
	wl_list_for_each(output, &server.outputs, link) {
		struct workspace_slide *slide = output->workspace_slide;
		if (!slide || slide->tree || workspaces_group_for_output(output) != group) {
			continue;
		}
		struct wlr_buffer *to = snapshot(output);
		if (!to) {
			slide_destroy(output);
			continue;
		}
		wlr_output_layout_get_box(server.output_layout,
			output->wlr_output, &slide->box);
		slide->forward = forward;

		/* Over the windows, under the panel */
		slide->tree = lab_wlr_scene_tree_create(&server.scene->tree);
		wlr_scene_node_place_below(&slide->tree->node,
			&output->layer_tree[2]->node);
		slide->from = lab_wlr_scene_buffer_create(slide->tree, slide->from_buffer);
		slide->to = lab_wlr_scene_buffer_create(slide->tree, to);
		wlr_buffer_unlock(to);
		slide->from->point_accepts_input = reject_input;
		slide->to->point_accepts_input = reject_input;

		clock_gettime(CLOCK_MONOTONIC, &slide->start);
		place(slide, 0);
		wlr_output_schedule_frame(output->wlr_output);
	}
}

void
workspace_slide_frame(struct output *output)
{
	struct workspace_slide *slide = output->workspace_slide;
	if (!slide || !slide->tree) {
		return;
	}
	double x = elapsed_ms(&slide->start) / rc.workspace_config.slide_time;
	if (x >= 1) {
		slide_destroy(output);
		return;
	}
	place(slide, workspace_slide_ease(x));
	wlr_output_schedule_frame(output->wlr_output);
}
