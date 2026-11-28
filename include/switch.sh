#
# SPDX-License-Identifier: BSD-2-Clause
#
# Copyright (c) 2026 Dr. Johannes Brügmann
# switch.sh - the switches of vm-bake: a switch is a record under a name
# -- the bridge interface of the host it rides on and the host's address on
# that bridge with the prefix length, which is the gateway and resolver of
# every guest on it and names the network a guest's address must lie in.
# A template says 'service net <switch>' for the switch its guests hang
# on; a template without a net line takes VM_BAKE_GUEST_SWITCH. The
# vm-bhyve switch is created as a manual switch on the record's bridge when
# it is missing ('switch ensure'). pf on the bridge is the host's policy,
# not vm-bake's.

#@help
# @defgroup switch  Switches
# @order   55
#   A switch is a record: 'switch add <switch> <bridge> <gateway/prefix>'
#   names the host's bridge the guests of that switch ride on and the
#   host's address on it, which is their gateway and resolver and says what
#   network their addresses must lie in ('guest make' refuses an address
#   outside it). A template points its guests at a switch with 'template
#   service add <template> net <switch>'; a template without a net line
#   takes VM_BAKE_GUEST_SWITCH. Two bridges, two switches: one for guests
#   that talk to each other, one for guests that must not -- what passes
#   between them is pf on the host. 'switch list' shows the records,
#   'switch drop' removes one no template names.
#@end

#@help
# @defcompletion switch   switch
# @defcompletion bridge   none
# @defcompletion gateway  none
#@end

#@help ___switch_add3
# @command switch add <switch> <bridge> <gateway>
# @summary Record a switch: the name a record name, the bridge a plain interface name, the gateway the host's address on the bridge with the prefix length (a.b.c.d/n); an identical re-add is a comment, a differing one is refused (switch drop first). The vm-bhyve switch itself is created when a guest or a bake needs it (switch ensure)
# @group   switch
# @example vm-bake switch add switch0 bridge0 172.16.100.100/24
# @example vm-bake switch add switch1 bridge1 172.16.101.100/24
# @see     switch drop
# @see     switch list
# @see     template service add
#@end
___switch_add3() {
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" switch name valid $(sq "$1")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" switch bridge valid $(sq "$2")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" switch gateway valid $(sq "$3")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" switch record write $(sq "$1") $(sq "$2") $(sq "$3")"
}

#@help __switch_name_valid1
# @command switch name valid <switch>
# @summary The name is a record name ([a-z][a-z0-9_.-]*, vm-bhyve names its switch so): a comment line, else an error line
# @group   switch
# @internal
# @see     switch add
#@end
__switch_name_valid1() {
	case "$1" in
	""|[!a-z]*|*[!a-z0-9_.-]*) printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" error $(sq "switch: invalid name $1 ([a-z][a-z0-9_.-]*)")" ;;
	*) printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" comment $(sq "switch name $1 valid")" ;;
	esac
}

#@help __switch_bridge_valid1
# @command switch bridge valid <bridge>
# @summary The bridge is an interface name ([a-z][a-z0-9_.-]*): a comment line, else an error line
# @group   switch
# @internal
# @see     switch add
#@end
__switch_bridge_valid1() {
	case "$1" in
	""|[!a-z]*|*[!a-z0-9_.-]*) printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" error $(sq "switch: invalid bridge $1 (an interface name, e.g. bridge0)")" ;;
	*) printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" comment $(sq "switch bridge $1 valid")" ;;
	esac
}

#@help __switch_gateway_valid1
# @command switch gateway valid <gateway>
# @summary The gateway is IPv4 with a prefix length of 8 to 30 (a.b.c.d/n): a comment line, else an error line
# @group   switch
# @internal
# @see     switch add
#@end
__switch_gateway_valid1() {
	local ok=no
	case "$1" in [0-9]*.[0-9]*.[0-9]*.[0-9]*/[0-9]*) ok=yes ;; esac
	case "$1" in *[!0-9./]*) ok=no ;; esac
	test "$ok" = no || printf '%s\n' "$1" | awk -F'[./]' '{ ok = (NF == 5 && $5 >= 8 && $5 <= 30); for (i = 1; i <= 4; i++) if ($i > 255) ok = 0; exit !ok }' || ok=no
	if test "$ok" = yes; then
		printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" comment $(sq "switch gateway $1 valid")"
	else
		printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" error $(sq "switch: invalid gateway $1 (a.b.c.d/n with n 8..30, e.g. 172.16.100.100/24)")"
	fi
}

