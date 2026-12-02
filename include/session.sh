#
# SPDX-License-Identifier: BSD-2-Clause
#
# Copyright (c) 2026 Dr. Johannes Brügmann
# session.sh - the sessions of vm-bake: 'session create <protocol> <guest>'
# prints the client script that opens a guest from the host -- ssh for a
# terminal, x for one application of the guest shown in a Xephyr
# compartment of the host's X server (the application and its own X server
# run in the guest under screen and xpra, the compartment attaches over
# ssh). Nothing is recorded: the script is rendered from the guest
# record, the image's template and the host's variables, and the user keeps
# it wherever they like.

#@help
# @defgroup session  Sessions
# @order   80
#   A session is a client script, printed by 'session create', that the
#   user keeps and runs: 'ssh' opens a shell in the guest or runs one
#   program there (with a pseudo-terminal), 'xterm' does the same in a
#   window of its own for a launcher without a terminal, and both take the
#   word 'screen' after the program to run it under screen -dR in the
#   guest (session <program>@<guest>: a dropped ssh or a closed window
#   leaves the program running there, 'screen -r' in the guest or the
#   script again take it back; the template carries the package screen);
#   'x' is the same rule for a program with windows: in the guest, under
#   screen <program>@<guest>, xpra starts its own X server and the program
#   on it; on the host the script opens a Xephyr compartment on the host's
#   display and attaches xpra to the guest's server over ssh, so the
#   program's windows appear in the compartment and never touch the host's
#   own X server, and closing the compartment, the host's X session or the
#   ssh leaves the program running in the guest -- the script again shows
#   it. The guest must list the service 'display x' in its template (the
#   template carries the package xpra; the host has xpra and xephyr). The
#   compartment takes VM_BAKE_XEPHYR_SCREEN and VM_BAKE_XEPHYR_DPI; its
#   display number is the one Xephyr takes itself when the script runs
#   (-displayfd). 'console' attaches to the guest's serial console over
#   vm-bhyve (every guest has one), 'rdp' opens the desktop of a Windows
#   guest with VM_BAKE_RDP_CLIENT.
#   Every 'session create' first checks that the guest's template lists
#   the protocol (template session add; resolved over the chain), so the
#   template hierarchy says which sessions a guest offers: console on the
#   root of a family (every guest has a serial console), ssh on the
#   template that brings sshd and the user (freebsd-dev), x on the one
#   that brings the display service (freebsd-x); a child inherits them.
#   A template may also name what a guest offers as applications (template
#   app add: a name, the protocol, the program): 'guest app list' shows
#   them, 'session create app <guest> <name>' prints the script of one.
#   The compartment shares its display with xpra's client, a host process:
#   nothing that runs on the host inside the compartment may ask for a
#   host secret, so the manager VM_BAKE_XEPHYR_WM must be one that starts
#   nothing of its own.
#   xpra's client reads what the guest's server sends: both ends are told
#   to carry the display and nothing else -- no file transfer, no file or
#   URL opened at the other end, no printing, sound, webcam, tray or
#   notifications.
#@end

#@help
# @defcompletion program    none
# @defcompletion display    none
# @defcompletion mux        none
# @defcompletion workdir    none
#@end

#@help ___session_create_ssh1
# @command session create ssh <guest>
# @summary The terminal session, a shell in the guest: the guest has a record and its template lists the session ssh (session check protocol); then the script that opens ssh to <guest>.VM_BAKE_GUEST_DOMAIN on VM_BAKE_SSH_PORT with the host key's private counterpart. A program instead of the shell is a word before the guest: 'session create ssh program <guest> <program>', or held in a multiplexer 'session create ssh screen|tmux <guest> <program>'. Printed, not run: keep it where you like, ~/bin say
# @group   session
# @example vm-bake session create ssh dalmatia > ~/bin/dalmatia
# @see     session create ssh program
# @see     session create ssh screen
# @see     session create xterm
# @see     session create x
# @see     guest make
#@end
___session_create_ssh1() {
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" guest check record $(sq "$1")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" session check protocol $(sq "$1") ssh"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" session script ssh $(sq "$1")"
}

#@help ___session_create_ssh_program2
# @command session create ssh program <guest> <program>
# @summary The terminal session with a program under a pseudo-terminal: the guest has a record and its template lists the session ssh; then the script ('session script ssh program') that opens a terminal ssh into the guest and runs the program in a login shell with the template's env lines, under a pseudo-terminal (ssh -t: claude or vi need one, and ssh grants none when handed a command); arguments given to the script go to the program. The program ends with its ssh
# @group   session
# @example vm-bake session create ssh program dalmatia claude > ~/bin/claude@dalmatia
# @see     session create ssh
# @see     session create app
#@end
___session_create_ssh_program2() {
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" guest check record $(sq "$1")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" session check protocol $(sq "$1") ssh"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" session script ssh program $(sq "$1") $(sq "$2")"
}

#@help ___session_create_ssh_screen2
# @command session create ssh screen <guest> <program>
# @summary The terminal session with a program held in screen: the guest has a record and its template lists the session ssh; then the script ('session script ssh screen') that opens a terminal ssh into the guest and runs the program in a login shell with the template's env lines, under 'screen -dR -S <program>@<guest>' in the guest (named after the last command of the program line and the target of a leading cd, so 'cd git/Infrastruktur && exec claude' is claude@<guest>:Infrastruktur -- one session per guest and repository): an existing session of that name is taken over instead of a second one started, and a dropped ssh or a window closed by mistake leaves the program running in the guest ('screen -r <name>' there, or the script again); the guest's template carries the package screen
# @group   session
# @example vm-bake session create ssh screen dalmatia claude > ~/bin/claude@dalmatia
# @see     session create ssh
# @see     session create app
#@end
___session_create_ssh_screen2() {
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" guest check record $(sq "$1")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" session check protocol $(sq "$1") ssh"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" session script ssh screen $(sq "$1") $(sq "$2")"
}

#@help ___session_create_ssh_tmux2
# @command session create ssh tmux <guest> <program>
# @summary The terminal session with a program held in tmux: the guest has a record and its template lists the session ssh; then the script ('session script ssh tmux') that opens a terminal ssh into the guest and runs the program in a login shell with the template's env lines, under 'tmux new-session -A -D -s <program>@<guest>' in the guest (the name as with screen, its dots and colons as underscores): an existing session of that name is taken over, and a dropped ssh or a window closed by mistake leaves the program running in the guest; the guest's template carries the package tmux
# @group   session
# @example vm-bake session create ssh tmux dalmatia claude > ~/bin/claude@dalmatia
# @see     session create ssh
# @see     session create app
#@end
___session_create_ssh_tmux2() {
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" guest check record $(sq "$1")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" session check protocol $(sq "$1") ssh"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" session script ssh tmux $(sq "$1") $(sq "$2")"
}

#@help __session_create_ssh3
# @internal arity-3 sibling of 'session create ssh' (session create ssh <word> <guest> <program>): the word before the guest is none of program, screen, tmux -- an error line naming the three
#@end
__session_create_ssh3() {
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" error $(sq "session create ssh: program, screen or tmux comes before the guest, not '$1' (session create ssh program|screen|tmux <guest> <program>)")"
}

