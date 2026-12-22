# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
# shellcheck shell=sh
#
# Test of the keyboard layouts: the dodo_keyboard_layout_v1 protocol, the SetKeyboardLayout action and
# <layoutOnLock>. Run by test.sh after the SceneFX checks, with its environment (headless, software
# GLES2). keyboard.py is the client; its bindings are made here from the protocol of this tree,
# protocols/dodo-keyboard-layout-v1.xml, the file the compositor is built with. Atoll runs ten times:
#   window  layouts us,ru,ua, <layoutScope>window</layoutScope>, <layoutOnLock>0</layoutOnLock>:
#           the state on bind (before any switch the previous layout is the next one), last in a
#           window that has not switched yet, set and set_relative from one client
#           seen by another (current and previous in one group), the errors, a layout object whose
#           manager is gone, the layout and the previous layout of each window (two foot windows,
#           focus by wlrctl; a window getting its pair back is told in one group),
#           a new window, the key binding, the lock, a client behind a security context, 1000
#           clients, a window closed under a bound client, then a Reconfigure to ru,us,ua that also
#           leaves the window scope, and one back to it (the window in focus and one that is not,
#           a set for the old keymap);
#   global  us,ru,ua, global scope, <layoutOnLock>1</layoutOnLock>: under the lock a client's set
#           and set_relative are ignored and key bindings allowed when locked still switch, next
#           going round from the last layout to the first; the lock gives the layout and the
#           previous one back with no window to do it, also after a locker that died without
#           unlocking; after a new keymap under the lock and a switch on the lock screen, the
#           unlock gives layout 0, and last goes to the next one;
#   plain   us,ru, no <layoutOnLock>: the lock leaves the layout alone;
#   one     us alone, <layoutOnLock>3</layoutOnLock>: the state (the code of a single layout), and
#           the lock says there is no layout 3;
#   bad     <layoutOnLock>x</layoutOnLock> is refused with a message; us,,ru with the variants ,intl
#           gives three layouts, the middle one without a name, a code or a variant;
#   variants us,us,ru with the variants ,intl: each layout gets the variant at its place, the last
#           one, which has none, the default;
#   five    us,ru,ua,de,fr with a variant: the keymap holds four layouts, the codes do not match
#           them, so neither codes nor variants are sent;
#   overview  us,ru, window scope, <layoutOnLock>0</layoutOnLock>, the session locked while the desktop
#           overview is open, as an idle timer does: the window under the lock gets no keys, it gets
#           them again after the unlock, and a desktop changed behind the overview does not bring the
#           layout of its window to the lock screen;
#   grab    us, the session locked while something else holds the keyboard: a program with its context
#           menu open (popup-window.py, a popup with a grab) and a launcher (fuzzel, a layer surface
#           with exclusive keyboard interactivity). Neither gets a key typed under the lock, the menu
#           is closed, and the program gets the keys again after the unlock;
#   vanish  us, a lock screen that shows a surface (lock-surface.py): it gets the keys, the window under it
#           none. Then one whose surface is gone together with its first frame: destroyed, unlocked, or its
#           client dropped by atoll. atoll is still there each time, the window gets keys only once the
#           session is unlocked, and after the dropped client another one can lock and unlock.
# Headless atoll has no physical keyboard: the layout is that of the keyboard group itself, which
# only atoll and the protocol see (programs type with the layout of their own keyboard). What reaches
# it only through a physical keyboard (grp:* toggles, Caps Lock, a switch through a member of the
# group, what programs then type) is checked on the VM stand, not here.
# Exit status 0 when every check passes.
here=$(cd "$(dirname "$0")" && pwd)
run=$(mktemp -d)
mkdir -p "$run/config" "$run/ctl"
python3 -I -m pywayland.scanner -i /usr/share/wayland/wayland.xml "$here/../protocols/dodo-keyboard-layout-v1.xml" \
	-o "$run/proto" 2>/dev/null || { echo "could not make the bindings of the protocol"; exit 2; }
export WLR_HEADLESS_OUTPUTS=1 RUN="$run" HERE="$here"

