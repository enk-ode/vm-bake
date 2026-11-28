#!/bin/sh
#
# SPDX-License-Identifier: BSD-2-Clause
#
# Copyright (c) 2026 Dr. Johannes Brügmann
# vm-bake helpenv - documentation access for environment variables. Each
# file template/environment/<VAR> (and its copies under .env/{local,default})
# holds the effective value on line 1 and the documentation on lines 2+;
# getenv shows line 1, help env shows value and documentation through the
# same cascade (env_resolve_file), so the two can never drift.

#@help ___help_env0
# @command help env [<name> [<location>]]
# @summary Without a name: the ways to go on, as notes -- 'help env <name>' for one variable, 'printenv' for the list of all with their values, 'help environment' for the layers and the pins, 'help intp <function>' for a function's pin. With a name: the variable's source, value and documentation -- the name resolves literal, then VM_BAKE_<name>, then VM_BAKE_INTERPRETER_<name>
# @group   configuration
# @param   name      variable name (full, or short for VM_BAKE_ / VM_BAKE_INTERPRETER_)
# @param   location  the layer to inspect: local | default | template
# @env     VM_BAKE_TEMPLATE_DIR  where the shipped variable templates (and their docs) live
# @example vm-bake help env FREEBSD_SRC
# @see     getenv
# @see     printenv
# @see     help environment
# @see     help intp
#@end
___help_env0() {
        printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" note 'help env <name> shows one variable: the layer and file its value comes from, the value, its documentation'"
        printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" note 'the name may be short, without the prefix of a variable or of an interpreter pin: FREEBSD_SRC, guest_find'"
        printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" note 'help env <name> <location> looks into one layer: local (your override), default (the profile), template (as shipped)'"
        printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" note 'printenv lists every variable with its effective value, printenv <VAR> one of them'"
        printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" note 'help environment explains the layers and how an interpreter pin decides whether a command is shown or run'"
        printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" note 'help intp <function> is the same for the pin of one function; getenv, setenv, unsetenv read and change a value'"
}

#@help __help_env1
# @internal arity-1 of 'help env' (help env <name>): the name resolves to a documented variable (literal, VM_BAKE_<name>, VM_BAKE_INTERPRETER_<name>) -> rewrite to 'help env <variable> <effective layer>', else an error line
#@end
__help_env1() {
        local cand="" var=""
        for cand in "$1" "VM_BAKE_$1" "VM_BAKE_INTERPRETER_$1"; do
                env_resolve_file "$cand" > /dev/null 2>&1 && var=$cand && break
        done
        if test -n "$var"; then
                printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" help env '$var' '$(env_resolve_file "$var" | sed -n 1p)'"
        else
                printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" error 'No documented environment variable: $1'"
        fi
}

#@help _help_env2
# @internal arity-2 of 'help env' (help env <name> <location>): the variable's source (layer and file), its value and its documentation (lines 2+ of the shown file, or of the first deeper layer that documents anything; @tags as labelled sections; VM_BAKE_TEMPLATE_DIR)
#@end
_help_env2() {
        local resolved="" layer="" path="" doc="" l="" d=""
        resolved=$(env_resolve_file "$1" "$2" 2>/dev/null)
        layer=$(printf '%s\n' "$resolved" | sed -n 1p)
        path=$(printf '%s\n' "$resolved" | sed -n 2p)
        for l in "$layer" default template; do
                d=$(env_resolve_file "$1" "$l" 2>/dev/null | sed -n 2p)
                test -n "$d" && tail -n +2 "$d" | grep -q '[^[:space:]]' && doc=$d && break
        done
        test -n "$doc" || doc=$path
        if test -z "$resolved"; then
                printf '# %s: no value in location: %s\n' "$1" "$2"
        else
                printf '# Source: %s (%s)\n' "$path" "$(printf '%s' "$layer" | sed 's/^local$/override/')"
                printf '%s = %s\n\n' "$1" "$(head -n 1 "$path")"
                test "$doc" = "$path" || printf '# (documentation from %s)\n' "$(basename "$(dirname "$doc")")"
                tail -n +2 "$doc" | awk -f "$VM_BAKE_TEMPLATE_DIR/awk/env-doc.awk"
        fi
}