#@help ___session_create_xterm1
# @command session create xterm <guest>
# @summary The window session, for a launcher without a terminal (a window manager's menu), a shell in the guest: the guest has a record and its template lists the session ssh; then the script that opens an xterm of its own, titled after the guest, with the ssh of 'session create ssh <guest>' as its command. The window closes with its command. A program instead of the shell is a word before the guest: 'session create xterm program <guest> <program>', or held in a multiplexer 'session create xterm screen|tmux <guest> <program>'
# @group   session
# @example vm-bake session create xterm dalmatia > ~/.wmx/commands/Entwicklung/dalmatia
# @see     session create xterm program
# @see     session create xterm screen
# @see     session create ssh
# @see     session create x
#@end
___session_create_xterm1() {
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" guest check record $(sq "$1")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" session check protocol $(sq "$1") ssh"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" session script xterm $(sq "$1")"
}

#@help ___session_create_xterm_program2
# @command session create xterm program <guest> <program>
# @summary The window session with a program under a pseudo-terminal: the guest has a record and its template lists the session ssh; then the script ('session script xterm program') that opens an xterm of its own, titled <program>@<guest>, ssh into the guest and runs the program in a login shell with the template's env lines, under a pseudo-terminal (ssh -t: claude or vi need one, and ssh grants none when handed a command); arguments given to the script go to the program. The program ends with its ssh
# @group   session
# @example vm-bake session create xterm program dalmatia claude > ~/.wmx/commands/Entwicklung/claude@dalmatia
# @see     session create xterm
# @see     session create app
#@end
___session_create_xterm_program2() {
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" guest check record $(sq "$1")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" session check protocol $(sq "$1") ssh"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" session script xterm program $(sq "$1") $(sq "$2")"
}

#@help ___session_create_xterm_screen2
# @command session create xterm screen <guest> <program>
# @summary The window session with a program held in screen: the guest has a record and its template lists the session ssh; then the script ('session script xterm screen') that opens an xterm of its own, titled <program>@<guest>, ssh into the guest and runs the program in a login shell with the template's env lines, under 'screen -dR -S <program>@<guest>' in the guest (named after the last command of the program line and the target of a leading cd, so 'cd git/Infrastruktur && exec claude' is claude@<guest>:Infrastruktur -- one session per guest and repository): an existing session of that name is taken over instead of a second one started, and a dropped ssh or a window closed by mistake leaves the program running in the guest ('screen -r <name>' there, or the script again); the guest's template carries the package screen
# @group   session
# @example vm-bake session create xterm screen dalmatia claude > ~/.wmx/commands/Entwicklung/claude@dalmatia
# @see     session create xterm
# @see     session create app
#@end
___session_create_xterm_screen2() {
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" guest check record $(sq "$1")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" session check protocol $(sq "$1") ssh"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" session script xterm screen $(sq "$1") $(sq "$2")"
}

#@help ___session_create_xterm_tmux2
# @command session create xterm tmux <guest> <program>
# @summary The window session with a program held in tmux: the guest has a record and its template lists the session ssh; then the script ('session script xterm tmux') that opens an xterm of its own, titled <program>@<guest>, ssh into the guest and runs the program in a login shell with the template's env lines, under 'tmux new-session -A -D -s <program>@<guest>' in the guest (the name as with screen, its dots and colons as underscores): an existing session of that name is taken over, and a dropped ssh or a window closed by mistake leaves the program running in the guest; the guest's template carries the package tmux
# @group   session
# @example vm-bake session create xterm tmux dalmatia claude > ~/.wmx/commands/Entwicklung/claude@dalmatia
# @see     session create xterm
# @see     session create app
#@end
___session_create_xterm_tmux2() {
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" guest check record $(sq "$1")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" session check protocol $(sq "$1") ssh"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" session script xterm tmux $(sq "$1") $(sq "$2")"
}

#@help __session_create_xterm3
# @internal arity-3 sibling of 'session create xterm' (session create xterm <word> <guest> <program>): the word before the guest is none of program, screen, tmux -- an error line naming the three
#@end
__session_create_xterm3() {
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" error $(sq "session create xterm: program, screen or tmux comes before the guest, not '$1' (session create xterm program|screen|tmux <guest> <program>)")"
}

#@help ___session_create_console1
# @command session create console <guest>
# @summary The serial console session: the guest has a record and its template lists the session console; then the script that attaches to the guest's console through vm-bhyve ('vm console', under sudo: the console device is root's) -- the loader, the kernel's messages and a panic appear here and nowhere else live; one reader at a time (the nmdm device has one B side), detach with ~. as cu(1) does
# @group   session
# @example vm-bake session create console andalusia > ~/bin/console@andalusia
# @see     session create ssh
# @see     guest log show
# @env     VM_BAKE_CONSOLE  how vm-bhyve offers the console (nmdm or tmux); 'vm console' attaches either way
#@end
___session_create_console1() {
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" guest check record $(sq "$1")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" session check protocol $(sq "$1") console"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" session script console $(sq "$1")"
}

#@help _session_script_console1
# @command session script console <guest>
# @summary Display terminal: the console client script for the guest -- exec sudo vm console <guest>, vm-bhyve attaches to the guest's serial console by VM_BAKE_CONSOLE (cu on the nmdm device, or the tmux session)
# @group   session
# @internal
# @see     session create console
# @env     VM_BAKE_CONSOLE  how vm-bhyve offers the console (nmdm or tmux)
#@end
_session_script_console1() {
	printf '%s\n' '#!/bin/sh' "# vm-bake session console: guest $1 (session create console $1), the serial console over vm-bhyve ($VM_BAKE_CONSOLE)"
	printf '%s\n' "exec sudo vm console '$1'"
}

#@help ___session_create_x2
# @command session create x <guest> <program>
# @summary The compartment session: the guest has a record and its template lists the session x and the service 'display x'; then the script that opens a Xephyr compartment on the host's display and shows one program of the guest in it over xpra -- the program and its X server run in the guest under screen, the compartment attaches to them and may close and come back (printed, not run)
# @group   session
# @example vm-bake session create x dalmatia idea > ~/bin/dalmatia-idea
# @see     session create ssh
# @see     session create xterm
# @see     template service add
#@end
___session_create_x2() {
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" guest check record $(sq "$1")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" session check display $(sq "$1")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" session check protocol $(sq "$1") x"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" session script x $(sq "$1") $(sq "$2")"
}

