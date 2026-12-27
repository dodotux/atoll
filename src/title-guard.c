// SPDX-License-Identifier: GPL-2.0-only
/*
 * Window titles that are not valid UTF-8
 *
 * Copyright (C) 2026 The Dodotux authors
 *
 * wlroots answers xdg_toplevel.set_title with a protocol error when the title
 * is not valid UTF-8, and libwayland then closes the program with all its
 * windows. A program that cuts a long title by bytes gets there with any
 * text that is not English. The protocol allows the error, but a title
 * isn't worth the loss: it is mended before wlroots reads it.
 *
 * wlroots has no hook for this. A protocol logger of libwayland sees every
 * request right before its handler does. The string it is shown is the copy
 * libwayland made of this one message, in memory of its own that nothing else
 * reads, so it can be written to although the logger is given it as const. A
 * mended title is never longer than it was.
 */
#include "title-guard.h"
#include <glib.h>
#include <string.h>
#include <wayland-server-core.h>
#include "labwc.h"

static struct wl_protocol_logger *logger;

/* Drops a letter cut off at the end; any other wrong byte becomes '?' */
static void
mend(char *title)
{
	char *end = title + strlen(title);
	const char *wrong;
	while (!g_utf8_validate(title, end - title, &wrong)) {
		title += wrong - title;
		if (g_utf8_get_char_validated(title, end - title) == (gunichar)-2) {
			*title = '\0';
			return;
		}
		*title++ = '?';
	}
}

static void
handle_message(void *data, enum wl_protocol_logger_type type,
		const struct wl_protocol_logger_message *message)
{
	/* Called for every message there is, most of them events */
	if (type != WL_PROTOCOL_LOGGER_REQUEST
			|| strcmp(message->message->name, "set_title")
			|| strcmp(wl_resource_get_class(message->resource),
				"xdg_toplevel")) {
		return;
	}
	mend((char *)message->arguments[0].s);
}

void
title_guard_init(void)
{
	logger = wl_display_add_protocol_logger(server.wl_display,
		handle_message, NULL);
}

void
title_guard_finish(void)
{
	if (logger) {
		wl_protocol_logger_destroy(logger);
		logger = NULL;
	}
}