#@help __switch_record_write3
# @command switch record write <switch> <bridge> <gateway>
# @summary No record of that name: rewrite to 'switch record place' with the stamp of now (UTC); the same record already there: a comment line; a differing one: an error line (switch drop first)
# @group   switch
# @internal
# @see     switch add
#@end
__switch_record_write3() {
	local rec="$VM_BAKE_BASE/switch/$1" b="" g=""
	if test ! -f "$rec/gateway"; then
		printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" switch record place $(sq "$1") $(sq "$2") $(sq "$3") $(sq "$(date -u '+%Y-%m-%dT%H:%M:%SZ')")"
		return 0
	fi
	IFS= read -r b 2>/dev/null < "$rec/bridge" || b=-
	IFS= read -r g 2>/dev/null < "$rec/gateway" || g=-
	if test "$b" = "$2" && test "$g" = "$3"; then
		printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" comment $(sq "switch $1: already recorded ($2 $3)")"
	else
		printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" error $(sq "switch $1: recorded as $b $g, not $2 $3 -- switch drop $1 first")"
	fi
}

#@help _switch_record_place4
# @command switch record place <switch> <bridge> <gateway> <created>
# @summary Terminal: the record VM_BAKE_BASE/switch/<switch> -- bridge, gateway and the given created stamp ('switch record write' stamps now, the restore keeps the dump's)
# @group   switch
# @internal
# @completion created none
# @see     switch record write
# @see     switch record restore
#@end
_switch_record_place4() {
	local rec="$VM_BAKE_BASE/switch/$1"
	printf '%s\n' "mkdir -p '$rec' || exit 1"
	printf '%s\n' "printf '%s\\n' $(sq "$2") > '$rec/bridge' && printf '%s\\n' $(sq "$3") > '$rec/gateway' && printf '%s\\n' $(sq "$4") > '$rec/created' || exit 1"
	printf '%s\n' "printf '# switch %s: %s, gateway %s\\n' $(sq "$1") $(sq "$2") $(sq "$3") >&2"
}

#@help ___switch_drop1
# @command switch drop <switch>
# @summary Remove the record: it exists and no template names it (service net, forbid switch); the vm-bhyve switch and the bridge stay the host's
# @group   switch
# @example vm-bake switch drop switch1
# @see     switch add
#@end
___switch_drop1() {
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" switch check $(sq "$1")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" switch check unused $(sq "$1")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" switch remove $(sq "$1")"
}

#@help __switch_check1
# @command switch check <switch>
# @summary The record exists: a comment line, else an error line naming 'switch add'
# @group   switch
# @internal
# @see     switch add
# @see     template service add
#@end
__switch_check1() {
	if test -f "$VM_BAKE_BASE/switch/$1/gateway"; then
		printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" comment $(sq "switch $1 is recorded")"
	else
		printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" error $(sq "unknown switch $1 (switch add $1 <bridge> <gateway/prefix>, or switch list)")"
	fi
}