cat > "$run/scenario.sh" <<'EOF'
exec > "$RUN/out" 2>&1
echo $$ > "$RUN/pid"
kb() { python3 -I "$HERE/keyboard.py" "$RUN/proto" "$@" 2>/dev/null; }
cur() { kb state | sed 's/.* current=\([^ ]*\) .*/\1/'; }
prev() { kb state | sed 's/.* previous=\([^ ]*\) .*/\1/'; }
rel() { kb rel "$1" | sed 's/.* current=\([^ ]*\) .*/\1/'; }
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected '$2', got '$3'"; fi; }
# The watcher is another client: its events may arrive after the command that caused them has had its
# own answer. quiet waits (up to 3 s) until its file has not grown for 0.3 s; mark notes its length
# once it is quiet, so a late event of the step before does not count for the next one; seen waits for
# the first done after mark, then for quiet (a change split into two groups shows as two), and prints
# what came since mark on one line.
quiet() {
	i=0 n=$(wc -l < "$RUN/watch") same=0
	while [ $i -lt 60 ] && [ $same -lt 6 ]; do
		sleep 0.05; i=$((i + 1))
		k=$(wc -l < "$RUN/watch")
		if [ "$k" = "$n" ]; then same=$((same + 1)); else n=$k same=0; fi
	done
}
mark() { quiet; m=$(wc -l < "$RUN/watch"); }
seen() {
	i=0
	while [ $i -lt 40 ] && ! tail -n +$((m + 1)) "$RUN/watch" | grep -q '^done'; do
		sleep 0.05; i=$((i + 1))
	done
	quiet
	tail -n +$((m + 1)) "$RUN/watch" | tr '\n' '|' | sed 's/|$//'
}
windows() {
	i=0
	while [ "$(python3 -I "$HERE/toplevels.py" 2>/dev/null | wc -l)" -ne "$1" ] && [ $i -lt 40 ]; do
		sleep 0.25; i=$((i + 1))
	done
	sleep 0.5
}
term() { foot --app-id "$1" sh -c 'sleep 600' 2>/dev/null & last_term=$!; }
focus() { wlrctl toplevel focus "app_id:$1"; sleep 0.4; }
key() { wtype -M alt -k "$1" -m alt; sleep 0.4; }
lock() { rm -f "$RUN/ctl/"*; kb lock "$RUN/ctl" > "$RUN/ctl/out" & sleep 0.8; }
# edit rc.xml with a sed script (no sed -i: GNU and BSD read it differently); an edit that changes
# nothing is a failed line, as the checks after it would test another case
rc() {
	if ! sed "$1" "$RUN/config/rc.xml" > "$RUN/config/rc.new"; then
		echo "FAIL rc.xml: sed '$1' failed, rc.xml left as it was"; return
	fi
	cmp -s "$RUN/config/rc.new" "$RUN/config/rc.xml" && same=0 || same=$?
	case $same in
		0) echo "FAIL rc.xml: '$1' changed nothing" ;;
		1) mv "$RUN/config/rc.new" "$RUN/config/rc.xml" ;;
		*) echo "FAIL rc.xml: could not compare it after '$1'" ;;
	esac
}
unlock() { touch "$RUN/ctl/unlock"; sleep 0.8; }
# the pause lets the program take the keymap of wtype's keyboard: without it the first key may be lost
say() { wtype -s 300 "$1" -k Return; sleep 0.4; }
typed() { tr '\n' ' ' < "$RUN/typed" | sed 's/ $//'; }

: > "$RUN/watch"
kb watch "$RUN/watch" & watcher=$!
sleep 0.5
if [ "$MODE" = one ]; then
	check "one layout: the state" "us:English (US) current=0 previous=0 locks=0,0" "$(kb state)"
	lock
	check "layoutOnLock 3 with one layout: said so" "1" "$(grep -c 'layoutOnLock: no layout 3' "$RUN/log")"
	unlock
	echo DONE; atoll --exit; exit
fi
if [ "$MODE" = bad ]; then
	check "layoutOnLock x: said so" "1" "$(grep -c 'invalid value for <layoutOnLock>' "$RUN/log")"
	check "us,,ru with ,intl: the middle layout without a name, a code or a variant" "us:English (US),:,ru:Russian current=0 previous=1 locks=0,0" "$(kb state)"
	echo DONE; atoll --exit; exit
fi
if [ "$MODE" = variants ]; then
	check "variants: each at its place, the default past the last one" \
		"us:English (US),us(intl):English (US, intl., with dead keys),ru:Russian current=0 previous=1 locks=0,0" "$(kb state)"
	echo DONE; atoll --exit; exit
fi
if [ "$MODE" = five ]; then
	check "five layouts, four in the keymap: no codes and no variants" \
		":English (US),:Russian,:Ukrainian,:German (Neo 2) current=0 previous=1 locks=0,0" "$(kb state)"
	echo DONE; atoll --exit; exit
