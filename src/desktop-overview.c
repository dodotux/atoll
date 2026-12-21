// SPDX-License-Identifier: GPL-2.0-only
#define _POSIX_C_SOURCE 200809L
#include "desktop-overview.h"
#include <assert.h>
#include <cairo.h>
#include <math.h>
#include <pango/pangocairo.h>
#include <stdlib.h>
#include <time.h>
#include <wlr/render/allocator.h>
#include <wlr/render/swapchain.h>
#include <wlr/render/wlr_renderer.h>
#include <wlr/types/wlr_buffer.h>
#include <wlr/types/wlr_output_layout.h>
#include <wlr/util/log.h>
#include <scenefx/types/wlr_scene.h>
#include "buffer.h"
#include "common/font.h"
#include "common/graphic-helpers.h"
#include "common/list.h"
#include "common/macros.h"
#include "common/mem.h"
#include "common/scene-helpers.h"
#include "config/rcxml.h"
#include "input/cursor.h"
#include "labwc.h"
#include "node.h"
#include "output.h"
#include "session-lock.h"
#include "theme.h"
#include "workspace-slide.h"
#include "workspaces.h"

#define OPEN_MS 250.0
#define CLOSE_MS 200.0

/* Geometry in logical pixels */
#define TOP 28          /* from the top of the output to the strip */
#define DROP 24         /* how far the strip comes down while opening */
#define SHADOW 24       /* room for the strip's shadow around it */
#define PAD 16          /* inside the strip */
#define GAP 18          /* between thumbnails */
#define LABEL_GAP 7     /* between a thumbnail and its name */
#define STRIP_RADIUS 20
#define THUMB_RADIUS 10
#define RING 2          /* the frame of the selected thumbnail */
#define GLOW 3          /* and the soft ring around it */
#define REMOVE_SIZE 22  /* the "x" button */
#define DIM 0.38f

enum overview_item_kind {
	OVERVIEW_ITEM_DESKTOP,
	OVERVIEW_ITEM_ADD,
	OVERVIEW_ITEM_REMOVE,
	OVERVIEW_ITEM_STRIP, /* the strip between thumbnails: does nothing */
};

struct overview_item {
	struct wl_list link; /* struct overview.items */
	enum overview_item_kind kind;
	struct workspace *workspace; /* the desktop shown or removed */
	struct wlr_scene_tree *tree;
	struct wlr_scene_rect *hitbox;
	struct wlr_scene_rect *ring;
	struct wlr_scene_rect *glow;
	struct overview_item *remove; /* a desktop's "x" */
	struct overview_item *owner;  /* the desktop of an "x" */
};

struct overview {
	struct output *output;
	struct workspace_group *group;
	struct workspace *opened_on;
	struct wlr_box box; /* the output in layout coordinates */
	struct wlr_scene_tree *tree;
	struct wlr_scene_buffer *dim; /* takes no input: clicks beside the strip reach the cursor code */
	struct wlr_scene_tree *strip;
	int strip_x;
	struct wl_list items;
	struct overview_item *selected;
	struct overview_item *hovered; /* the desktop whose "x" shows */
	struct lab_data_buffer *remove_buffer;

	double progress, from, to;
	struct timespec start;
	bool closing;
	bool pressed;
	bool busy; /* the overview itself adds or removes a desktop */
};

static struct overview *overview;

static double
elapsed_ms(const struct timespec *start)
{
	struct timespec now;
	clock_gettime(CLOCK_MONOTONIC, &now);
	return (now.tv_sec - start->tv_sec) * 1000.0
		+ (now.tv_nsec - start->tv_nsec) / 1e6;
}

static void
premultiply(const float *color, float alpha, float out[4])
{
	float a = color[3] * alpha;
	out[0] = color[0] * a;
	out[1] = color[1] * a;
	out[2] = color[2] * a;
	out[3] = a;
}

