#
# SPDX-License-Identifier: BSD-2-Clause
#
# Copyright (c) 2026 Dr. Johannes Brügmann
# clipboard.sh - the selection between the host's display and a compartment:
# 'clipboard create take|give <guest> <program>' prints the script of one
# direction, and every run of it is one transfer. Nothing else crosses.

#@help
# @defcompletion direction  none
#@end

#@help ___clipboard_create_take2
# @command clipboard create take <guest> <program>
# @summary The script that hands the selection of a compartment to the host, once per run: the guest has a record and its template lists the service 'clipboard take'; then the script (printed, not run). A compartment is its own X server and shares no selection with the host's display; this script is the only way out, and every run is one transfer -- put it into the window manager's menu or on a key. Text only, the primary selection (marked with the mouse, pasted with the middle button)
# @group   session
# @example vm-bake clipboard create take raetia thunderbird > ~/.wmx/commands/Guest/raetia/copy
# @see     clipboard create give
# @see     session create x
# @see     template service add
#@end
___clipboard_create_take2() {
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" guest check record $(sq "$1")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" clipboard check service $(sq "$1") take"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" clipboard script take $(sq "$1") $(sq "$2")"
}

#@help ___clipboard_create_give2
# @command clipboard create give <guest> <program>
# @summary The script that hands the host's selection to a compartment, once per run: the guest has a record and its template lists the service 'clipboard give'; then the script (printed, not run). The way in, as 'clipboard create take' is the way out; a template may list one direction without the other
# @group   session
# @example vm-bake clipboard create give raetia thunderbird > ~/.wmx/commands/Guest/raetia/paste
# @see     clipboard create take
# @see     session create x
# @see     template service add
#@end
___clipboard_create_give2() {
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" guest check record $(sq "$1")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" clipboard check service $(sq "$1") give"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" clipboard script give $(sq "$1") $(sq "$2")"
}

#@help __clipboard_check_service2
# @command clipboard check service <guest> <direction>
# @summary The template of the guest's image lists the service 'clipboard <direction>' (read at generation time over the chain): a comment line, else an error line
# @group   session
# @internal
# @see     clipboard create take
# @env     VM_BAKE_TEMPLATE_DIR  the awk program template/awk/template-table.awk
#@end
__clipboard_check_service2() {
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
	if printf '%s\n' "$lines" | grep -qx "clipboard $2"; then
		printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" comment $(sq "guest $1: clipboard $2 (template $t)")"
	else
		printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" error $(sq "clipboard create $2: the template of $1 (${t}) lists no service 'clipboard $2' (template service add <template> clipboard $2)")"
	fi
}

#@help _clipboard_script_take2
# @command clipboard script take <guest> <program>
# @summary Display terminal: the script of the way out. It reads the display of the program's compartment from the file the session script keeps beside its log while the compartment is open (<program>.display), takes the primary selection there with xclip and makes it the primary selection of the display it was started on. Its lines go to the session's log: the direction and the number of characters, never the text. No compartment open, nothing selected or no xclip on the host: a line in the log, exit 1, the host's selection untouched
# @group   session
# @internal
# @see     clipboard create take
#@end
_clipboard_script_take2() {
	local prog=""
	prog=${2%% *}; prog=${prog##*/}
	printf '%s\n' '#!/bin/sh' "# vm-bake clipboard take: guest $1, program $2 -- the selection of its compartment to the host's display, once (clipboard create take $1 $2)"
	printf '%s\n' "log='$VM_BAKE_BASE/.log/session/$1/$prog.log'; mkdir -p \"\${log%/*}\"; exec >> \"\$log\" 2>&1"
	printf '%s\n' "read -r d 2> /dev/null < \"\${log%.log}.display\" || { printf '%s clipboard take: no compartment of %s open\\n' \"\$(date '+%H:%M:%S')\" $(sq "$1: $2"); exit 1; }"
	printf '%s\n' "text=\$(xclip -o -selection primary -display \":\$d\") || { printf '%s clipboard take: nothing selected in :%s\\n' \"\$(date '+%H:%M:%S')\" \"\$d\"; exit 1; }"
	printf '%s\n' "printf '%s' \"\$text\" | xclip -i -selection primary -display \"\$DISPLAY\" || exit 1"
	printf '%s\n' "printf '%s clipboard take: %s characters from :%s to %s\\n' \"\$(date '+%H:%M:%S')\" \"\${#text}\" \"\$d\" \"\$DISPLAY\""
}

#@help _clipboard_script_give2
# @command clipboard script give <guest> <program>
# @summary Display terminal: the script of the way in. It reads the display of the program's compartment from the file the session script keeps beside its log while the compartment is open (<program>.display), takes the primary selection of the display it was started on with xclip and makes it the primary selection of the compartment. Its lines go to the session's log: the direction and the number of characters, never the text. No compartment open, nothing selected or no xclip on the host: a line in the log, exit 1, the compartment's selection untouched
# @group   session
# @internal
# @see     clipboard create give
#@end
_clipboard_script_give2() {
	local prog=""
	prog=${2%% *}; prog=${prog##*/}
	printf '%s\n' '#!/bin/sh' "# vm-bake clipboard give: guest $1, program $2 -- the selection of the host's display to its compartment, once (clipboard create give $1 $2)"
	printf '%s\n' "log='$VM_BAKE_BASE/.log/session/$1/$prog.log'; mkdir -p \"\${log%/*}\"; exec >> \"\$log\" 2>&1"
	printf '%s\n' "read -r d 2> /dev/null < \"\${log%.log}.display\" || { printf '%s clipboard give: no compartment of %s open\\n' \"\$(date '+%H:%M:%S')\" $(sq "$1: $2"); exit 1; }"
	printf '%s\n' "text=\$(xclip -o -selection primary -display \"\$DISPLAY\") || { printf '%s clipboard give: nothing selected on %s\\n' \"\$(date '+%H:%M:%S')\" \"\$DISPLAY\"; exit 1; }"
	printf '%s\n' "printf '%s' \"\$text\" | xclip -i -selection primary -display \":\$d\" || exit 1"
	printf '%s\n' "printf '%s clipboard give: %s characters from %s to :%s\\n' \"\$(date '+%H:%M:%S')\" \"\${#text}\" \"\$DISPLAY\" \"\$d\""
}