fi
if [ "$MODE" = plain ]; then
	kb set 1 >/dev/null
	lock
	check "no layoutOnLock: the lock leaves the layout" "1" "$(cur)"
	unlock
	check "no layoutOnLock: after the unlock" "1" "$(cur)"
	echo DONE; atoll --exit; exit
fi
if [ "$MODE" = overview ]; then
	# the brightness of the white background at the bottom right, clear of the window and the strip
	dim() {
		grim -t ppm "$RUN/o.ppm"
		v=$(python3 -I "$HERE/check-shot.py" luma "$RUN/o.ppm" 1240 700)
		case $v in
			'' | *[!0-9]*) echo "no-shot($v)" ;;
			*) if [ "$v" -lt 200 ]; then echo dimmed; else echo clear; fi ;;
		esac
	}
	toggle() { wtype -M ctrl -M alt -k Up -m alt -m ctrl; sleep 0.8; }
	swaybg -c ffffff 2>/dev/null &
	: > "$RUN/typed"
	foot --app-id a sh -c "cat > '$RUN/typed'" 2>/dev/null &
	windows 1; focus a
	say before
	check "overview: the window gets what is typed" "before" "$(typed)"
	check "overview: closed" clear "$(dim)"
	toggle
	check "overview: open" dimmed "$(dim)"
	lock
	say secret
	check "locked with the overview open: the window gets no keys" "before" "$(typed)"
	unlock
	say after
	check "unlocked: the window gets the keys again" "before after" "$(typed)"
	# b on desktop 2 with layout 1; behind the overview of desktop 1 a client goes to desktop 2
	kb set 0 >/dev/null
	python3 -I "$HERE/workspaces.py" HEADLESS-1 2; sleep 0.3
	term b; windows 2; focus b; kb set 1 >/dev/null
	python3 -I "$HERE/workspaces.py" HEADLESS-1 1; sleep 0.3; focus a
	toggle
	check "overview: open again" dimmed "$(dim)"
	python3 -I "$HERE/workspaces.py" HEADLESS-1 2; sleep 0.3
	lock
	check "locked with the overview open on another desktop: layoutOnLock" "0" "$(cur)"
	unlock
	check "unlocked: the layout of the window there" "1" "$(cur)"
	echo DONE; atoll --exit; exit
fi
if [ "$MODE" = grab ]; then
	menu() { cat "$RUN/menu.popup" "$RUN/menu.keys" 2>/dev/null | tr '\n' ' ' | sed 's/ $//'; }
	launcher() { if kill -0 "$launcher" 2>/dev/null; then echo "open, printed '$(cat "$RUN/launcher")'"; else echo "gone, printed '$(cat "$RUN/launcher")'"; fi; }
	python3 -I "$HERE/popup-window.py" menu 2>/dev/null & window=$!
	windows 1
	say 1234
	check "context menu open: its program gets the keys" "open 5" "$(menu)"
	lock
	say 1234
	check "locked with a context menu open: its program gets no keys, the menu is closed" "closed 5" "$(menu)"
	unlock
	say 1234
	check "unlocked: the program gets the keys again" "closed 10" "$(menu)"
	kill "$window"; windows 0
	fuzzel --keyboard-focus=exclusive --dmenu < /dev/null > "$RUN/launcher" 2>/dev/null & launcher=$!
	sleep 1
	say before
	check "launcher open: it gets the keys" "gone, printed 'before'" "$(launcher)"
	fuzzel --keyboard-focus=exclusive --dmenu < /dev/null > "$RUN/launcher" 2>/dev/null & launcher=$!
	sleep 1
	check "launcher open again" "open, printed ''" "$(launcher)"
	lock
	say secret
	check "locked with a launcher open: it gets no keys" "" "$(cat "$RUN/launcher")"
	unlock
	echo DONE; atoll --exit; exit
