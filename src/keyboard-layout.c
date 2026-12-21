// SPDX-License-Identifier: GPL-2.0-only
/*
 * The keyboard layout of the seat for clients (dodo_keyboard_layout_v1), the
 * previous layout behind SetKeyboardLayout to="last", and <layoutOnLock>.
 *
 * The layout in use is the layout group of the seat's keyboard group. It is
 * watched on that keyboard alone, so every switch is seen whatever made it: a
 * key binding, an XKB grp:* option, a client, or a window getting its own
 * layout back with <layoutScope>window</layoutScope>.
 */
#include "keyboard-layout.h"
#include <inttypes.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <wayland-server-core.h>
#include <wlr/types/wlr_keyboard_group.h>
#include <wlr/types/wlr_seat.h>
#include <wlr/util/log.h>
#include "common/mem.h"
#include "config/rcxml.h"
#include "dodo-keyboard-layout-v1-protocol.h"
#include "input/keyboard.h"
#include "labwc.h"
#include "session-lock.h"
#include "view.h"

#define MANAGER_VERSION 1

static struct {
	struct wl_global *global;
	struct wl_list resources; /* wl_resource_get_link() of each layout object */
	xkb_layout_index_t current;
	xkb_layout_index_t previous;
	/* What the clients were last told: a change sends only what differs */
	xkb_layout_index_t told_current;
	xkb_layout_index_t told_previous;
	uint32_t told_caps, told_num;
	/* Above 0 while a change made of several steps is under way */
	int batch;
	/*
	 * Grows with every new keymap: an index means a layout only within its
	 * generation. Clients get it as the serial of done and name it in set.
	 */
	uint32_t generation;
	uint32_t caps, num;
	/*
	 * XKB_DEFAULT_LAYOUT and XKB_DEFAULT_VARIANT split at commas when the
	 * keymap was made, one of each per layout, or none
	 */
	char **codes;
	char **variants;
	size_t nr_codes;
	/* <layoutOnLock>: the layouts to give back on unlock */
	bool lock_saved;
	uint32_t lock_generation;
	xkb_layout_index_t lock_current;
	xkb_layout_index_t lock_previous;
	struct wl_listener modifiers;
	struct wl_listener keymap;
} state;

static struct wlr_keyboard *
group_keyboard(void)
{
	return &server.seat.keyboard_group->keyboard;
}

static xkb_layout_index_t
nr_layouts(void)
{
	struct xkb_keymap *keymap = group_keyboard()->keymap;
	return keymap ? xkb_keymap_num_layouts(keymap) : 0;
}

/*
 * Before any switch there is no layout used before, so the order starts as
 * the keymap lists the layouts: "last" right after login, or after a new
 * keymap, goes to the next layout, as a menu of recent layouts would. With
 * one layout that is the current one; no keymap at all (no XKB data, not even
 * the fallback "us") has no layouts to count.
 */
static void
start_previous(void)
{
	xkb_layout_index_t n = nr_layouts();
	state.previous = n ? (state.current + 1) % n : state.current;
}

static void
read_locks(uint32_t *caps, uint32_t *num)
{
	struct xkb_state *xkb = group_keyboard()->xkb_state;
	*caps = xkb && xkb_state_mod_name_is_active(xkb, XKB_MOD_NAME_CAPS,
		XKB_STATE_MODS_LOCKED) > 0;
	*num = xkb && xkb_state_mod_name_is_active(xkb, XKB_MOD_NAME_NUM,
		XKB_STATE_MODS_LOCKED) > 0;
}

static void
free_list(char **list, size_t n)
{
	for (size_t i = 0; i < n; i++) {
		free(list[i]);
	}
	free(list);
}

static void
free_codes(void)
{
	free_list(state.codes, state.nr_codes);
	free_list(state.variants, state.nr_codes);
	state.codes = NULL;
	state.variants = NULL;
	state.nr_codes = 0;
}

/* Split at commas keeping the empty places, as libxkbcommon reads the list */
static size_t
split_list(const char *text, char ***list)
{
	size_t n = 0;
	*list = NULL;
	while (true) {
		size_t len = strcspn(text, ",");
		*list = xrealloc(*list, (n + 1) * sizeof(**list));
		(*list)[n] = xzalloc(len + 1);
		memcpy((*list)[n], text, len);
		n++;
		if (!text[len]) {
			return n;
		}
		text += len + 1;
	}
}

/*
 * Codes are only given when they name the layouts of the keymap one by one.
 * Variants go with them by place: libxkbcommon gives the default variant to
 * a layout without one and drops variants past the last layout. A layout
 * without a code gets no variant either: alone, it names nothing.
 */
static void
read_codes(void)
{
	free_codes();
	const char *layouts = getenv("XKB_DEFAULT_LAYOUT");
	if (!layouts || !*layouts) {
		return;
	}
	char **codes;
	size_t n = split_list(layouts, &codes);
	if (n != nr_layouts()) {
		free_list(codes, n);
		return;
	}
	char **variants = NULL;
	size_t nr_variants = 0;
	const char *env = getenv("XKB_DEFAULT_VARIANT");
	if (env) {
		nr_variants = split_list(env, &variants);
	}
	state.variants = znew_n(*state.variants, n);
	for (size_t i = 0; i < n; i++) {
		state.variants[i] = xstrdup(i < nr_variants && *codes[i] ? variants[i] : "");
	}
	free_list(variants, nr_variants);
	state.codes = codes;
	state.nr_codes = n;
}