#@help __session_check_display1
# @command session check display <guest>
# @summary The template of the guest's image lists the service 'display x' (read at generation time over the chain): a comment line, else an error line
# @group   session
# @internal
# @see     session create x
# @env     VM_BAKE_TEMPLATE_DIR  the awk program template/awk/template-table.awk
#@end
__session_check_display1() {
	local img="" t="" cur="" chain="" p="" n=0 lines=""
	IFS= read -r img 2>/dev/null < "$VM_BAKE_BASE/guest/$1/image" || img=""
	IFS= read -r t 2>/dev/null < "$VM_BAKE_BASE/image/$img/template" || t=empty
	cur=$t
	while test "$cur" != empty && test "$n" -lt 32; do
		chain="$cur${chain:+ $chain}"
		IFS= read -r p 2>/dev/null < "$VM_BAKE_BASE/template/$cur/parent" || p=empty
		cur=$p; n=$((n + 1))
	done
	lines=$(awk -v base="$VM_BAKE_BASE" -v family=service -v chain="empty${chain:+ $chain}" -v plain=1 -f "$VM_BAKE_TEMPLATE_DIR/awk/template-table.awk")
	if printf '%s\n' "$lines" | grep -qx 'display x'; then
		printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" comment $(sq "guest $1: display x (template $t)")"
	else
		printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" error $(sq "session create x: the template of $1 (${t}) lists no service 'display x' (template service add <template> display x, then bake again)")"
	fi
}

#@help __session_check_protocol2
# @command session check protocol <guest> <protocol>
# @summary The template of the guest's image lists the session protocol (console, ssh, x, rdp; read at generation time over the chain): a comment line, else an error line naming the template and the line to add. The protocols are the layers of the template hierarchy: console on the root template of a family (every guest has a serial console), ssh on the template that brings sshd and the user, x on the one that brings the display service; a child offers what its parents list
# @group   session
# @internal
# @see     session create ssh
# @see     template session add
# @env     VM_BAKE_TEMPLATE_DIR  the awk program template/awk/template-table.awk
#@end
__session_check_protocol2() {
	local img="" t="" cur="" chain="" p="" n=0 lines=""
	IFS= read -r img 2>/dev/null < "$VM_BAKE_BASE/guest/$1/image" || img=""
	IFS= read -r t 2>/dev/null < "$VM_BAKE_BASE/image/$img/template" || t=empty
	cur=$t
	while test "$cur" != empty && test "$n" -lt 32; do
		chain="$cur${chain:+ $chain}"
		IFS= read -r p 2>/dev/null < "$VM_BAKE_BASE/template/$cur/parent" || p=empty
		cur=$p; n=$((n + 1))
	done
	lines=$(awk -v base="$VM_BAKE_BASE" -v family=session -v chain="empty${chain:+ $chain}" -v plain=1 -f "$VM_BAKE_TEMPLATE_DIR/awk/template-table.awk")
	if printf '%s\n' "$lines" | grep -qx "$2"; then
		printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" comment $(sq "guest $1: session $2 (template $t)")"
	else
		printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" error $(sq "session create $2: the template of $1 (${t}) lists no session '$2' (template session add <template> $2: console on the family's root, ssh where sshd and the user come in, x where the display service does)")"
	fi
}

#@help _session_script_ssh1
# @command session script ssh <guest>
# @summary Display terminal: the ssh client script for the guest -- exec ssh on VM_BAKE_SSH_PORT with the host key's private counterpart, the guest's known_hosts file under .tmp, a shell or the arguments given to the script
# @group   session
# @internal
# @see     session create ssh
# @env     VM_BAKE_HOST_KEY  its private counterpart is the ssh identity
# @env     VM_BAKE_SSH_PORT  the guest's sshd port
# @env     VM_BAKE_GUEST_DOMAIN  the domain the guest's name lives in
#@end
_session_script_ssh1() {
	local key="$VM_BAKE_HOST_KEY"
	case "$key" in "~/"*) eval "key=~$VM_BAKE_OWNER${key#\~}" ;; esac
	printf '%s\n' '#!/bin/sh' "# vm-bake session ssh: guest $1 (session create ssh $1)"
	printf '%s\n' "exec ssh -p $VM_BAKE_SSH_PORT -i '${key%.pub}' -o UserKnownHostsFile='$VM_BAKE_BASE/.tmp/known_hosts.$1' -o StrictHostKeyChecking=accept-new '$VM_BAKE_OWNER@$1.$VM_BAKE_GUEST_DOMAIN' \"\$@\""
}

#@help _session_script_ssh_program2
# @command session script ssh program <guest> <program>
# @summary Display terminal: the ssh client script with a program -- exec ssh -t (a pseudo-terminal for the program) to the guest, where a login shell (sh -lc: /etc/profile and the profile.d the image wrote, then ~/.profile) runs the template's env lines (read over the chain at generation time, VM_BAKE_TEMPLATE_DIR's template-table.awk) as exports and then the program with the arguments given to the script
# @group   session
# @internal
# @see     session create ssh program
# @env     VM_BAKE_HOST_KEY  its private counterpart is the ssh identity
# @env     VM_BAKE_SSH_PORT  the guest's sshd port
# @env     VM_BAKE_GUEST_DOMAIN  the domain the guest's name lives in
# @env     VM_BAKE_TEMPLATE_DIR  the awk program template/awk/template-table.awk, the env lines of the template's chain
#@end
_session_script_ssh_program2() {
	local key="$VM_BAKE_HOST_KEY" img="" t="" cur="" chain="" p="" n=0 exp="" l=""
	case "$key" in "~/"*) eval "key=~$VM_BAKE_OWNER${key#\~}" ;; esac
	IFS= read -r img 2>/dev/null < "$VM_BAKE_BASE/guest/$1/image" || img=""
	IFS= read -r t 2>/dev/null < "$VM_BAKE_BASE/image/$img/template" || t=empty
	cur=$t
	while test "$cur" != empty && test "$n" -lt 32; do
		chain="$cur${chain:+ $chain}"
		IFS= read -r p 2>/dev/null < "$VM_BAKE_BASE/template/$cur/parent" || p=empty
		cur=$p; n=$((n + 1))
	done
	for l in $(awk -v base="$VM_BAKE_BASE" -v family=env -v chain="empty${chain:+ $chain}" -v plain=1 -f "$VM_BAKE_TEMPLATE_DIR/awk/template-table.awk"); do exp="${exp}export ${l%%=*}=\"${l#*=}\"; "; done
	printf '%s\n' '#!/bin/sh' "# vm-bake session ssh: guest $1, program $2 in a login shell with the template's env (session create ssh program $1 $2)"
	printf '%s\n' "exec ssh -t -p $VM_BAKE_SSH_PORT -i '${key%.pub}' -o UserKnownHostsFile='$VM_BAKE_BASE/.tmp/known_hosts.$1' -o StrictHostKeyChecking=accept-new '$VM_BAKE_OWNER@$1.$VM_BAKE_GUEST_DOMAIN' $(sq "sh -lc $(sq "$exp$2 \"\$@\"") sh") \"\$@\""
}