fi
if [ "$MODE" = vanish ]; then
	# next names the check the steps after it are for: when atoll crashes in them, the loop below names it
	next() { about=$1; echo "$1" > "$RUN/next"; }
	screen() { rm -f "$RUN/ctl/"*; python3 -I "$HERE/lock-surface.py" "$1" "$RUN/ctl" > "$RUN/ctl/out" & sleep 1.2; }
	there() { if [ -n "$(kb state)" ]; then echo there; else echo gone; fi; }
	: > "$RUN/typed"
	foot --app-id a sh -c "cat > '$RUN/typed'" 2>/dev/null &
	windows 1; focus a
	next "the window gets what is typed"
	say 1
	check "$about" "1" "$(typed)"
	next "a lock screen shown: it gets the keys, the window none"
	screen show
	say 22
	check "$about" "shown 3 1" "$(cat "$RUN/ctl/out" "$RUN/ctl/keys" | tr '\n' ' ')$(typed)"
	next "a lock screen shown, then unlocked: the window gets the keys"
	unlock
	say 3
	check "$about" "1 3" "$(typed)"
	next "a lock surface gone with its first frame: atoll is there, still locked"
	screen vanish
	say 44
	check "$about" "shown there 1 3" "$(cat "$RUN/ctl/out") $(there) $(typed)"
	next "a lock surface gone, then unlocked: the window gets the keys"
	unlock
	say 5
	check "$about" "1 3 5" "$(typed)"
	next "unlocked with the first frame: atoll is there, the window gets the keys"
	screen unlock
	say 6
	check "$about" "shown there 1 3 5 6" "$(cat "$RUN/ctl/out") $(there) $(typed)"
	next "a lock client dropped with its first frame: atoll is there, still locked"
	screen kill
	focus a # refused, as the session is still locked
	say 77
	check "$about" "dropped there 1 3 5 6" "$(cat "$RUN/ctl/out") $(there) $(typed)"
	next "a lock client dropped: another one locks and unlocks"
	screen show; unlock
	say 8
	check "$about" "1 3 5 6 8" "$(typed)"
	rm "$RUN/next"
	echo DONE; atoll --exit; exit
fi
if [ "$MODE" = global ]; then
	# (0, previous 2) before the lock: not the next layout a fresh start would give. On the lock
	# screen keys go to 2, then on to 1, so the lock screen's own last layout (1) is neither
	kb set 2 >/dev/null; kb set 0 >/dev/null
	lock
	check "global: layoutOnLock under the lock" "1" "$(cur)"
	kb set 2 >/dev/null
	check "under the lock a client's set is ignored" "1" "$(cur)"
	kb rel next >/dev/null
	check "under the lock a client's set_relative is ignored" "1" "$(cur)"
	key F5
	check "under the lock a key binding allowed when locked still switches" "2" "$(cur)"
	key F8; key F8
	check "under the lock two next from 2 end on 1" "1" "$(cur)"
	unlock
	check "global: the layout back after the unlock" "0" "$(cur)"
	check "global: last after the unlock is the one before the lock" "2" "$(rel last)"
	# that last left (2, previous 0): the pair the locker below must give back
	lock; touch "$RUN/ctl/die"; sleep 0.5
	check "a locker gone without unlocking: still layoutOnLock" "1" "$(cur)"
	lock; unlock
	check "unlock after a locker died: the layout before the first lock" "2" "$(cur)"
	kb set 2 >/dev/null; kb set 1 >/dev/null
	lock
	printf 'XKB_DEFAULT_LAYOUT=ru,us,ua\n' > "$RUN/config/environment"
	atoll --reconfigure; sleep 1
	# a switch on the lock screen, in the new keymap: a key binding, as clients are ignored there;
	# to 2, so that the lock screen's own pair (2, previous 0) differs from the unlock's (0, 1)
	key F5
	unlock
	check "a new keymap under the lock: after the unlock layout 0, the next one told as previous" "0 1" "$(cur) $(prev)"
	check "a new keymap under the lock: after the unlock layout 0, last goes to the next one" "1" "$(rel last)"
	echo DONE; atoll --exit; exit
fi

check "bind: layouts, current, and the next layout as the previous one" "us:English (US),ru:Russian,ua:Ukrainian current=0 previous=1 locks=0,0" "$(kb state)"
check "bind: the watcher got the whole state" "layout 0 us|layout 1 ru|layout 2 ua|current 0|previous 1|locks 0,0|done 0" \
	"$(tr '\n' '|' < "$RUN/watch" | sed 's/|$//')"