static void
send_state(struct wl_resource *resource)
{
	struct xkb_keymap *keymap = group_keyboard()->keymap;
	xkb_layout_index_t n = nr_layouts();
	for (xkb_layout_index_t i = 0; i < n; i++) {
		const char *name = xkb_keymap_layout_get_name(keymap, i);
		dodo_keyboard_layout_v1_send_layout(resource, i, name ? name : "",
			state.codes ? state.codes[i] : "",
			state.codes ? state.variants[i] : "");
	}
	dodo_keyboard_layout_v1_send_current(resource, state.current);
	dodo_keyboard_layout_v1_send_previous(resource, state.previous);
	dodo_keyboard_layout_v1_send_locks(resource, state.caps, state.num);
	dodo_keyboard_layout_v1_send_done(resource, state.generation);
}

static void
mark_told(void)
{
	state.told_current = state.current;
	state.told_previous = state.previous;
	state.told_caps = state.caps;
	state.told_num = state.num;
}

/*
 * Tells every client what changed since they were last told, in one group
 * ending with done; a change made of several steps is told once, at its end.
 */
static void
notify(void)
{
	if (state.batch) {
		return;
	}
	bool current = state.current != state.told_current;
	bool previous = state.previous != state.told_previous;
	bool locks = state.caps != state.told_caps || state.num != state.told_num;
	if (!current && !previous && !locks) {
		return;
	}
	struct wl_resource *resource;
	wl_resource_for_each(resource, &state.resources) {
		if (current) {
			dodo_keyboard_layout_v1_send_current(resource, state.current);
		}
		if (previous) {
			dodo_keyboard_layout_v1_send_previous(resource, state.previous);
		}
		if (locks) {
			dodo_keyboard_layout_v1_send_locks(resource, state.caps, state.num);
		}
		dodo_keyboard_layout_v1_send_done(resource, state.generation);
	}
	mark_told();
}

static void
handle_modifiers(struct wl_listener *listener, void *data)
{
	xkb_layout_index_t group = group_keyboard()->modifiers.group;
	if (group != state.current) {
		state.previous = state.current;
		state.current = group;
	}
	read_locks(&state.caps, &state.num);
	notify();
}

static void
handle_keymap(struct wl_listener *listener, void *data)
{
	state.generation++;
	state.current = group_keyboard()->modifiers.group;
	/* The indices of the old keymap mean nothing in the new one */
	start_previous();
	read_locks(&state.caps, &state.num);
	read_codes();
	mark_told();
	struct wl_resource *resource;
	wl_resource_for_each(resource, &state.resources) {
		send_state(resource);
	}
}

bool
keyboard_layout_parse_index(const char *text, xkb_layout_index_t *index)
{
	if (!*text || text[strspn(text, "0123456789")]) {
		return false;
	}
	unsigned long long value = strtoull(text, NULL, 10);
	if (value > UINT32_MAX) {
		return false;
	}
	*index = (xkb_layout_index_t)value;
	return true;
}

/* Refuses an index that is not a layout of the keymap */
bool
keyboard_layout_set(xkb_layout_index_t index)
{
	if (index >= nr_layouts()) {
		return false;
	}
	keyboard_update_layout(&server.seat, index);
	return true;
}

void
keyboard_layout_set_relative(enum keyboard_layout_how how)
{
	xkb_layout_index_t n = nr_layouts();
	if (n < 2) {
		return;
	}
	xkb_layout_index_t to = state.current;
	switch (how) {
	case KEYBOARD_LAYOUT_LAST:
		to = state.previous;
		break;
	case KEYBOARD_LAYOUT_NEXT:
		to = (state.current + 1) % n;
		break;
	case KEYBOARD_LAYOUT_PREV:
		to = (state.current + n - 1) % n;
		break;
	}
	keyboard_layout_set(to);
}

/*
 * The layout a window gets back: one stored under an older keymap means
 * nothing, so 0, as labwc resets the windows on a new keymap.
 */
static xkb_layout_index_t
layout_of_view(struct view *view)
{
	if (view->keyboard_layout_own
			&& view->keyboard_layout_generation != state.generation) {
		return 0;
	}
	return view->keyboard_layout;
}

void
keyboard_layout_view_deactivated(struct view *view)
{
	view->keyboard_layout_previous = state.previous;
	view->keyboard_layout_own = true;
	view->keyboard_layout_generation = state.generation;
}