#@help _session_script_ssh_screen2
# @command session script ssh screen <guest> <program>
# @summary Display terminal: the ssh client script with a program under screen -- the ssh -t of 'session script ssh program <guest> <program>' whose remote command is screen -dR -S <program>@<guest> in the guest (named after the last command of the program line, its first word without path and a leading exec, and the target of a leading cd after a colon: 'cd git/Infrastruktur && exec claude' is claude@<guest>:Infrastruktur, one session per guest and repository) around the program in a login shell with the template's env lines exported before it. The screen lives where the program lives: a dropped ssh, a closed window or an ended host session leave the program running, and the script again or any ssh into the guest ('screen -r <name>') takes it back; the guest's template carries the package screen
# @group   session
# @internal
# @see     session create ssh
# @env     VM_BAKE_HOST_KEY  its private counterpart is the ssh identity
# @env     VM_BAKE_SSH_PORT  the guest's sshd port
# @env     VM_BAKE_GUEST_DOMAIN  the domain the guest's name lives in
# @env     VM_BAKE_TEMPLATE_DIR  the awk program template/awk/template-table.awk, the env lines of the template's chain
#@end
_session_script_ssh_screen2() {
	local key="$VM_BAKE_HOST_KEY" prog="$2" dir="" img="" t="" cur="" chain="" p="" n=0 exp="" l=""
	case "$key" in "~/"*) eval "key=~$VM_BAKE_OWNER${key#\~}" ;; esac
	case "$2" in "cd "*) dir=${2#cd }; dir=${dir%%[ ;&|]*}; dir=${dir%/}; dir=${dir##*/} ;; esac
	IFS= read -r img 2>/dev/null < "$VM_BAKE_BASE/guest/$1/image" || img=""
	IFS= read -r t 2>/dev/null < "$VM_BAKE_BASE/image/$img/template" || t=empty
	cur=$t
	while test "$cur" != empty && test "$n" -lt 32; do
		chain="$cur${chain:+ $chain}"
		IFS= read -r p 2>/dev/null < "$VM_BAKE_BASE/template/$cur/parent" || p=empty
		cur=$p; n=$((n + 1))
	done
	for l in $(awk -v base="$VM_BAKE_BASE" -v family=env -v chain="empty${chain:+ $chain}" -v plain=1 -f "$VM_BAKE_TEMPLATE_DIR/awk/template-table.awk"); do exp="${exp}export ${l%%=*}=\"${l#*=}\"; "; done
	prog=${prog##*&&}; prog=${prog##*;}; prog=${prog##*|}; prog=${prog# }; prog=${prog#exec }; prog=${prog%% *}; prog=${prog##*/}
	prog="$prog@$1${dir:+:$dir}"
	printf '%s\n' '#!/bin/sh' "# vm-bake session ssh screen: guest $1, program $2 in the screen session $prog (session create ssh screen $1 $2)"
	printf '%s\n' "exec ssh -t -p $VM_BAKE_SSH_PORT -i '${key%.pub}' -o UserKnownHostsFile='$VM_BAKE_BASE/.tmp/known_hosts.$1' -o StrictHostKeyChecking=accept-new '$VM_BAKE_OWNER@$1.$VM_BAKE_GUEST_DOMAIN' $(sq "exec screen -dR -S $prog sh -lc $(sq "$exp$2 \"\$@\"") sh") \"\$@\""
}

#@help _session_script_ssh_tmux2
# @command session script ssh tmux <guest> <program>
# @summary Display terminal: the ssh client script with a program under tmux -- the ssh -t of 'session script ssh program <guest> <program>' whose remote command is tmux new-session -A -D -s <name> in the guest (the session of that name taken over, other clients detached, or started), around the program in a login shell with the template's env lines exported before it. The name is the one 'session script ssh screen' gives, with an underscore for every colon and dot: 'cd git/Infrastruktur && exec claude' is claude@<guest>_Infrastruktur. A dropped ssh or a closed window leave the program running; the script again or 'tmux attach -t <name>' in the guest take it back; the guest has tmux (template mux tmux)
# @group   session
# @internal
# @see     session create ssh
# @see     template mux tmux
# @env     VM_BAKE_HOST_KEY  its private counterpart is the ssh identity
# @env     VM_BAKE_SSH_PORT  the guest's sshd port
# @env     VM_BAKE_GUEST_DOMAIN  the domain the guest's name lives in
# @env     VM_BAKE_TEMPLATE_DIR  the awk program template/awk/template-table.awk, the env lines of the template's chain
#@end
_session_script_ssh_tmux2() {
	local key="$VM_BAKE_HOST_KEY" prog="$2" dir="" img="" t="" cur="" chain="" p="" n=0 exp="" l=""
	case "$key" in "~/"*) eval "key=~$VM_BAKE_OWNER${key#\~}" ;; esac
	case "$2" in "cd "*) dir=${2#cd }; dir=${dir%%[ ;&|]*}; dir=${dir%/}; dir=${dir##*/} ;; esac
	IFS= read -r img 2>/dev/null < "$VM_BAKE_BASE/guest/$1/image" || img=""
	IFS= read -r t 2>/dev/null < "$VM_BAKE_BASE/image/$img/template" || t=empty
	cur=$t
	while test "$cur" != empty && test "$n" -lt 32; do
		chain="$cur${chain:+ $chain}"
		IFS= read -r p 2>/dev/null < "$VM_BAKE_BASE/template/$cur/parent" || p=empty
		cur=$p; n=$((n + 1))
	done
	for l in $(awk -v base="$VM_BAKE_BASE" -v family=env -v chain="empty${chain:+ $chain}" -v plain=1 -f "$VM_BAKE_TEMPLATE_DIR/awk/template-table.awk"); do exp="${exp}export ${l%%=*}=\"${l#*=}\"; "; done
	prog=${prog##*&&}; prog=${prog##*;}; prog=${prog##*|}; prog=${prog# }; prog=${prog#exec }; prog=${prog%% *}; prog=${prog##*/}
	prog=$(printf '%s' "$prog@$1${dir:+:$dir}" | tr ':.' '__')
	printf '%s\n' '#!/bin/sh' "# vm-bake session ssh tmux: guest $1, program $2 in the tmux session $prog (session create ssh tmux $1 $2)"
	printf '%s\n' "exec ssh -t -p $VM_BAKE_SSH_PORT -i '${key%.pub}' -o UserKnownHostsFile='$VM_BAKE_BASE/.tmp/known_hosts.$1' -o StrictHostKeyChecking=accept-new '$VM_BAKE_OWNER@$1.$VM_BAKE_GUEST_DOMAIN' $(sq "exec tmux new-session -A -D -s $prog sh -lc $(sq "$exp$2 \"\$@\"") sh") \"\$@\""
}

#@help _session_script_xterm_tmux2
# @command session script xterm tmux <guest> <program>
# @summary Display terminal: the window script with a program under tmux -- exec xterm titled after the session, with the ssh -t as its command and tmux new-session -A -D -s <name> in the guest as the remote command around the program in a login shell with the template's env lines exported before it: closing the window leaves the program in its tmux session, the script again takes it back. The name as 'session script ssh tmux' gives it
# @group   session
# @internal
# @see     session create xterm
# @see     template mux tmux
# @env     VM_BAKE_HOST_KEY  its private counterpart is the ssh identity
# @env     VM_BAKE_SSH_PORT  the guest's sshd port
# @env     VM_BAKE_GUEST_DOMAIN  the domain the guest's name lives in
# @env     VM_BAKE_TEMPLATE_DIR  the awk program template/awk/template-table.awk, the env lines of the template's chain
#@end
_session_script_xterm_tmux2() {
	local key="$VM_BAKE_HOST_KEY" prog="$2" dir="" img="" t="" cur="" chain="" p="" n=0 exp="" l=""
	case "$key" in "~/"*) eval "key=~$VM_BAKE_OWNER${key#\~}" ;; esac
	case "$2" in "cd "*) dir=${2#cd }; dir=${dir%%[ ;&|]*}; dir=${dir%/}; dir=${dir##*/} ;; esac
	IFS= read -r img 2>/dev/null < "$VM_BAKE_BASE/guest/$1/image" || img=""
	IFS= read -r t 2>/dev/null < "$VM_BAKE_BASE/image/$img/template" || t=empty
	cur=$t
	while test "$cur" != empty && test "$n" -lt 32; do
		chain="$cur${chain:+ $chain}"
		IFS= read -r p 2>/dev/null < "$VM_BAKE_BASE/template/$cur/parent" || p=empty
		cur=$p; n=$((n + 1))
	done
	for l in $(awk -v base="$VM_BAKE_BASE" -v family=env -v chain="empty${chain:+ $chain}" -v plain=1 -f "$VM_BAKE_TEMPLATE_DIR/awk/template-table.awk"); do exp="${exp}export ${l%%=*}=\"${l#*=}\"; "; done
	prog=${prog##*&&}; prog=${prog##*;}; prog=${prog##*|}; prog=${prog# }; prog=${prog#exec }; prog=${prog%% *}; prog=${prog##*/}
	prog=$(printf '%s' "$prog@$1${dir:+:$dir}" | tr ':.' '__')
	printf '%s\n' '#!/bin/sh' "# vm-bake session xterm tmux: guest $1, program $2 in the tmux session $prog (session create xterm tmux $1 $2)"
	printf '%s\n' "exec xterm -T $(sq "$prog") -e ssh -t -p $VM_BAKE_SSH_PORT -i '${key%.pub}' -o UserKnownHostsFile='$VM_BAKE_BASE/.tmp/known_hosts.$1' -o StrictHostKeyChecking=accept-new '$VM_BAKE_OWNER@$1.$VM_BAKE_GUEST_DOMAIN' $(sq "exec tmux new-session -A -D -s $prog sh -lc $(sq "$exp$2 \"\$@\"") sh") \"\$@\""
}

#@help _session_script_xterm1
# @command session script xterm <guest>
# @summary Display terminal: the window script for the guest -- exec xterm titled after the guest, with the ssh of 'session script ssh <guest>' as its command
# @group   session
# @internal
# @see     session create xterm
# @env     VM_BAKE_HOST_KEY  its private counterpart is the ssh identity
# @env     VM_BAKE_SSH_PORT  the guest's sshd port
# @env     VM_BAKE_GUEST_DOMAIN  the domain the guest's name lives in
#@end
_session_script_xterm1() {
	local key="$VM_BAKE_HOST_KEY"
	case "$key" in "~/"*) eval "key=~$VM_BAKE_OWNER${key#\~}" ;; esac
	printf '%s\n' '#!/bin/sh' "# vm-bake session xterm: guest $1 (session create xterm $1)"
	printf '%s\n' "exec xterm -T $(sq "$1") -e ssh -p $VM_BAKE_SSH_PORT -i '${key%.pub}' -o UserKnownHostsFile='$VM_BAKE_BASE/.tmp/known_hosts.$1' -o StrictHostKeyChecking=accept-new '$VM_BAKE_OWNER@$1.$VM_BAKE_GUEST_DOMAIN' \"\$@\""
}