static float *
accent(void)
{
	return rc.theme->osd_window_switcher_thumbnail.item_active_border_color;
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

static bool
reject_input(struct wlr_scene_buffer *buffer, double *sx, double *sy)
{
	return false;
}

/*
 * Halve the snapshot until it is less than twice the thumbnail, then
 * scale it to the thumbnail: one bilinear step from 4K to a few hundred
 * pixels would only sample every tenth pixel and shimmer. Buffers are
 * allocated a little larger, 16 by 4 aligned, because llvmpipe reads past
 * the end of rows of other sizes; the image sits at their top left and
 * *box says how much of the result it covers.
 */
static struct wlr_buffer *
shrink(struct wlr_buffer *source, int width, int height, struct wlr_fbox *box)
{
	const struct wlr_drm_format *format =
		&overview->output->wlr_output->swapchain->format;
	struct wlr_buffer *current = wlr_buffer_lock(source);
	int cw = source->width, ch = source->height;
	while (cw != width || ch != height) {
		int w = cw / 2, h = ch / 2;
		if (w < width * 2 || h < height * 2) {
			w = width;
			h = height;
		}
		struct wlr_texture *texture =
			wlr_texture_from_buffer(server.renderer, current);
		struct wlr_buffer *next = NULL;
		if (texture) {
			/* Held by a lock from here on, as the snapshot is */
			struct wlr_buffer *created = wlr_allocator_create_buffer(
				server.allocator, (w + 15) & ~15, (h + 3) & ~3,
				format);
			if (created) {
				next = wlr_buffer_lock(created);
				wlr_buffer_drop(created);
			}
		}
		struct wlr_render_pass *pass = next
			? wlr_renderer_begin_buffer_pass(server.renderer, next, NULL)
			: NULL;
		if (pass) {
			wlr_render_pass_add_rect(pass, &(struct wlr_render_rect_options){
				.box = { .width = next->width, .height = next->height },
				.color = { 0, 0, 0, 0 },
				.blend_mode = WLR_RENDER_BLEND_MODE_NONE,
			});
			wlr_render_pass_add_texture(pass,
				&(struct wlr_render_texture_options){
					.texture = texture,
					.src_box = { .width = cw, .height = ch },
					.dst_box = { .width = w, .height = h },
					.filter_mode = WLR_SCALE_FILTER_BILINEAR,
					.blend_mode = WLR_RENDER_BLEND_MODE_NONE,
				});
		}
		bool ok = pass && wlr_render_pass_submit(pass);
		if (texture) {
			wlr_texture_destroy(texture);
		}
		wlr_buffer_unlock(current);
		if (!ok) {
			if (next) {
				wlr_buffer_unlock(next);
			}
			wlr_log(WLR_ERROR, "failed to scale a desktop thumbnail");
			return NULL;
		}
		current = next;
		cw = w;
		ch = h;
	}
	*box = (struct wlr_fbox){ .width = cw, .height = ch };
	return current;
}

/* The strip: a rounded panel with a shadow, the names and the "+" tile */
static struct lab_data_buffer *
draw_strip(int width, int height, int thumb_w, int thumb_h, bool with_add)
{
	struct theme *theme = rc.theme;
	float *text = theme->osd_label_text_color;
	int full_w = width + 2 * SHADOW, full_h = height + 2 * SHADOW;
	struct lab_data_buffer *buffer = buffer_create_cairo(full_w, full_h,
		overview->output->wlr_output->scale);
	if (!buffer) {
		return NULL;
	}
	cairo_t *cairo = cairo_create(buffer->surface);

	/* A soft shadow, a little lower than the strip */
	for (int i = SHADOW; i > 0; i -= 2) {
		cairo_set_source_rgba(cairo, 0.055, 0.15, 0.125,
			0.014 * (SHADOW - i + 2) / 2.0);
		rounded_rect(cairo, SHADOW - i, SHADOW - i + 8,
			width + 2 * i, height + 2 * i - 8, STRIP_RADIUS + i);
		cairo_fill(cairo);
	}

	rounded_rect(cairo, SHADOW + 0.5, SHADOW + 0.5, width - 1, height - 1,
		STRIP_RADIUS);
	float *bg = theme->osd_bg_color;
	cairo_set_source_rgba(cairo, bg[0], bg[1], bg[2], bg[3] * 0.9);
	cairo_fill_preserve(cairo);
	cairo_set_source_rgba(cairo, text[0], text[1], text[2], 0.14);
	cairo_set_line_width(cairo, 1);
	cairo_stroke(cairo);

	/* The names under the thumbnails, the current one bold */
	PangoLayout *layout = pango_cairo_create_layout(cairo);
	int x = SHADOW + PAD;
	int label_y = SHADOW + PAD + thumb_h + LABEL_GAP;
	struct workspace *workspace;
	wl_list_for_each(workspace, &overview->group->workspaces, link) {
		bool current = workspace == overview->group->current;
		PangoFontDescription *desc = font_to_pango_desc(&rc.font_osd);
		pango_font_description_set_weight(desc,
			current ? PANGO_WEIGHT_SEMIBOLD : PANGO_WEIGHT_NORMAL);
		pango_layout_set_font_description(layout, desc);
		pango_font_description_free(desc);
		pango_layout_set_width(layout, thumb_w * PANGO_SCALE);
		pango_layout_set_ellipsize(layout, PANGO_ELLIPSIZE_END);
		pango_layout_set_alignment(layout, PANGO_ALIGN_CENTER);
		pango_layout_set_text(layout, workspace->name, -1);
		cairo_set_source_rgba(cairo, text[0], text[1], text[2],
			current ? 1.0 : 0.62);
		cairo_move_to(cairo, x, label_y);
		pango_cairo_show_layout(cairo, layout);
		x += thumb_w + GAP;
	}
	g_object_unref(layout);

	/* "+": a dashed tile in the accent colour */
	if (with_add) {
		float *a = accent();
		rounded_rect(cairo, x + 1, SHADOW + PAD + 1, thumb_w - 2,
			thumb_h - 2, THUMB_RADIUS);
		cairo_set_source_rgba(cairo, a[0], a[1], a[2], 0.1);
		cairo_fill_preserve(cairo);
		cairo_set_source_rgba(cairo, a[0], a[1], a[2], 0.55);
		cairo_set_line_width(cairo, 2);
		cairo_set_dash(cairo, (double[]){ 6, 4 }, 2, 0);
		cairo_stroke(cairo);
		cairo_set_dash(cairo, NULL, 0, 0);
		double cx = x + thumb_w / 2.0, cy = SHADOW + PAD + thumb_h / 2.0;
		double arm = MIN(thumb_h / 5.0, 14);
		cairo_set_source_rgba(cairo, a[0], a[1], a[2], 0.9);
		cairo_set_line_width(cairo, 2.5);
		cairo_set_line_cap(cairo, CAIRO_LINE_CAP_ROUND);
		cairo_move_to(cairo, cx - arm, cy);
		cairo_line_to(cairo, cx + arm, cy);
		cairo_move_to(cairo, cx, cy - arm);
		cairo_line_to(cairo, cx, cy + arm);
		cairo_stroke(cairo);
	}

	cairo_surface_flush(cairo_get_target(cairo));
	cairo_destroy(cairo);
	return buffer;
}

/* The "x" that removes a desktop: a small round button */
static struct lab_data_buffer *
draw_remove(void)
{
	struct theme *theme = rc.theme;
	float *text = theme->osd_label_text_color;
	struct lab_data_buffer *buffer = buffer_create_cairo(REMOVE_SIZE,
		REMOVE_SIZE, overview->output->wlr_output->scale);
	if (!buffer) {
		return NULL;
	}
	cairo_t *cairo = cairo_create(buffer->surface);
	double c = REMOVE_SIZE / 2.0;
	cairo_arc(cairo, c, c, c - 1, 0, 2 * G_PI);
	set_cairo_color(cairo, theme->osd_bg_color);
	cairo_fill_preserve(cairo);
	cairo_set_source_rgba(cairo, text[0], text[1], text[2], 0.3);
	cairo_set_line_width(cairo, 1);
	cairo_stroke(cairo);
	double arm = 3.5;
	cairo_set_source_rgba(cairo, text[0], text[1], text[2], 0.85);
	cairo_set_line_width(cairo, 1.6);
	cairo_set_line_cap(cairo, CAIRO_LINE_CAP_ROUND);
	cairo_move_to(cairo, c - arm, c - arm);
	cairo_line_to(cairo, c + arm, c + arm);
	cairo_move_to(cairo, c + arm, c - arm);
	cairo_line_to(cairo, c - arm, c + arm);
	cairo_stroke(cairo);
	cairo_surface_flush(cairo_get_target(cairo));
	cairo_destroy(cairo);
	return buffer;
}

static struct overview_item *
item_create(enum overview_item_kind kind, struct workspace *workspace,
		struct wlr_scene_tree *parent, int width, int height)
{
	struct overview_item *item = znew(*item);
	item->kind = kind;
	item->workspace = workspace;
	item->tree = lab_wlr_scene_tree_create(parent);
	node_descriptor_create(&item->tree->node, LAB_NODE_OVERVIEW_ITEM,
		NULL, item);
	item->hitbox = lab_wlr_scene_rect_create(item->tree, width, height,
		(float[4]){ 0 });
	wl_list_append(&overview->items, &item->link);
	return item;
}

static void
add_ring(struct overview_item *item, int width, int height)
{
	float none[4] = { 0 };
	item->glow = lab_wlr_scene_rect_create(item->tree,
		width + 2 * (RING + GLOW), height + 2 * (RING + GLOW), none);
	wlr_scene_rect_set_corner_radius(item->glow, THUMB_RADIUS + RING + GLOW);
	/* Frames, not tiles: the middle is cut out */
	wlr_scene_rect_set_clipped_region(item->glow, (struct clipped_region){
		.area = { GLOW, GLOW, width + 2 * RING, height + 2 * RING },
		.corners = corner_radii_all(THUMB_RADIUS + RING),
	});
	wlr_scene_node_set_position(&item->glow->node,
		-(RING + GLOW), -(RING + GLOW));
	item->ring = lab_wlr_scene_rect_create(item->tree,
		width + 2 * RING, height + 2 * RING, none);
	wlr_scene_rect_set_corner_radius(item->ring, THUMB_RADIUS + RING);
	wlr_scene_rect_set_clipped_region(item->ring, (struct clipped_region){
		.area = { RING, RING, width, height },
		.corners = corner_radii_all(THUMB_RADIUS),
	});
	wlr_scene_node_set_position(&item->ring->node, -RING, -RING);
	wlr_scene_node_set_enabled(&item->glow->node, false);
	wlr_scene_node_set_enabled(&item->ring->node, false);
}

static void
items_destroy(void)
{
	struct overview_item *item, *tmp;
	wl_list_for_each_safe(item, tmp, &overview->items, link) {
		wl_list_remove(&item->link);
		free(item);
	}
	overview->selected = NULL;
	overview->hovered = NULL;
}

static struct overview_item *
item_for_workspace(struct workspace *workspace)
{
	struct overview_item *item;
	wl_list_for_each(item, &overview->items, link) {
		if (item->kind == OVERVIEW_ITEM_DESKTOP
				&& item->workspace == workspace) {
			return item;
		}
	}
	return NULL;
}

/* Fit the thumbnails to the output; they keep its proportions */
static void
thumb_size(int count, int *thumb_w, int *thumb_h)
{
	struct wlr_box *box = &overview->box;
	int w = box->width * 2 / 15;
	int max_strip = box->width - 96;
	if (2 * PAD + count * w + (count - 1) * GAP > max_strip) {
		w = (max_strip - 2 * PAD - (count - 1) * GAP) / count;
	}
	w = MAX(w, 48);
	*thumb_w = w;
	*thumb_h = MAX(w * box->height / MAX(box->width, 1), 27);
}

static void
build(void)
{
	items_destroy();
	if (overview->strip) {
		wlr_scene_node_destroy(&overview->strip->node);
	}
	overview->strip = lab_wlr_scene_tree_create(overview->tree);

	struct workspace_group *group = overview->group;
	bool with_add = workspaces_dynamic();
	bool removable = with_add && wl_list_length(&group->workspaces) > 1;
	int count = wl_list_length(&group->workspaces) + (with_add ? 1 : 0);
	int thumb_w, thumb_h;
	thumb_size(count, &thumb_w, &thumb_h);
	int text_h = font_height(&rc.font_osd);
	int width = 2 * PAD + count * thumb_w + (count - 1) * GAP;
	int height = PAD + thumb_h + LABEL_GAP + text_h + PAD * 3 / 4;
	overview->strip_x = (overview->box.width - width) / 2;

	struct lab_data_buffer *strip = draw_strip(width, height,
		thumb_w, thumb_h, with_add);
	if (strip) {
		struct wlr_scene_buffer *panel = lab_wlr_scene_buffer_create(
			overview->strip, &strip->base);
		wlr_scene_buffer_set_dest_size(panel,
			strip->logical_width, strip->logical_height);
		wlr_scene_node_set_position(&panel->node, -SHADOW, -SHADOW);
		panel->point_accepts_input = reject_input;
		wlr_buffer_drop(&strip->base);
	}
	/* Clicks on the strip between thumbnails keep it open */
	item_create(OVERVIEW_ITEM_STRIP, NULL, overview->strip, width, height);

	if (!overview->remove_buffer) {
		overview->remove_buffer = draw_remove();
	}

	int scale_w = (int)lround(thumb_w * overview->output->wlr_output->scale);
	int scale_h = (int)lround(thumb_h * overview->output->wlr_output->scale);
	int x = PAD;
	struct workspace *workspace;
	wl_list_for_each(workspace, &group->workspaces, link) {
		struct overview_item *item = item_create(OVERVIEW_ITEM_DESKTOP,
			workspace, overview->strip, thumb_w, thumb_h);
		wlr_scene_node_set_position(&item->tree->node, x, PAD);
		add_ring(item, thumb_w, thumb_h);

		/* A rotated output would give a rotated snapshot: tiles stay empty */
		struct wlr_buffer *shot = overview->output->wlr_output->transform
				== WL_OUTPUT_TRANSFORM_NORMAL
			? workspace_snapshot(overview->output, workspace) : NULL;
		struct wlr_fbox thumb_box = { 0 };
		struct wlr_buffer *thumb = shot
			? shrink(shot, scale_w, scale_h, &thumb_box) : NULL;
		if (shot) {
			wlr_buffer_unlock(shot);
		}
		if (thumb) {
			struct wlr_scene_buffer *image =
				lab_wlr_scene_buffer_create(item->tree, thumb);
			wlr_buffer_unlock(thumb);
			wlr_scene_buffer_set_source_box(image, &thumb_box);
			wlr_scene_buffer_set_dest_size(image, thumb_w, thumb_h);
			wlr_scene_buffer_set_corner_radius(image, THUMB_RADIUS);
			image->point_accepts_input = reject_input;
		}

		if (removable && overview->remove_buffer) {
			struct overview_item *remove = item_create(
				OVERVIEW_ITEM_REMOVE, workspace, item->tree,
				REMOVE_SIZE, REMOVE_SIZE);
			struct wlr_scene_buffer *button = lab_wlr_scene_buffer_create(
				remove->tree, &overview->remove_buffer->base);
			wlr_scene_buffer_set_dest_size(button, REMOVE_SIZE, REMOVE_SIZE);
			wlr_scene_node_set_position(&remove->tree->node,
				-REMOVE_SIZE / 2 + 3, -REMOVE_SIZE / 2 + 3);
			wlr_scene_node_set_enabled(&remove->tree->node, false);
			remove->owner = item;
			item->remove = remove;
		}
		x += thumb_w + GAP;
	}
	if (with_add) {
		struct overview_item *item = item_create(OVERVIEW_ITEM_ADD, NULL,
			overview->strip, thumb_w, thumb_h);
		wlr_scene_node_set_position(&item->tree->node, x, PAD);
		add_ring(item, thumb_w, thumb_h);
	}
	overview->selected = item_for_workspace(group->current);
}

static void
set_buffers_opacity(struct wlr_scene_node *node, float opacity)
{
	if (node->type == WLR_SCENE_NODE_BUFFER) {
		wlr_scene_buffer_set_opacity(wlr_scene_buffer_from_node(node),
			opacity);
	} else if (node->type == WLR_SCENE_NODE_TREE) {
		struct wlr_scene_tree *tree = wlr_scene_tree_from_node(node);
		struct wlr_scene_node *child;
		wl_list_for_each(child, &tree->children, link) {
			set_buffers_opacity(child, opacity);
		}
	}
}

/* Show the state for the current progress, 0 closed to 1 open */
static void
apply(void)
{
	float p = (float)overview->progress;
	if (overview->dim) {
		wlr_scene_buffer_set_opacity(overview->dim, p);
	}

	wlr_scene_node_set_position(&overview->strip->node, overview->strip_x,
		TOP - (int)lround((1 - p) * DROP));
	set_buffers_opacity(&overview->strip->node, p);

	struct overview_item *item;
	wl_list_for_each(item, &overview->items, link) {
		if (item->remove) {
			wlr_scene_node_set_enabled(&item->remove->tree->node,
				item == overview->hovered && !overview->closing);
		}
		if (!item->ring) {
			continue;
		}
		bool on = item == overview->selected;
		wlr_scene_node_set_enabled(&item->ring->node, on);
		wlr_scene_node_set_enabled(&item->glow->node, on);
		if (on) {
			float color[4];
			premultiply(accent(), p, color);
			wlr_scene_rect_set_color(item->ring, color);
			premultiply(accent(), 0.2f * p, color);
			wlr_scene_rect_set_color(item->glow, color);
		}
	}
	wlr_output_schedule_frame(overview->output->wlr_output);
}

static void
animate(double to)
{
	overview->from = overview->progress;
	overview->to = to;
	clock_gettime(CLOCK_MONOTONIC, &overview->start);
	wlr_output_schedule_frame(overview->output->wlr_output);
}

static void
destroy(void)
{
	items_destroy();
	wlr_scene_node_destroy(&overview->tree->node);
	if (overview->remove_buffer) {
		wlr_buffer_drop(&overview->remove_buffer->base);
	}
	zfree(overview);
	/* The pointer may rest on a window that was under the overview */
	if (server.input_mode == LAB_INPUT_STATE_PASSTHROUGH) {
		cursor_update_focus();
	}
}

/* While it fades out, nothing of the overview takes the pointer */
static void
stop_input(void)
{
	struct overview_item *item;
	wl_list_for_each(item, &overview->items, link) {
		wlr_scene_node_set_enabled(&item->hitbox->node, false);
		if (item->ring) {
			wlr_scene_node_set_enabled(&item->ring->node, false);
			wlr_scene_node_set_enabled(&item->glow->node, false);
			item->ring = NULL;
			item->glow = NULL;
		}
	}
}

static void
end_input(void)
{
	if (server.input_mode != LAB_INPUT_STATE_OVERVIEW) {
		return;
	}
	/* Give focus back, unless the desktop it was on is no longer shown */
	bool same = overview->group->current == overview->opened_on;
	seat_focus_override_end(&server.seat, /*restore_focus*/ same);
	if (!same) {
		desktop_focus_topmost_view();
	}
	cursor_update_focus();
}

void
desktop_overview_close(bool animate_out)
{
	if (!overview) {
		return;
	}
	end_input();
	/* Not shown yet (closed before its first frame): nothing to fade */
	if (!animate_out || overview->progress <= 0) {
		destroy();
		return;
	}
	if (!overview->closing) {
		overview->closing = true;
		overview->hovered = NULL;
		stop_input();
		animate(0);
	}
}

static bool
can_open(struct output *output)
{
	return output_is_usable(output)
		&& output->wlr_output->swapchain
		&& !server.session_lock_manager->locked
		&& server.input_mode == LAB_INPUT_STATE_PASSTHROUGH;
}

static void
overview_open(void)
{
	struct output *output = output_nearest_to_cursor();
	if (!output || !can_open(output)) {
		return;
	}
	overview = znew(*overview);
	overview->output = output;
	overview->group = workspaces_group_for_output(output);
	overview->opened_on = overview->group->current;
	wl_list_init(&overview->items);
	wlr_output_layout_get_box(server.output_layout, output->wlr_output,
		&overview->box);

	/* Over the panel and the windows, under menus and the switcher */
	overview->tree = lab_wlr_scene_tree_create(&server.scene->tree);
	wlr_scene_node_place_below(&overview->tree->node, &server.menu_tree->node);
	wlr_scene_node_set_position(&overview->tree->node,
		overview->box.x, overview->box.y);
	struct lab_data_buffer *dim = buffer_create_cairo(1, 1, 1);
	if (dim) {
		cairo_t *cairo = cairo_create(dim->surface);
		cairo_set_source_rgba(cairo, 0.055, 0.15, 0.125, DIM);
		cairo_paint(cairo);
		cairo_surface_flush(cairo_get_target(cairo));
		cairo_destroy(cairo);
		overview->dim = lab_wlr_scene_buffer_create(overview->tree,
			&dim->base);
		wlr_scene_buffer_set_dest_size(overview->dim,
			overview->box.width, overview->box.height);
		overview->dim->point_accepts_input = reject_input;
		wlr_buffer_drop(&dim->base);
	}

	build();
	seat_focus_override_begin(&server.seat, LAB_INPUT_STATE_OVERVIEW,
		LAB_CURSOR_DEFAULT);
	overview->progress = 0;
	apply();
	animate(1);
}

void
desktop_overview_toggle(void)
{
	if (overview && !overview->closing) {
		desktop_overview_close(/*animate*/ true);
		return;
	}
	if (overview) {
		/* Opened again while still fading out */
		destroy();
	}
	overview_open();
}

bool
desktop_overview_is_open(void)
{
	return overview && !overview->closing;
}

struct wlr_scene_node *
desktop_overview_node(void)
{
	return overview ? &overview->tree->node : NULL;
}

void
desktop_overview_frame(struct output *output)
{
	if (!overview || overview->output != output) {
		return;
	}
	if (server.session_lock_manager->locked) {
		desktop_overview_close(/*animate*/ false);
		return;
	}
	if (overview->closing && overview->progress <= 0) {
		destroy();
		return;
	}
	if (overview->progress == overview->to) {
		return;
	}
	double length = overview->closing ? CLOSE_MS : OPEN_MS;
	double x = elapsed_ms(&overview->start) / length;
	if (x >= 1) {
		overview->progress = overview->to;
	} else {
		overview->progress = overview->from
			+ (overview->to - overview->from) * workspace_slide_ease(x);
	}
	if (overview->closing && overview->progress <= 0) {
		destroy();
		return;
	}
	apply();
}

void
desktop_overview_output_removed(struct output *output)
{
	if (overview && overview->output == output) {
		desktop_overview_close(/*animate*/ false);
	}
}

void
desktop_overview_workspace_destroyed(struct workspace *workspace)
{
	if (overview && !overview->busy && workspace->group == overview->group) {
		desktop_overview_close(/*animate*/ false);
	}
}

static void
go_to(struct workspace *workspace)
{
	struct workspace_group *group = overview->group;
	desktop_overview_close(/*animate*/ true);
	if (workspace != group->current) {
		workspaces_switch_to(workspace, /*update_focus*/ true);
	}
}

static void
add_desktop(void)
{
	overview->busy = true;
	struct workspace *workspace = workspaces_add(overview->group);
	overview->busy = false;
	if (workspace) {
		build();
		overview->selected = item_for_workspace(workspace);
		apply();
	}
}

static void
remove_desktop(struct workspace *workspace)
{
	overview->busy = true;
	workspaces_remove(workspace);
	overview->busy = false;
	build();
	apply();
}

static void
activate(struct overview_item *item)
{
	if (!item) {
		return;
	}
	switch (item->kind) {
	case OVERVIEW_ITEM_DESKTOP:
		go_to(item->workspace);
		break;
	case OVERVIEW_ITEM_ADD:
		add_desktop();
		break;
	case OVERVIEW_ITEM_REMOVE:
		remove_desktop(item->workspace);
		break;
	case OVERVIEW_ITEM_STRIP:
		break;
	}
}

void
desktop_overview_hover(struct wlr_scene_node *node)
{
	if (!overview || overview->closing) {
		return;
	}
	struct overview_item *item = node ? node_overview_item_from_node(node) : NULL;
	struct overview_item *desktop = item;
	if (item && item->kind == OVERVIEW_ITEM_REMOVE) {
		desktop = item->owner;
	} else if (item && item->kind == OVERVIEW_ITEM_STRIP) {
		desktop = NULL;
	}
	struct overview_item *hovered = desktop
		&& desktop->kind == OVERVIEW_ITEM_DESKTOP ? desktop : NULL;
	struct overview_item *selected = desktop ? desktop : overview->selected;
	if (hovered != overview->hovered || selected != overview->selected) {
		overview->hovered = hovered;
		overview->selected = selected;
		apply();
	}
}

void
desktop_overview_press(void)
{
	if (overview) {
		overview->pressed = true;
	}
}

void
desktop_overview_release(struct wlr_scene_node *node)
{
	if (!overview || overview->closing || !overview->pressed) {
		return;
	}
	overview->pressed = false;
	if (!node) {
		desktop_overview_close(/*animate*/ true);
		return;
	}
	activate(node_overview_item_from_node(node));
}

static void
select_step(bool forward)
{
	struct overview_item *item = overview->selected;
	struct wl_list *link = item ? &item->link : &overview->items;
	do {
		link = forward ? link->next : link->prev;
		if (link == &overview->items) {
			return;
		}
		item = wl_container_of(link, item, link);
	} while (item->kind == OVERVIEW_ITEM_REMOVE
		|| item->kind == OVERVIEW_ITEM_STRIP);
	overview->selected = item;
	apply();
}

bool
desktop_overview_key(xkb_keysym_t sym)
{
	if (!overview || overview->closing) {
		return false;
	}
	switch (sym) {
	case XKB_KEY_Left:
		select_step(/*forward*/ false);
		return true;
	case XKB_KEY_Right:
		select_step(/*forward*/ true);
		return true;
	case XKB_KEY_Return:
	case XKB_KEY_KP_Enter:
	case XKB_KEY_space:
		activate(overview->selected);
		return true;
	case XKB_KEY_Escape:
		desktop_overview_close(/*animate*/ true);
		return true;
	default:
		return false;
	}
}