void
keyboard_layout_view_activated(struct view *view)
{
	/*
	 * The window gets its layout back, then its previous one, and clients
	 * are told the pair once. A window that never had the focus keeps the
	 * seat's previous layout, so that "last" in a new window goes back to
	 * the layout of the window before. A pair stored under an older keymap
	 * means nothing now.
	 */
	state.batch++;
	keyboard_update_layout(&server.seat, layout_of_view(view));
	if (view->keyboard_layout_own
			&& view->keyboard_layout_generation == state.generation) {
		state.previous = view->keyboard_layout_previous;
	}
	state.batch--;
	notify();
}

void
keyboard_layout_lock(bool first)
{
	if (rc.kb_layout_on_lock < 0) {
		return;
	}
	if (first) {
		state.lock_current = state.current;
		state.lock_previous = state.previous;
		state.lock_generation = state.generation;
		state.lock_saved = true;
	}
	if (!keyboard_layout_set(rc.kb_layout_on_lock)) {
		wlr_log(WLR_ERROR, "layoutOnLock: no layout %" PRId64 " in the keymap",
			rc.kb_layout_on_lock);
	}
}

void
keyboard_layout_unlock(void)
{
	if (!state.lock_saved) {
		return;
	}
	state.lock_saved = false;
	state.batch++;
	/*
	 * A new keymap under the lock: the saved indices mean nothing now, so
	 * layout 0, as a window from an older keymap gets
	 */
	if (state.lock_generation != state.generation) {
		keyboard_layout_set(0);
		start_previous();
	} else {
		keyboard_layout_set(state.lock_current);
		state.previous = state.lock_previous;
	}
	state.batch--;
	notify();
}

/*
 * The lock screen is no place for a switch from another client; key bindings
 * allowed when locked still switch
 */
static bool
locked(void)
{
	return server.session_lock_manager->locked;
}

static void
handle_set(struct wl_client *client, struct wl_resource *resource,
		uint32_t serial, uint32_t index)
{
	if (locked()) {
		return;
	}
	/* Sent for a keymap that has been replaced since: the index means nothing */
	if (serial != state.generation) {
		return;
	}
	if (!keyboard_layout_set(index)) {
		wl_resource_post_error(resource,
			DODO_KEYBOARD_LAYOUT_V1_ERROR_INVALID_INDEX,
			"no layout %u", index);
	}
}

static void
handle_set_relative(struct wl_client *client, struct wl_resource *resource,
		uint32_t how)
{
	if (locked()) {
		return;
	}
	if (how > DODO_KEYBOARD_LAYOUT_V1_HOW_PREV) {
		wl_resource_post_error(resource,
			DODO_KEYBOARD_LAYOUT_V1_ERROR_INVALID_HOW,
			"no how %u", how);
		return;
	}
	keyboard_layout_set_relative((enum keyboard_layout_how)how);
}

static void
handle_destroy(struct wl_client *client, struct wl_resource *resource)
{
	wl_resource_destroy(resource);
}

static const struct dodo_keyboard_layout_v1_interface layout_impl = {
	.set = handle_set,
	.set_relative = handle_set_relative,
	.destroy = handle_destroy,
};

static void
layout_resource_destroy(struct wl_resource *resource)
{
	wl_list_remove(wl_resource_get_link(resource));
}

static void
handle_get_keyboard(struct wl_client *client, struct wl_resource *manager,
		uint32_t id, struct wl_resource *seat)
{
	struct wl_resource *resource = wl_resource_create(client,
		&dodo_keyboard_layout_v1_interface,
		wl_resource_get_version(manager), id);
	if (!resource) {
		wl_client_post_no_memory(client);
		return;
	}
	wl_resource_set_implementation(resource, &layout_impl, NULL,
		layout_resource_destroy);
	wl_list_insert(&state.resources, wl_resource_get_link(resource));
	send_state(resource);
}

static const struct dodo_keyboard_layout_manager_v1_interface manager_impl = {
	.get_keyboard = handle_get_keyboard,
	.destroy = handle_destroy,
};

static void
manager_bind(struct wl_client *client, void *data, uint32_t version,
		uint32_t id)
{
	struct wl_resource *resource = wl_resource_create(client,
		&dodo_keyboard_layout_manager_v1_interface, version, id);
	if (!resource) {
		wl_client_post_no_memory(client);
		return;
	}
	wl_resource_set_implementation(resource, &manager_impl, NULL, NULL);
}

void
keyboard_layout_init(void)
{
	wl_list_init(&state.resources);
	state.global = wl_global_create(server.wl_display,
		&dodo_keyboard_layout_manager_v1_interface, MANAGER_VERSION,
		NULL, manager_bind);
	if (!state.global) {
		wlr_log(WLR_ERROR, "cannot create dodo_keyboard_layout_manager_v1");
	}
	state.current = group_keyboard()->modifiers.group;
	start_previous();
	read_locks(&state.caps, &state.num);
	read_codes();
	mark_told();
	state.modifiers.notify = handle_modifiers;
	wl_signal_add(&group_keyboard()->events.modifiers, &state.modifiers);
	state.keymap.notify = handle_keymap;
	wl_signal_add(&group_keyboard()->events.keymap, &state.keymap);
}

void
keyboard_layout_finish(void)
{
	wl_list_remove(&state.modifiers.link);
	wl_list_remove(&state.keymap.link);
	free_codes();
}