#@help __switch_check_unused1
# @command switch check unused <switch>
# @summary No template's own list names the switch (service 'net <switch>', forbid 'switch <switch>'): a comment line, else an error line naming the templates
# @group   switch
# @internal
# @see     switch drop
#@end
__switch_check_unused1() {
	local d="" users=""
	for d in "$VM_BAKE_BASE"/template/*/; do
		test -d "$d" || continue
		grep -qx "net $1" "$d/service" 2>/dev/null || grep -qx "switch $1" "$d/forbid" 2>/dev/null || continue
		users="${users:+$users }$(basename "$d")"
	done
	if test -z "$users"; then
		printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" comment $(sq "switch $1: no template names it")"
	else
		printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" error $(sq "switch $1 is named by the template(s) $users (template service drop <template> net $1, template forbid drop switch <template> $1)")"
	fi
}

#@help _switch_remove1
# @command switch remove <switch>
# @summary Terminal: the record directory removed
# @group   switch
# @internal
# @see     switch drop
#@end
_switch_remove1() {
	printf '%s\n' "rm -rf '$VM_BAKE_BASE/switch/$1' && printf '# switch %s dropped\\n' $(sq "$1") >&2"
}

#@help _switch_list0
# @command switch list
# @summary The switch records: name, bridge, gateway, created, and the templates naming each
# @group   switch
# @example vm-bake switch list
# @see     switch add
#@end
_switch_list0() {
	local d="" b="" g="" c="" t="" users="" n=0
	printf '%s\n' "# switch (name  bridge  gateway  created  templates)"
	for d in "$VM_BAKE_BASE"/switch/*/; do
		test -f "$d/gateway" || continue
		IFS= read -r b 2>/dev/null < "$d/bridge" || b=-
		IFS= read -r g 2>/dev/null < "$d/gateway" || g=-
		IFS= read -r c 2>/dev/null < "$d/created" || c=-
		users=""
		for t in "$VM_BAKE_BASE"/template/*/; do
			grep -qx "net $(basename "$d")" "$t/service" 2>/dev/null && users="${users:+$users }$(basename "$t")"
		done
		printf '#   %-12s %-10s %-20s %-22s %s\n' "$(basename "$d")" "$b" "$g" "$c" "${users:--}"
		n=$((n + 1))
	done
	test "$n" -gt 0 || printf '%s\n' "#   (none; switch add <switch> <bridge> <gateway/prefix>)"
}

#@help _switch_ensure1
# @command switch ensure <switch>
# @summary Act terminal (root): the vm-bhyve switch of the record exists, else created as a manual switch on the record's bridge (the host's pf rules live on the bridge); without a record an error at generation time
# @group   switch
# @internal
# @see     guest make
# @see     image builder start
# @see     image firstboot
#@end
_switch_ensure1() {
	local b=""
	IFS= read -r b 2>/dev/null < "$VM_BAKE_BASE/switch/$1/bridge" || { generate_error "switch ensure: unknown switch $1 (switch add $1 <bridge> <gateway/prefix>, or switch list)"; return 0; }
	printf '%s\n' "vm switch list | awk 'NR > 1 && \$1 == \"$1\"' | grep -q . || vm switch create -t manual -b '$b' '$1' || exit 1"
	printf '%s\n' "printf '# switch %s on %s\\n' '$1' '$b' >&2"
}

#@help ___switch_dump_all0
# @command switch dump all
# @summary Batch: one 'switch dump record' per record; none is a comment. Part of 'dump all', before the templates (their net lines name switches)
# @group   switch
# @internal
# @see     dump all
#@end
___switch_dump_all0() {
	local d="" n=0
	for d in "$VM_BAKE_BASE"/switch/*/; do
		test -f "$d/gateway" || continue
		printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" switch dump record $(sq "$(basename "$d")")"
		n=$((n + 1))
	done
	test "$n" -gt 0 || printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" comment 'no switch in this database'"
}

#@help ___switch_dump_record1
# @command switch dump record <switch>
# @summary Batch: the record as one replay line 'switch record restore <switch> <bridge> <gateway> <created>'
# @group   switch
# @internal
# @see     switch dump all
#@end
___switch_dump_record1() {
	local rec="$VM_BAKE_BASE/switch/$1" b=- g=- c=-
	IFS= read -r b 2>/dev/null < "$rec/bridge" || b=-
	IFS= read -r g 2>/dev/null < "$rec/gateway" || g=-
	IFS= read -r c 2>/dev/null < "$rec/created" || c=-
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" switch record restore $(sq "$1") $(sq "$b") $(sq "$g") $(sq "$c")"
}

#@help ___switch_record_restore4
# @command switch record restore <switch> <bridge> <gateway> <created>
# @summary Batch (the replay of a dump): the name valid, then 'switch record compare' -- placed when missing, a comment when the same, an error when a differing record is here
# @group   switch
# @internal
# @completion created none
# @see     switch dump record
#@end
___switch_record_restore4() {
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" switch name valid $(sq "$1")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" switch record compare $(sq "$1") $(sq "$2") $(sq "$3") $(sq "$4")"
}

#@help __switch_record_compare4
# @command switch record compare <switch> <bridge> <gateway> <created>
# @summary No record here: rewrite to 'switch record place' with the dump's stamp; the same record: a comment line; a differing one: an error line (switch drop first)
# @group   switch
# @internal
# @completion created none
# @see     switch record restore
#@end
__switch_record_compare4() {
	local rec="$VM_BAKE_BASE/switch/$1" b="" g="" c=""
	if test ! -f "$rec/gateway"; then
		printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" switch record place $(sq "$1") $(sq "$2") $(sq "$3") $(sq "$4")"
		return 0
	fi
	IFS= read -r b 2>/dev/null < "$rec/bridge" || b=-
	IFS= read -r g 2>/dev/null < "$rec/gateway" || g=-
	IFS= read -r c 2>/dev/null < "$rec/created" || c=-
	if test "$b" = "$2" && test "$g" = "$3" && test "$c" = "$4"; then
		printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" comment $(sq "switch $1: the record is the one of the dump")"
	else
		printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" error $(sq "switch $1: here $b $g created $c, the dump says $2 $3 created $4 -- switch drop $1 first")"
	fi
}