#@help _session_script_xterm_program2
# @command session script xterm program <guest> <program>
# @summary Display terminal: the window script with a program -- exec xterm titled <program>@<guest>, with the ssh -t of 'session script ssh program <guest> <program>' as its command: the program in a login shell with the template's env lines exported before it
# @group   session
# @internal
# @see     session create xterm program
# @env     VM_BAKE_HOST_KEY  its private counterpart is the ssh identity
# @env     VM_BAKE_SSH_PORT  the guest's sshd port
# @env     VM_BAKE_GUEST_DOMAIN  the domain the guest's name lives in
# @env     VM_BAKE_TEMPLATE_DIR  the awk program template/awk/template-table.awk, the env lines of the template's chain
#@end
_session_script_xterm_program2() {
	local key="$VM_BAKE_HOST_KEY" prog="$2" dir="" img="" t="" cur="" chain="" p="" n=0 exp="" l=""
	case "$key" in "~/"*) eval "key=~$VM_BAKE_OWNER${key#\~}" ;; esac
	case "$2" in "cd "*) dir=${2#cd }; dir=${dir%%[ ;&|]*}; dir=${dir%/}; dir=${dir##*/} ;; esac
	IFS= read -r img 2>/dev/null < "$VM_BAKE_BASE/guest/$1/image" || img=""
	IFS= read -r t 2>/dev/null < "$VM_BAKE_BASE/image/$img/template" || t=empty
	cur=$t
	while test "$cur" != empty && test "$n" -lt 32; do
		chain="$cur${chain:+ $chain}"
		IFS= read -r p 2>/dev/null < "$VM_BAKE_BASE/template/$cur/parent" || p=empty
		cur=$p; n=$((n + 1))
	done
	for l in $(awk -v base="$VM_BAKE_BASE" -v family=env -v chain="empty${chain:+ $chain}" -v plain=1 -f "$VM_BAKE_TEMPLATE_DIR/awk/template-table.awk"); do exp="${exp}export ${l%%=*}=\"${l#*=}\"; "; done
	prog=${prog##*&&}; prog=${prog##*;}; prog=${prog##*|}; prog=${prog# }; prog=${prog#exec }; prog=${prog%% *}; prog=${prog##*/}
	prog="$prog@$1${dir:+:$dir}"
	printf '%s\n' '#!/bin/sh' "# vm-bake session xterm: guest $1, program $2 (session create xterm program $1 $2)"
	printf '%s\n' "exec xterm -T $(sq "$prog") -e ssh -t -p $VM_BAKE_SSH_PORT -i '${key%.pub}' -o UserKnownHostsFile='$VM_BAKE_BASE/.tmp/known_hosts.$1' -o StrictHostKeyChecking=accept-new '$VM_BAKE_OWNER@$1.$VM_BAKE_GUEST_DOMAIN' $(sq "sh -lc $(sq "$exp$2 \"\$@\"") sh") \"\$@\""
}

#@help _session_script_xterm_screen2
# @command session script xterm screen <guest> <program>
# @summary Display terminal: the window script with a program under screen -- exec xterm titled <program>@<guest>, with the ssh -t as its command and screen -dR -S <program>@<guest> in the guest as the remote command around the program in a login shell with the template's env lines exported before it: closing the window leaves the program in its screen, the script again reattaches it
# @group   session
# @internal
# @see     session create xterm
# @env     VM_BAKE_HOST_KEY  its private counterpart is the ssh identity
# @env     VM_BAKE_SSH_PORT  the guest's sshd port
# @env     VM_BAKE_GUEST_DOMAIN  the domain the guest's name lives in
# @env     VM_BAKE_TEMPLATE_DIR  the awk program template/awk/template-table.awk, the env lines of the template's chain
#@end
_session_script_xterm_screen2() {
	local key="$VM_BAKE_HOST_KEY" prog="$2" dir="" img="" t="" cur="" chain="" p="" n=0 exp="" l=""
	case "$key" in "~/"*) eval "key=~$VM_BAKE_OWNER${key#\~}" ;; esac
	case "$2" in "cd "*) dir=${2#cd }; dir=${dir%%[ ;&|]*}; dir=${dir%/}; dir=${dir##*/} ;; esac
	IFS= read -r img 2>/dev/null < "$VM_BAKE_BASE/guest/$1/image" || img=""
	IFS= read -r t 2>/dev/null < "$VM_BAKE_BASE/image/$img/template" || t=empty
	cur=$t
	while test "$cur" != empty && test "$n" -lt 32; do
		chain="$cur${chain:+ $chain}"
		IFS= read -r p 2>/dev/null < "$VM_BAKE_BASE/template/$cur/parent" || p=empty
		cur=$p; n=$((n + 1))
	done
	for l in $(awk -v base="$VM_BAKE_BASE" -v family=env -v chain="empty${chain:+ $chain}" -v plain=1 -f "$VM_BAKE_TEMPLATE_DIR/awk/template-table.awk"); do exp="${exp}export ${l%%=*}=\"${l#*=}\"; "; done
	prog=${prog##*&&}; prog=${prog##*;}; prog=${prog##*|}; prog=${prog# }; prog=${prog#exec }; prog=${prog%% *}; prog=${prog##*/}
	prog="$prog@$1${dir:+:$dir}"
	printf '%s\n' '#!/bin/sh' "# vm-bake session xterm screen: guest $1, program $2 in the screen session $prog (session create xterm screen $1 $2)"
	printf '%s\n' "exec xterm -T $(sq "$prog") -e ssh -t -p $VM_BAKE_SSH_PORT -i '${key%.pub}' -o UserKnownHostsFile='$VM_BAKE_BASE/.tmp/known_hosts.$1' -o StrictHostKeyChecking=accept-new '$VM_BAKE_OWNER@$1.$VM_BAKE_GUEST_DOMAIN' $(sq "exec screen -dR -S $prog sh -lc $(sq "$exp$2 \"\$@\"") sh") \"\$@\""
}

#@help _session_script_x2
# @command session script x <guest> <program>
# @summary Display terminal: the compartment script, ssh -> screen -> xpra (with 'template mux tmux' in the guest's chain a detached tmux session of that name in screen's place, 'tmux has-session' the probe, colon and dot in the name an underscore). xpra in the guest is started without its web server (--html=no) and, in a guest whose sessions carry XDG_RUNTIME_DIR (image runtime write), with that directory's xpra as its one socket directory -- the home may be a view, where no socket can be made; what xpra says goes to the guest's syslog under the tag session-<program>, and a guest whose xpra is not live after 30 seconds ends the script with that said in the log, no attach. On the host: Xephyr takes the first free display itself when the script runs and names it once it answers (-displayfd into a fifo beside the log; two scripts made one after the other never meet on one number; the number stands in <program>.display beside the log while the compartment is open, for 'clipboard create'), with VM_BAKE_XEPHYR_SCREEN, VM_BAKE_XEPHYR_DPI and the cursor theme VM_BAKE_XCURSOR_THEME, titled after guest and program, resizeable, never resetting when its last client leaves, without grabbing mouse and keyboard; the keymap of the host's display copied in with xkbcomp (Xephyr starts with a US map without AltGr), and the layout, variant and options the host's display names (setxkbmap -query) handed to xpra's client as --keyboard-layout, --keyboard-variant and --keyboard-options -- the copied map carries no names, and without them the client tells the guest 'us', so a third level (AltGr: @ on a German keyboard) is lost; the window manager VM_BAKE_XEPHYR_WM inside it (none: no manager; its output in <program>.wm.log beside the log, a process group of its own, killed as a group when the compartment closes). What the script and the window manager say goes to the log beside the records and, through tee, to the host's syslog as well, under the tags session-<program>@<guest> and session-<program>@<guest>.wm, so an event store the host delivers to holds both sides of a session, then the resources Xcursor.theme, Xcursor.size (VM_BAKE_XCURSOR_SIZE) and Xft.dpi merged in with xrdb. In the guest, over the ssh of 'session script ssh' (sh -c with the script's arguments as its positional parameters): the screen session <program>@<guest> is taken if it runs, else started detached (screen -dmS) with a login shell that exports the template's env lines (read at generation time) and execs 'xpra start' in the foreground -- xpra's own X server (Xvfb) on a display xpra picks, named after the program (--session-name), the program as its child (--start-child, the script's arguments appended -- xpra splits the line at blanks again, so an argument with a blank does not survive), the server ending with the program (--exit-with-children), the dpi of the compartment, no mdns, no pulseaudio, no printing, no webcam -- and the shell waits until 'xpra list' shows a live server. Then, on the host, 'xpra attach' into the compartment, to ssh://<user>@<guest>.<domain>:<port>/<program> with the same key and known_hosts as every session (--ssh names the OpenSSH client, so the paramiko of the xpra package stays out), the name resolved in the guest against the live servers' session names: no tray, no notifications, no audio, no opengl (Xephyr has none), windows titled as the program titles them. The compartment closes when the attach ends: the program gone (xpra exits with its children, the screen with xpra) or the compartment closed by hand -- then screen, xpra and the program stay in the guest, 'screen -r <program>@<guest>' there shows xpra's log, and the script again attaches to the same windows; the program is never bound to the host's X session. Everything the script and its children say is appended to VM_BAKE_BASE/.log/session/<guest>/<program>.log, one block per start
# @group   session
# @internal
# @see     session create x
# @see     template env add
# @env     VM_BAKE_HOST_KEY  its private counterpart is the ssh identity
# @env     VM_BAKE_SSH_PORT  the guest's sshd port
# @env     VM_BAKE_GUEST_DOMAIN  the domain the guest's name lives in
# @env     VM_BAKE_XEPHYR_SCREEN  the compartment's size; VM_BAKE_XEPHYR_SCREEN_<program> (setenv) is the size for that program alone
# @env     VM_BAKE_XEPHYR_DPI  the compartment's dpi, and the dpi xpra's server reports to the program; VM_BAKE_XEPHYR_DPI_<program> (setenv) is the dpi for that program alone
# @env     VM_BAKE_XEPHYR_WM  the window manager started inside the compartment, or none
# @env     VM_BAKE_XCURSOR_THEME  the cursor theme the compartment's server draws and its resources name
# @env     VM_BAKE_XCURSOR_SIZE  the cursor size in the compartment's resources
# @env     VM_BAKE_TEMPLATE_DIR  the awk program template/awk/template-table.awk
# @see     template mux tmux
#@end
_session_script_x2() {
	local key="$VM_BAKE_HOST_KEY" img="" t="" cur="" chain="" p="" n=0 exp="" l="" prog="" name="" ssh="" start="" remote="" mux="" probe="" run="" own="" dpi="" screen=""
	case "$key" in "~/"*) eval "key=~$VM_BAKE_OWNER${key#\~}" ;; esac
	IFS= read -r img 2>/dev/null < "$VM_BAKE_BASE/guest/$1/image" || img=""
	IFS= read -r t 2>/dev/null < "$VM_BAKE_BASE/image/$img/template" || t=empty
	cur=$t
	while test "$cur" != empty && test "$n" -lt 32; do
		chain="$cur${chain:+ $chain}"
		test -n "$mux" || IFS= read -r mux 2>/dev/null < "$VM_BAKE_BASE/template/$cur/mux" || mux=""
		IFS= read -r p 2>/dev/null < "$VM_BAKE_BASE/template/$cur/parent" || p=empty
		cur=$p; n=$((n + 1))
	done
	for l in $(awk -v base="$VM_BAKE_BASE" -v family=env -v chain="empty${chain:+ $chain}" -v plain=1 -f "$VM_BAKE_TEMPLATE_DIR/awk/template-table.awk"); do exp="${exp}export ${l%%=*}=\"${l#*=}\"; "; done
	prog=${2%% *}; prog=${prog##*/}; name="$prog@$1"
	own=$(printf '%s' "$prog" | tr -c 'A-Za-z0-9_' '_')
	eval "dpi=\${VM_BAKE_XEPHYR_DPI_$own:-\$VM_BAKE_XEPHYR_DPI}; screen=\${VM_BAKE_XEPHYR_SCREEN_$own:-\$VM_BAKE_XEPHYR_SCREEN}"
	ssh="ssh -p $VM_BAKE_SSH_PORT -i '${key%.pub}' -o UserKnownHostsFile='$VM_BAKE_BASE/.tmp/known_hosts.$1' -o StrictHostKeyChecking=accept-new"
	start="${exp}xpra start --daemon=no --session-name=$prog --start-child=\"$2 \$*\" --exit-with-children=yes --dpi=$dpi --mdns=no --pulseaudio=no --printing=no --webcam=no --file-transfer=no --open-files=no --open-url=no --html=no \${XDG_RUNTIME_DIR:+--socket-dirs=\"\$XDG_RUNTIME_DIR/xpra\"} 2>&1 | logger -t session-$prog"
	probe="screen -S $name -X select ."; run="screen -dmS $name"; mux=${mux:-screen}
	test "$mux" = screen || { name=$(printf '%s' "$name" | tr ':.' '__'); probe="tmux has-session -t $(sq "=$name")"; run="tmux new-session -d -s $name"; }
	remote="$probe > /dev/null 2>&1 && echo $(sq "$mux $name runs, attaching") || { $run sh -lc $(sq "$start") sh \"\$@\"; n=0; until xpra list 2> /dev/null | grep -q LIVE || test \$n -ge 30; do n=\$((n + 1)); sleep 1; done; test \$n -lt 30 || { echo \"$mux $name: xpra is not live after \$n s, what it said stands in the guest's syslog under session-$prog (guest log show $1 messages)\"; exit 1; }; echo \"$mux $name started, xpra live after \$n s\"; }"
	printf '%s\n' '#!/bin/sh' "# vm-bake session x: guest $1, program $2 under $mux and xpra in the guest, shown in a Xephyr compartment (session create x $1 $2)"
	printf '%s\n' "log='$VM_BAKE_BASE/.log/session/$1/$prog.log'; mkdir -p \"\${log%/*}\"; out=\"\${log%.log}.\$\$.out\"; rm -f \"\$out\"; mkfifo \"\$out\" || exit 1; tee -a \"\$log\" < \"\$out\" | logger -t $(sq "session-$prog@$1") & exec > \"\$out\" 2>&1; rm -f \"\$out\"; printf '%s\\n%s session x %s: %s\\n' ========== \"\$(date '+%Y-%m-%d %H:%M:%S')\" $(sq "$1") $(sq "$2")"
	printf '%s\n' "fifo=\"\${log%.log}.\$\$.display\"; rm -f \"\$fifo\"; mkfifo \"\$fifo\" || exit 1"
	printf '%s\n' "XCURSOR_THEME=$(sq "$VM_BAKE_XCURSOR_THEME") Xephyr -displayfd 3 -screen '$screen' -dpi '$dpi' -title $(sq "$1: $2") -resizeable -no-host-grab -noreset -nolisten tcp 3> \"\$fifo\" &"
	printf '%s\n' 'xephyr=$!'
	printf '%s\n' "read -r d < \"\$fifo\"; rm -f \"\$fifo\"; test -n \"\$d\" || { printf 'Xephyr pid %s named no display, no compartment\\n' \"\$xephyr\"; exit 1; }; printf 'compartment :%s, Xephyr pid %s\\n' \"\$d\" \"\$xephyr\"; printf '%s\\n' \"\$d\" > \"\${log%.log}.display\""
	printf '%s\n' "xkbcomp -xkb \"\$DISPLAY\" - 2>/dev/null | xkbcomp - \":\$d\" 2>/dev/null && printf 'keymap of %s copied into :%s\\n' \"\$DISPLAY\" \"\$d\" || printf 'keymap of %s not copied, :%s keeps the server default\\n' \"\$DISPLAY\" \"\$d\""
	printf '%s\n' "kl=\$(setxkbmap -display \"\$DISPLAY\" -query 2>/dev/null | sed -n 's/^layout: *//p'); kv=\$(setxkbmap -display \"\$DISPLAY\" -query 2>/dev/null | sed -n 's/^variant: *//p'); ko=\$(setxkbmap -display \"\$DISPLAY\" -query 2>/dev/null | sed -n 's/^options: *//p'); printf 'keyboard of %s: layout %s, variant %s, options %s\\n' \"\$DISPLAY\" \"\${kl:-unknown}\" \"\${kv:-none}\" \"\${ko:-none}\""
	test "$VM_BAKE_XEPHYR_WM" = none || printf '%s\n' "wmout=\"\${log%.log}.\$\$.wm.out\"; rm -f \"\$wmout\"; mkfifo \"\$wmout\" || exit 1; tee -a \"\${log%.log}.wm.log\" < \"\$wmout\" | logger -t $(sq "session-$prog@$1.wm") &" "set -m; DISPLAY=\":\$d\" $VM_BAKE_XEPHYR_WM < /dev/null > \"\$wmout\" 2>&1 &" 'wm=$!; set +m' "printf 'window manager $VM_BAKE_XEPHYR_WM pid %s, its output in %s\\n' \"\$wm\" \"\${log%.log}.wm.log\"" "n=0; until xrdb -display \":\$d\" -query | grep -q . || test \"\$n\" -ge 50; do n=\$((n + 1)); sleep 0.1; done; printf 'window manager resources after %s tries\\n' \"\$n\""
	printf '%s\n' "printf 'Xcursor.theme: %s\\nXcursor.size: %s\\nXft.dpi: %s\\n' $(sq "$VM_BAKE_XCURSOR_THEME") $(sq "$VM_BAKE_XCURSOR_SIZE") $(sq "$dpi") | xrdb -display \":\$d\" -merge - && xrdb -display \":\$d\" -query | grep -E '^(Xcursor|Xft.dpi)'"
	printf '%s\n' "if $ssh '$VM_BAKE_OWNER@$1.$VM_BAKE_GUEST_DOMAIN' $(sq "sh -c $(sq "$remote") sh") \"\$@\"; then"
	printf '%s\n' "DISPLAY=\":\$d\" xpra attach 'ssh://$VM_BAKE_OWNER@$1.$VM_BAKE_GUEST_DOMAIN:$VM_BAKE_SSH_PORT/$prog' --ssh=$(sq "$ssh") --tray=no --notifications=no --speaker=off --microphone=off --opengl=no --file-transfer=no --open-files=no --open-url=no --title='@title@' \${kl:+\"--keyboard-layout=\$kl\"} \${kv:+\"--keyboard-variant=\$kv\"} \${ko:+\"--keyboard-options=\$ko\"}"
	printf '%s\n' 'rc=$?' "printf '%s xpra attach exit %s, closing the compartment ($name stays in the guest while the program runs)\\n' \"\$(date '+%H:%M:%S')\" \"\$rc\""
	printf '%s\n' 'else' 'rc=$?' "printf '%s the guest did not bring up $name (exit %s), closing the compartment\\n' \"\$(date '+%H:%M:%S')\" \"\$rc\"" 'fi' 
	test "$VM_BAKE_XEPHYR_WM" = none || printf '%s\n' 'kill -- -"$wm" 2>/dev/null'
	printf '%s\n' 'kill "$xephyr" 2>/dev/null' 'wait "$xephyr" 2>/dev/null' 'rm -f "${log%.log}.display"' 'rm -f "${log%.log}.$$.wm.out"' 'exit "$rc"'
}

#@help __session_create_app2
# @command session create app <guest> <name> [<workdir>]
# @summary The session of an application the guest offers. The directory is optional: without it the command is itself with the home as the directory ('session create app <guest> <name> ~'). With it: the guest has a record, the directory is a plain path; then 'session app create', which reads the application's line from the template of the guest's image (template app add; resolved over the chain) and becomes the 'session create' of its protocol -- console and rdp as they are, ssh and xterm a shell or the program under the guest's multiplexer (template mux; screen unless the chain says tmux), x the program in a compartment. The script printed is the one that command prints, and its checks are that command's checks. A program under ssh or xterm starts in <workdir>, a path of the guest below the user's home, an absolute one, or ~ for the home itself; a directory the guest does not have is no error, the program starts in the home. The directory is an argument of the script's making and no part of the template, so one application yields a script per repository -- 'session create app dalmatia claude git/local/vpn-switch' beside the one for git/local/Infrastruktur, each with a session of its own (claude@dalmatia:vpn-switch; claude@dalmatia:~ without a directory), and no guest is rebuilt for it. A shell, console, rdp and x have no directory to start in and are what they are without one. 'guest app list <guest>' names what there is to ask for: one loop over the guests and their applications yields every script, to keep wherever the user likes
# @group   session
# @example vm-bake session create app dalmatia claude > ~/bin/claude@dalmatia
# @example vm-bake session create app dalmatia claude git/local/Infrastruktur > ~/bin/claude@dalmatia
# @example vm-bake session create app raetia thunderbird > ~/bin/thunderbird@raetia
# @see     guest app list
# @see     template app add
# @see     session create ssh
# @see     session create x
#@end
__session_create_app2() {
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" session create app $(sq "$1") $(sq "$2") '~'"
}

#@help ___session_create_app3
# @internal arity-3 sibling of 'session create app' (session create app <guest> <name> <workdir>), the form the shorter one becomes: the guest has a record, the directory is a plain path ('session workdir valid'); then 'session app create'
#@end
___session_create_app3() {
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" guest check record $(sq "$1")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" session workdir valid $(sq "$3")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" session app create $(sq "$1") $(sq "$2") $(sq "$3")"
}

#@help __session_workdir_valid1
# @command session workdir valid <workdir>
# @summary The directory a program of the guest starts in is a plain path: characters of [A-Za-z0-9._/@+-] behind an optional leading ~ (the home), no leading dash, nothing the shell would read -- the script writes it behind a cd in the guest: a comment line, else an error line
# @group   session
# @internal
# @see     session create app
#@end
__session_workdir_valid1() {
	local ok=yes
	case "${1#\~}" in -*|*[!A-Za-z0-9._/@+-]*) ok=no ;; esac
	test -n "$1" || ok=no
	if test "$ok" = yes; then
		printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" comment $(sq "session: directory $1")"
	else
		printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" error $(sq "session create app: invalid directory (characters of [A-Za-z0-9._/@+-] behind an optional leading ~, no leading dash): $1")"
	fi
}