# right after login: a window in focus, no switch yet (Alt+Space in the first terminal)
term a; windows 1; focus a
check "last at the start, in a window that has not switched: the next layout" "1" "$(rel last)"
check "and last again: back to the first" "0" "$(rel last)"
mark
check "set 1" "1" "$(kb set 1 | sed 's/.* current=\([^ ]*\) .*/\1/')"
check "set 1: another client is told" "current 1|previous 0|done 0" "$(seen)"
check "set 5: invalid_index" "error 0" "$(kb set 5)"
check "set_relative 7: invalid_how" "error 1" "$(kb rel 7)"
check "set with a serial not the current one: ignored" "1" "$(kb setserial 7 2 | sed 's/.* current=\([^ ]*\) .*/\1/')"
mark
check "manager destroyed: its layout object still switches" "2" "$(kb orphan 2 | sed 's/.* current=\([^ ]*\) .*/\1/')"
check "set 2 after 1: current and previous in one group" "current 2|previous 1|done 0" "$(seen)"
mark; kb set 0 >/dev/null
check "after the errors the others still get events" "current 0|previous 2|done 0" "$(seen)"
kb set 1 >/dev/null

# a = (1, 0). A new window b opened after it: last goes back to ru.
term b; windows 2; term_b=$last_term
check "new window: its own layout" "0" "$(cur)"
check "new window: last is the layout of the window before" "1" "$(rel last)"
kb set 2 >/dev/null
# b = (2, 1)... set 2 from 1: b's previous is 1. a = (1, 0).
focus a
check "window a: its layout back" "1" "$(cur)"
check "window a: last is a's own previous" "0" "$(rel last)"
mark; focus b
check "window b: its pair told in one group" "current 2|done 0" "$(seen)"
check "window b: its layout back, last is b's own previous" "2 1" "$(cur) $(rel last)"

focus a
kb set 0 >/dev/null; kb set 1 >/dev/null; kb set 2 >/dev/null
check "us, ru, ua, then last" "1" "$(rel last)"
check "us, ru, ua, then last: previous is ua" "2" "$(prev)"
check "and last again" "2" "$(rel last)"
check "next after the last layout" "0" "$(rel next)"
check "prev before the first layout" "2" "$(rel prev)"
kb set 0 >/dev/null
key F5; check "SetKeyboardLayout to=2" "2" "$(cur)"
key F6; check "SetKeyboardLayout to=last" "0" "$(cur)"
key F8; check "SetKeyboardLayout to=next" "1" "$(cur)"
key F9; check "SetKeyboardLayout to=prev" "0" "$(cur)"
n=$(wc -l < "$RUN/log")
key F7; check "SetKeyboardLayout to=7: nothing" "0" "$(cur)"
check "SetKeyboardLayout to=7: said so" "1" "$(tail -n +$((n + 1)) "$RUN/log" | grep -c 'SetKeyboardLayout: no layout 7')"
key F8
key F10; check "SetKeyboardLayout to=foo: nothing" "1" "$(cur)"
key F11; check "SetKeyboardLayout to=empty: nothing" "1" "$(cur)"
kb set 0 >/dev/null
key F12; check "SetKeyboardLayout to=4294967297 (1 past 32 bits): nothing" "0" "$(cur)"

kb set 2 >/dev/null; kb set 1 >/dev/null
lock
check "lock: layoutOnLock" "0" "$(cur)"
unlock
check "unlock: the window's layout" "1" "$(cur)"

check "security context: hidden from a sandbox" "plain=yes sandboxed=no" "$(kb sandboxed)"
check "security context: nothing logged as unknown" "0" "$(grep -c 'Blocking unknown protocol dodo_keyboard' "$RUN/log")"

kill "$term_b"; windows 1
check "1000 clients, a window closed under a bound client" \
	"us:English (US),ru:Russian,ua:Ukrainian current=1 previous=2 locks=0,0" "$(kb churn 1000)"

# c = (1, 2), not in focus at the Reconfigure; after it 1 is us, not ru, and 2 still ua
term c; windows 2; focus c; kb set 2 >/dev/null; kb set 1 >/dev/null
# a = (2, 0): neither 0 nor 2 is the next layout the new keymap starts from
focus a
kb set 0 >/dev/null; kb set 2 >/dev/null
printf 'XKB_DEFAULT_LAYOUT=ru,us,ua\n' > "$RUN/config/environment"
# the same Reconfigure leaves <layoutScope>window</layoutScope> for the global one
rc 's|<layoutScope>window</layoutScope>||'
mark
atoll --reconfigure; sleep 1
check "Reconfigure to ru,us,ua: the state again" "layout 0 ru|layout 1 us|layout 2 ua|current 0|previous 1|locks 0,0|done 1" "$(seen)"
check "Reconfigure to ru,us,ua: a new client" "ru:Russian,us:English (US),ua:Ukrainian current=0 previous=1 locks=0,0" "$(kb state)"
check "Reconfigure: last goes to the next layout" "1" "$(rel last)"
check "Reconfigure: and last again back to the first" "0" "$(rel last)"
check "Reconfigure: a set for the old keymap is ignored" "0" "$(kb setserial 0 1 | sed 's/.* current=\([^ ]*\) .*/\1/')"
rc 's|<keyboard>|<keyboard><layoutScope>window</layoutScope>|'
atoll --reconfigure; sleep 1
focus c
check "Reconfigure: a window not in focus forgets its layouts" "0 1" "$(cur) $(rel last)"
kill "$watcher"
echo DONE
atoll --exit
EOF

