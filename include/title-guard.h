/* SPDX-License-Identifier: GPL-2.0-only */
#ifndef LABWC_TITLE_GUARD_H
#define LABWC_TITLE_GUARD_H

/*
 * Mends window titles that are not valid UTF-8 before wlroots sees them: it
 * would end the connection of the program.
 */
void title_guard_init(void);
void title_guard_finish(void);

#endif /* LABWC_TITLE_GUARD_H */