#@help __session_app_create3
# @command session app create <guest> <name> <workdir>
# @summary The application's line read at generation time over the chain of the guest's template (the nearest line of that name): rewrite to 'session create <protocol> <guest>' for a line without a program and to 'session create x <guest> <program>' for x -- these have no directory to start in -- and to 'session create ssh|xterm screen|tmux <guest> <program line>' for a program in a terminal, with 'cd <workdir> || cd; exec <program>' as the program line: a directory the guest does not have is no error, the program starts in the home and cd's line says so, and the session is named <program>@<guest>:<last part of the directory>. Every program of an application runs under the guest's multiplexer, the one the nearest template of the chain names (template mux), screen when none does; an error line when the guest offers no application of that name
# @group   session
# @internal
# @see     session create app
# @env     VM_BAKE_TEMPLATE_DIR  the awk program template/awk/template-table.awk
#@end
__session_app_create3() {
	local img="" t="" cur="" chain="" p="" n=0 line="" proto="" prog="" mux=""
	IFS= read -r img 2>/dev/null < "$VM_BAKE_BASE/guest/$1/image" || img=""
	IFS= read -r t 2>/dev/null < "$VM_BAKE_BASE/image/$img/template" || t=empty
	cur=$t
	while test "$cur" != empty && test "$n" -lt 32; do
		chain="$cur${chain:+ $chain}"
		test -n "$mux" || IFS= read -r mux 2>/dev/null < "$VM_BAKE_BASE/template/$cur/mux" || mux=""
		IFS= read -r p 2>/dev/null < "$VM_BAKE_BASE/template/$cur/parent" || p=empty
		cur=$p; n=$((n + 1))
	done
	line=$(awk -v base="$VM_BAKE_BASE" -v family=app -v chain="empty${chain:+ $chain}" -v plain=1 -f "$VM_BAKE_TEMPLATE_DIR/awk/template-table.awk" | awk -v k="$2" '$1 == k { l = $0 } END { print l }')
	proto=${line#* }; proto=${proto%% *}
	case "$line" in *" "*" "*) prog=${line#* }; prog=${prog#* } ;; esac
	if test -z "$line"; then
		printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" error $(sq "session create app: $1 offers no application '$2' (guest app list $1; template app add <template> $2 <protocol>, template app add program <template> $2 <protocol> <program>)")"
	elif test -z "$prog"; then
		printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" session create $proto $(sq "$1")"
	elif test "$proto" = x; then
		printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" session create x $(sq "$1") $(sq "$prog")"
	else
		printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" session create $proto ${mux:-screen} $(sq "$1") $(sq "cd $3 || cd; exec $prog")"
	fi
}