result=0
for MODE in window global plain one bad variants five overview grab vanish; do
	desktops=
	case $MODE in
		window) layouts=us,ru,ua; keyboard='<layoutScope>window</layoutScope><layoutOnLock>0</layoutOnLock>' ;;
		global) layouts=us,ru,ua; keyboard='<layoutOnLock>1</layoutOnLock>' ;;
		plain) layouts=us,ru; keyboard='' ;;
		one) layouts=us; keyboard='<layoutOnLock>3</layoutOnLock>' ;;
		bad) layouts=us,,ru; variants=,intl; keyboard='<layoutOnLock>x</layoutOnLock>' ;;
		variants) layouts=us,us,ru; variants=,intl; keyboard='' ;;
		five) layouts=us,ru,ua,de,fr; variants=,,,neo; keyboard='' ;;
		grab | vanish) layouts=us; keyboard='' ;;
		overview) layouts=us,ru; desktops='<desktops number="2" prefix="" popupTime="0"/>'
			keyboard='<layoutScope>window</layoutScope><layoutOnLock>0</layoutOnLock>' ;;
	esac
	printf 'XKB_DEFAULT_LAYOUT=%s\n' "$layouts" > "$run/config/environment"
	case $MODE in bad | variants | five) printf 'XKB_DEFAULT_VARIANT=%s\n' "$variants" >> "$run/config/environment" ;; esac
	cat > "$run/config/rc.xml" <<EOF
<?xml version="1.0"?>
<atoll_config>
  $desktops
  <keyboard>
    $keyboard
    <keybind key="A-F5" allowWhenLocked="yes"><action name="SetKeyboardLayout" to="2"/></keybind>
    <keybind key="A-F6"><action name="SetKeyboardLayout" to="last"/></keybind>
    <keybind key="A-F7"><action name="SetKeyboardLayout" to="7"/></keybind>
    <keybind key="A-F8" allowWhenLocked="yes"><action name="SetKeyboardLayout" to="next"/></keybind>
    <keybind key="A-F9"><action name="SetKeyboardLayout" to="prev"/></keybind>
    <keybind key="A-F10"><action name="SetKeyboardLayout" to="foo"/></keybind>
    <keybind key="A-F11"><action name="SetKeyboardLayout" to=""/></keybind>
    <keybind key="A-F12"><action name="SetKeyboardLayout" to="4294967297"/></keybind>
    <keybind key="C-A-Up"><action name="ToggleDesktopOverview"/></keybind>
  </keyboard>
</atoll_config>
EOF
	rm -f "$run/out" "$run/next" "$run/pid"
	rc=0
	MODE=$MODE timeout 120 stdbuf -o0 atoll -C "$run/config" -s "sh $run/scenario.sh" > "$run/log" 2>&1 || rc=$?
	# the scenario outlives an atoll that crashed, and would go on in the next one
	if [ "$rc" != 0 ] && [ -s "$run/pid" ]; then kill "$(cat "$run/pid")" 2>/dev/null || :; fi
	echo "--- keyboard, $MODE"
	cat "$run/out"
	if [ -s "$run/next" ]; then echo "FAIL $(cat "$run/next"): atoll ended here (exit $rc)"; result=1; fi
	if [ "$rc" = 124 ]; then echo "keyboard test ($MODE): atoll ran past 120 s and was stopped"; fi
	if [ "$rc" != 0 ] || ! grep -q '^DONE' "$run/out" || grep -q '^FAIL' "$run/out"; then
		echo "keyboard test failed ($MODE, atoll exit $rc); last lines of the atoll log:"
		grep -v -e '^ ' -e '^$' "$run/log" | tail -n 20
		result=1
	fi
done
exit $result
