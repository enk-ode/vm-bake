# vm-bake developer guide

For whoever changes vm-bake: a person or an agent. Every rule is a
sentence you can check, followed by the test of the architecture suite
(`vm-bake-architecture-test.sh`) that checks it. Every example was run in
a sandbox database; the output is what the tool printed.

A sandbox for your own reading, which touches nothing real:

    export VM_BAKE_ROOT=/tmp/vmb VM_BAKE_BASE=/tmp/vmb/sand
    ./vm-bake.sh bootstrap sand minimal

`VM_BAKE_BASE` names the database of every later call. The examples below
write `vm-bake` for `./vm-bake.sh` with that variable set.

Contents: 1 Ten minutes · 2 Words become a function name · 3 The three
classes · 4 Choosing the class · 5 The run · 6 Interpreters and pins ·
7 The environment · 8 Generation time and run time · 9 Top-down: a new
command · 10 The techniques · 11 Help is code · 12 Finding a fault ·
13 Testing · 14 Before the commit · 15 Compiler and binary runner ·
16 What is particular to vm-bake

## 1 Ten minutes: one command from the keyboard to the effect

    $ vm-bake template add freebsd-15.1 freebsd
    # Created template freebsd-15.1 -> template-e662ed3a969f (parent freebsd)

Nothing in vm-bake did that directly. The command generated text, an
interpreter ran the text, and the text was another vm-bake command. To see
one step, pin its function to `cat` (chapter 6) and type the command
again:

    $ vm-bake setintp template_add cat
    $ vm-bake template add freebsd-15.1 freebsd
    "$VM_BAKE_CONTEXT_SCRIPT" template name valid 'freebsd-15.1'
    "$VM_BAKE_CONTEXT_SCRIPT" template check template 'freebsd'
    "$VM_BAKE_CONTEXT_SCRIPT" template add new 'freebsd-15.1' 'freebsd'
    $ vm-bake unsetintp template_add

That is the emission of the function `___template_add2`: two checks, then
the step that acts. Its source is all there is to it:

    ___template_add2() {
    	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" template name valid $(sq "$1")"
    	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" template check template $(sq "$2")"
    	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" template add new $(sq "$1") $(sq "$2")"
    }

Each of the three lines is resolved the same way, down to a function that
emits plain shell. Pin that last one to `cat` and the whole chain runs but
its end is shown instead of executed:

    $ vm-bake setintp template_mint cat
    $ vm-bake template add demo freebsd
    mkdir -p '/tmp/vmb-guide/sand/.templates/template-c5711a3e75a6'
    chmod 0700 '/tmp/vmb-guide/sand/.templates/template-c5711a3e75a6'
    echo 'name=demo' > '/tmp/vmb-guide/sand/.templates/template-c5711a3e75a6/metadata'
    echo 'created=2026-11-26T05:23:44Z' >> '/tmp/vmb-guide/sand/.templates/template-c5711a3e75a6/metadata'
    echo 'freebsd' > '/tmp/vmb-guide/sand/.templates/template-c5711a3e75a6/parent'
    chmod 0600 '/tmp/vmb-guide/sand/.templates/template-c5711a3e75a6/metadata' '/tmp/vmb-guide/sand/.templates/template-c5711a3e75a6/parent'
    ln -sfn '../.templates/template-c5711a3e75a6' '/tmp/vmb-guide/sand/template/demo'
    printf '# Created template %s -> %s (parent %s)\n' 'demo' 'template-c5711a3e75a6' 'freebsd' >&2
    $ vm-bake unsetintp template_mint

No template `demo` exists afterwards. The same chain is in the trace of
the call, `<db>/.log/vm-bake/host/<date>/<time>.<pid>____template_add2.trace`
(chapter 12):

    | process_arguments: provided arguments 'template add freebsd-15.1 freebsd' resolve to function call: '___template_add2 'freebsd-15.1' 'freebsd''
    | process_arguments: Interpreter resolved: sh -c 'tmp=$(mktemp "$VM_BAKE_BASE/.tmp/batch.XXXXXX"); chmod 0600 "$tmp"; cat > "$tmp"; exec "$VM_BAKE_CONTEXT_SCRIPT" batch "$tmp" true'
    = process_arguments: --- input to interpreter ---
    "$VM_BAKE_CONTEXT_SCRIPT" template name valid 'freebsd-15.1'
    "$VM_BAKE_CONTEXT_SCRIPT" template check template 'freebsd'
    "$VM_BAKE_CONTEXT_SCRIPT" template add new 'freebsd-15.1' 'freebsd'

So: words become a function name (2), the function belongs to one of
three classes (3, 4), its output goes to an interpreter (5) chosen by a
pin (6).

## 2 Words become a function name

The rule, in `resolve_call` (`include/engine.sh`):

- The words are joined with `_`; a hyphen inside a word becomes `_`
  (`cloud-init` is `cloud_init`).
- The longest prefix of words that names a function wins; the remaining
  words are its arguments.
- The number of remaining words is the arity and stands as a digit at the
  end of the name. At one level the name with the digit is asked before
  the plain name, and `___` before `__` before `_`.
- Only the first word has aliases (`env` is `environment`).
- A stem that exists, but not with this arity, is the wrong number of
  arguments; no stem at any level is an unknown command.

| typed | function | arguments |
|---|---|---|
| `template add freebsd-15.1 freebsd` | `___template_add2` | `freebsd-15.1` `freebsd` |
| `template add freebsd` | `__template_add1` | `freebsd` |
| `template add` | `__wrong_arity1` | usage line of the family |
| `template list` | `_template_list0` | none |
| `template mux screen freebsd` | `___template_mux_screen1` | `freebsd` |
| `template mux foo freebsd` | `__template_mux2` | `foo` `freebsd` |
| `template check template freebsd` | `__template_check_template1` | `freebsd` |
| `comment 'template freebsd exists'` | `_comment1` | the text |
| `batch plan.txt` | `__batch1` | `plan.txt` |
| `frobnicate x` | `_unknown_command1` | the words |

    $ vm-bake template add
    # Error: wrong number of arguments for 'template add' -- usage:
    #   vm-bake template add <template> [<parent>]
    $ vm-bake frobnicate x
    # Error: unknown command: frobnicate
    # (no such command, or a known command with the wrong number of arguments)
    # Run 'help' for usage.

The wrong arity is itself a combinator: it rewrites to `error` with the
usage lines of the family, taken from the help blocks
(`__wrong_arity1`, `include/engine.sh`):

    __wrong_arity1() {
            local cmd="" usage=""
            cmd=$(printf '%s' "$1" | tr '_' ' ')
            usage=$( ( VM_BAKE_DISPLAY_ANSI=0; help_render query "$cmd" ) 2>/dev/null | grep "^vm-bake $cmd" | paste -sd '|' - | sed 's/|/ | /g')
            printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" error $(sq "wrong number of arguments for '$cmd' -- usage:") $(sq "$usage")"
    }

**The stem table.** A level is not searched; it is looked up. `make
metadata` strips the underscores and the digit from every function of
`include/*.sh` and writes one line per stem into `vm-bake.sh`:

    ANCHOR_STEM_template_add='__template_add1 ___template_add2'
    ANCHOR_STEM_template_mux='__template_mux2'
    ANCHOR_STEM_template_mux_screen='___template_mux_screen1'

The same run rewrites the function lists by class and the map from
function to module in `vm-bake.sh` and in both suites. Run it after every
function you add, rename or remove, and commit the result with the
change: both suites iterate over these lists, so a function missing there
is tested by nothing. `test_function_modules_wellformed` checks the form
of the module map.

## 3 The three classes

A function of a module is one of three things, told by its prefix. There
is nothing else: no helper functions in the modules.
(`test_function_types_only`)

| class | prefix | prints | checked by |
|---|---|---|---|
| terminal | `_` | shell for the interpreter; never a vm-bake line | `test_all_terminal_output` |
| combinator | `__` | exactly ONE line: `"$VM_BAKE_CONTEXT_SCRIPT" <command> ...` | `test_all_combinator_syntax` |
| batch | `___` | any number of such lines, comments, empty lines | `test_all_batch_combinator_syntax` |

- `"$VM_BAKE_CONTEXT_SCRIPT"` is written literally, never expanded.
- A combinator's interpreter takes the first line and drops the rest. A
  combinator that has several things to say is a batch.
- A question about a name or a value is asked inside the combinator that
  rewrites on the answer:

      __template_check_template1() {
      	if test "$1" = empty || test -L "$VM_BAKE_BASE/template/$1"; then
      		printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" comment 'template $1 exists'"
      	else
      		printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" error $(sq "unknown template $1 (template add $1, or template list)")"
      	fi
      }

- No function of a module calls another one as a shell function; it
  writes its command line. (`test_anchor_calls_no_anchor`)
- A combinator writes no command line inside a loop: its interpreter
  runs the first line only, so one line per element is a batch. A loop
  that searches leaves with `return` right after the line.
  (`test_combinator_emits_once`)
- A function has one responsibility: no `case` on an argument with
  several emitting branches, at most 40 code lines.
  (`test_anchor_single_responsibility`)

Terminals come in three kinds, named by the first words of their
`@summary`: a **Display terminal** prints text and is pinned to `cat`, an
**Act terminal** emits shell that changes something and is pinned to `sh`
or `sudo sh`, a **Text terminal** emits a file's content. An Act terminal
without an executing pin would only print; a pin that names no function is
dead. (`test_act_terminals_are_pinned`)

The helpers that do exist (`sq` for quoting, `emit_note`) live in
`engine.sh` and `help.sh`, carry no underscore and emit nothing on their
own.

## 4 Choosing the class

The class is not chosen; it follows from what the function has to print.
Write down the output first, then read the class off this table:

| the function has to print | class | example |
|---|---|---|
| shell that the interpreter runs or shows | terminal `_` | `_template_mint2` |
| exactly one next command line, or `error` | combinator `__` | `__template_add1` |
| one of several command lines, depending on a question to the world | combinator `__` that rewrites on the answer | `__template_check_template1`, `__template_leaf_record3` |
| several command lines, one after the other | batch `___` | `___template_add2` |
| one command line per element of a list | batch `___`, unrolled when generating | `___template_show1` |
| nothing, in some case | the same class, with `comment` as its line | `___dowry_refresh_views1` |

Three checks on the result:

- Count the lines for two elements, not for one. One line per guest is a
  batch, even if your database has one guest.
- A function that prints both a command line and shell is two functions.
- A function that asks a question and then acts is two functions: the
  combinator that asks, and the act it rewrites to.

### What if no class fits

Then the task is not taken apart yet. Divide it into steps until every
step has a class; the batch above them is the list of the steps.

- **A helper is a silent predicate at most** (it answers yes or no and
  prints nothing), and only the machine in `engine.sh` and `help.sh` has
  any. A helper that prints is a reader: it becomes a function of its own
  and a line in the batch that needs it.
- **The order of the arguments does not fit:** a combinator in between
  that only reorders or appends and rewrites (a trampoline, `@internal`).
- **Nothing to do in some case:** one `comment` line that says why. It
  is the neutral element: a no-op under `sh`, a reason under `cat`.
- **A loop seems necessary in the emitted shell:** the list is known when
  generating (unroll it), or another program can do the choosing.

Three cases from this repository's history.

**A combinator that wrote one line per guest** (commit `21ec75e`,
`include/dowry.sh`). `dowry add` ends with `dowry refresh views <dowry>`,
which places the refreshed dowry into the view of every guest whose
template hands it out with `copy overwrite`. Its body ends:

    		any=yes
    		printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" guest dowry place overwrite $(sq "$g")"
    	done
    	test "$any" = yes || printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" comment $(sq "dowry $1: no guest's template hands it out with copy overwrite")"
    }

Before, this body stood under the name `__dowry_refresh_views1`. A
combinator's interpreter runs the first line only: with two such guests
the first got the dowry and the second did not, without a word. The fix
is the third underscore and nothing else:

    -__dowry_refresh_views1() {
    +___dowry_refresh_views1() {

The unit test had one such guest and so saw one line; it has two now.

**Two forms with a copied body** (`guest log show`, `include/guest.sh`).
`guest log show <guest>` shows every log of a guest, `guest log show
<guest> <name>` one. The first draft was two terminals with the same
body, which fits no rule. Taken
apart, the form without a name is the list of the names, unrolled, and
only the form with a name does anything:

    ___guest_log_show1() {
    	...
    	for s in $names; do
    		printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" guest log show $(sq "$1") $(sq "$s")"
    	done
    }

    ___guest_log_show2() {
    	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" guest check record $(sq "$1")"
    	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" guest check running $(sq "$1")"
    	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" guest log listed $(sq "$1") $(sq "$2")"
    	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" guest log read $(sq "$1") $(sq "$2")"
    }

No word `all` was needed: the form without a name already means all.

**A loop in the emission** (commit `80b1d75`, `_session_script_x2`,
`include/session.sh`). The session script looked for the first free X
display itself:

    -	printf '%s\n' "d=$VM_BAKE_XEPHYR_FIRST; while test -e \"/tmp/.X11-unix/X\$d\"; do d=\$((d + 1)); done; printf 'compartment :%s\\n' \"\$d\""

The number is not known when generating, so it cannot be unrolled. The
X server can choose it (`-displayfd`) and report it; the loop, a second
loop that waited for the server, and a variable went away (lines
shortened at `...`):

    +	printf '%s\n' "fifo=\"\${log%.log}.\$\$.display\"; rm -f \"\$fifo\"; mkfifo \"\$fifo\" || exit 1"
    +	printf '%s\n' "XCURSOR_THEME=$(sq "$VM_BAKE_XCURSOR_THEME") Xephyr -displayfd 3 -screen ... 3> \"\$fifo\" &"
    +	printf '%s\n' "read -r d < \"\$fifo\"; rm -f \"\$fifo\"; test -n \"\$d\" || { printf 'Xephyr pid %s named no display, no compartment\\n' \"\$xephyr\"; exit 1; }; ..."

In all three the complicated part was the first solution, not the
problem.

## 5 The run

One call is: produce (the function prints), interpret (the pin's program
reads that text), combine the two exit codes.

- **The environment is discarded.** The tool re-executes itself under
  `env -` with the variables of its database. A variable in front of the
  command never has an effect:

      $ VM_BAKE_TERMINAL_INTERPRETER=sh vm-bake getenv VM_BAKE_TERMINAL_INTERPRETER
      # Source: /tmp/vmb-guide/sand/.env/default/VM_BAKE_TERMINAL_INTERPRETER (default)
      cat

  From the process the tool takes the database (`VM_BAKE_BASE`), the
  owner (`VM_BAKE_OWNER`) and what its own nested calls hand down (trace
  file and depth, keep-going, `TERM`). Everything else is set with
  `setenv`.
- **The function of the typed command has the caller's stdin**; the
  lines a batch runs have none (the runner gives each `/dev/null`).
  `batch` without a file takes its lines from there
  (`vm-bake dump | vm-bake batch`).
- **A batch runs line by line.** Its interpreter stores the lines in
  `.tmp/` and hands the file to the runner; the runner resolves each line
  anew, so each line runs under its own pin.
  `batch <file>` itself is a combinator that asks one question and
  rewrites to the runner (`__batch1`, `include/database.sh`):

      __batch1() {
              if test -r "$1"; then
                      printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" batch '$1' false"
              else
                      printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" error 'batch: file not found or not readable: $1'"
              fi
      }

- **Fail-fast.** The first failing line ends the batch:

      $ cat plan.txt
      # three lines, the second fails
      "$VM_BAKE_CONTEXT_SCRIPT" template add a
      "$VM_BAKE_CONTEXT_SCRIPT" template mux foo a
      "$VM_BAKE_CONTEXT_SCRIPT" template add b
      $ vm-bake batch /tmp/vmb-guide/plan.txt
      # Created template a -> template-f100254c3215 (parent empty)
      # Error: template mux: unknown multiplexer foo (screen | tmux)
      # failed: "$VM_BAKE_CONTEXT_SCRIPT" template mux foo a

      # Batch execution stopped due to error (fail-fast mode)
      # Summary: 1 succeeded, 1 failed
      # Error: Command failed with exit 153

  With `setenv VM_BAKE_BATCH_KEEP_GOING 1` every line runs and the batch
  still fails:

      # Created template a -> template-affa7287051a (parent empty)
      # Error: template mux: unknown multiplexer foo (screen | tmux)
      # failed: "$VM_BAKE_CONTEXT_SCRIPT" template mux foo a
      # Created template b -> template-e6f5478a85b4 (parent empty)
      # Error: Command failed with exit 158

  Keep-going belongs to the batch that was started with it; a batch
  nested below decides for itself. (`test_batch_error_propagation`,
  `test_recursive_batch_error_propagation`,
  `test_all_batch_keep_going_precise`)
- **Exit codes.** The tool ends with 0 or 1. Inside, a batch returns
  `128 + slot`, a pointer to its record `.tmp/batch-exits/<slot>`; 153
  above is slot 25. Whether a code is a pointer is decided by who the
  child was, never by the value. Do not change the dispatch or this
  arithmetic without announcing it: every command depends on it.

## 6 Interpreters and pins

The arrangement is that of man(1), and as old: `man` produces a text and
hands it to a pager, and the environment names the pager (`MANPAGER`,
`PAGER`). One page, three pagers:

    man ls                             # less shows it, screen by screen
    MANPAGER=cat man ls                # the text as man produced it, nothing interprets it
    MANPAGER='col -b | lpr' man ls     # the same text goes to the printer

`man` is the same program in all three lines and knows nothing of
screens or printers; what becomes of its text is the pager's business.
(`col -b` takes out the overstriking a terminal shows as bold; the print
system makes the page from the plain text.)

A function of vm-bake produces a text and hands it to an interpreter, and
the environment names the interpreter (`VM_BAKE_INTERPRETER_<name>`).
One function, three interpreters:

    vm-bake setintp <name> sh           # the text is run
    vm-bake setintp <name> cat          # the text as the function produced it, nothing runs it
    vm-bake setintp <name> 'sudo sh'    # the same text is run as root

The function is the same in all three lines and knows nothing of
privileges or of where its text is run; that is the interpreter's
business.

The interpreter of a call is found in this order (`pin_of`):

1. `VM_BAKE_INTERPRETER_<name><arity>`, the pin of one arity;
2. `VM_BAKE_INTERPRETER_<name>`, the pin of the family;
3. the default of the class: `VM_BAKE_TERMINAL_INTERPRETER` (`cat`),
   `VM_BAKE_COMBINATOR_INTERPRETER` (re-invokes the one line),
   `VM_BAKE_BATCH_COMBINATOR_INTERPRETER` (stores the lines, runs the
   runner).

`<name>` is the command's words joined by underscores, without the
arity: `template add new` is `template_add_new`. The core of `pin_of`
(`include/engine.sh`):

    eval "PIN=\${VM_BAKE_INTERPRETER_${m}:-}"
    [ -n "$PIN" ] || eval "PIN=\${VM_BAKE_INTERPRETER_${m%[0-9]}:-}"
    [ -n "$PIN" ] || case "$1" in
      ___*) PIN=$VM_BAKE_BATCH_COMBINATOR_INTERPRETER ;;
      __*)  PIN=$VM_BAKE_COMBINATOR_INTERPRETER ;;
      *)    PIN=$VM_BAKE_TERMINAL_INTERPRETER ;;
    esac
    case "$PIN" in sh) test "$VM_BAKE_OWNER" = "$(id -un)" || PIN="sudo -u $VM_BAKE_OWNER sh" ;; esac

    $ vm-bake getintp template_mint
    # Source: /tmp/vmb-guide/sand/.env/default/VM_BAKE_INTERPRETER_template_mint (default)
    sh
    $ vm-bake getintp template_list
    # Source: /tmp/vmb-guide/sand/.env/default/VM_BAKE_INTERPRETER_template_list (default)
    cat
    $ vm-bake getintp template_add
    # Error: getenv: variable VM_BAKE_INTERPRETER_template_add not found in any layer

The last one has no pin: a batch, it runs under the class default.

- `setintp <name> <interpreter>`, `getintp <name>`, `unsetintp <name>`
  are only shorthand for `setenv`, `getenv`, `unsetenv` of that variable.
  The class defaults are set with `setenv` under their full names.
  (`__setintp2`, `include/intp.sh`)

      __setintp2() {
              printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" setenv VM_BAKE_INTERPRETER_$1 $(sq "$2")"
      }
- **vm-bake acts when typed.** The profile pins every Act terminal to
  `sh` or `sudo sh` and every Display terminal to `cat`. To read first,
  pin the one function to `cat`, as in chapter 1; `unsetintp` brings the
  profile's pin back.
- **Never set a class default to `cat` to read a plan.** A batch class
  under `cat` prints its lines and runs none of them, `setenv` and
  `unsetenv` included: the way back is then closed. Pin the batch by its
  name.
- The pin `sh` means the owner's shell: when the caller is not
  `VM_BAKE_OWNER`, it becomes `sudo -u <owner> sh`.
- The pin of a call is read from the store at that moment; nothing keeps
  an environment in step by hand. (`test_pin_resolved_from_store`)
- **Profiles.** `template/environment/VM_BAKE_PROFILE_MINIMAL` and
  `_ALL` list, on line 1, the variables that `bootstrap` and `environment
  init` copy into the database. Every shipped variable file is listed in
  `ALL` and every entry has its file. (`test_profile_template_bijection`)
  A new pin therefore needs three things: the file, and its name in both
  lists.

## 7 The environment

A variable is a file; line 1 is the value, the rest is its documentation.
Three layers, the first that has the file answers:

| layer | path | written by |
|---|---|---|
| local | `<db>/.env/local/<VAR>` | `setenv`, `setintp` |
| default | `<db>/.env/default/<VAR>` | `bootstrap`, `environment init` (from the profile) |
| template | `template/environment/<VAR>` | the checkout or package |

    $ vm-bake help env TERMINAL_INTERPRETER
    # Source: /tmp/vmb-guide/sand/.env/default/VM_BAKE_TERMINAL_INTERPRETER (default)
    VM_BAKE_TERMINAL_INTERPRETER = cat

    Default interpreter for terminal functions (single underscore prefix: _).
    ...

- `getenv <VAR>` names the layer that answered; `printenv` lists the
  whole resolved environment; `unsetenv` removes the local file, so the
  default applies again.
- `environment cache on` keeps the resolved environment between calls;
  `setenv` and `unsetenv` rebuild it. `setenv` is a batch of four steps
  (`___setenv2`, `include/database.sh`):

      ___setenv2() {
              printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" setenv name valid '$1'"
              printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" environment frozen allows '$1'"
              printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" setenv write '$1' $(sq "$2")"
              printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" environment cache refresh"
      }
- **After a new version** (a pull, a new package) run `vm-bake
  environment init`: it refreshes `.env/default` from the profile and
  leaves `.env/local` alone. Without it a command that reads a new
  variable stops with `parameter not set`.
- A command documents every `VM_BAKE_*` variable its body reads with an
  `@env` line. (`test_help_env_documented`) A variable no function reads
  is removed, with its file and its entries in both profile lists.

## 8 Generation time and run time

The function that generates reads the world: records, files, variables,
catalogues. It burns what it found into the text it prints. The printed
text reads the world only for what an earlier line of the same text
creates.

- Generating changes nothing. Every function is run against a read-only
  database under a `cat` pin and must neither fail nor write.
  (`test_readonly_database`)
- A check before an act returns the act or an error, as one combinator:

      __template_leaf_record3() {
      	local cur=""
      	if test ! -f "$VM_BAKE_BASE/template/$1/$2"; then
      		printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" template leaf write $(sq "$1") $(sq "$2") $(sq "$3")"
      	else
      		IFS= read -r cur < "$VM_BAKE_BASE/template/$1/$2"
      		if test "$cur" = "$3"; then
      			printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" note $(sq "template $1: $2 unchanged ($3)")"
      		else
      			printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" error $(sq "template $1: $2 is '$cur' (immutable: template $2 drop $1, then add)")"
      		fi
      	fi
      }

      $ vm-bake template bake chroot freebsd
      # template freebsd: bake = chroot
      $ vm-bake template bake chroot freebsd
      # template freebsd: bake unchanged (chroot)
      $ vm-bake template bake autoinstall freebsd
      # Error: template freebsd: bake is 'chroot' (immutable: template bake drop freebsd, then add)

- **No loop in the emission.** `for`, `while`, `until` in emitted shell
  are refused; a list is unrolled when generating, one line per element.
  The one exception is waiting for the world, a `while` or `until` with a
  `sleep` in the same line. (`test_all_terminal_output`)

## 9 Top-down: a new command

The method, shown on `template mux screen|tmux <template>`, the
multiplexer a template gives its sessions.

1. **Write the task as a list, without conditions.** Three or four words
   per item, one verb: *check the template*, *record the multiplexer*.
2. **Define the forms as a table before any code**, and strike what is
   redundant:

   | form | meaning |
   |---|---|
   | `template mux screen <template>` | the sessions use screen |
   | `template mux tmux <template>` | the sessions use tmux |
   | `template mux drop <template>` | the template's own setting is removed |

   A copied body, a sentinel value on an argument's place, or a `case` in
   the generator are signs that this table is missing.
3. **The class follows the output.** Two items: a batch. One line that
   depends on a question: a combinator. Shell: a terminal.
4. **Bundle the checks.** A check many commands share is one combinator
   that answers `comment` or `error` (`template check template`); it is
   the first line of every batch that acts on a template.
5. **Name from the vocabulary**: `check`, `ensure`, `write`, `record`,
   `take`, `release`, `mount`; no new words for old things.
6. **Write the bodies.** Here two lines each:

       ___template_mux_screen1() {
       	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" template check template $(sq "$1")"
       	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" template leaf record $(sq "$1") mux screen"
       }

   `template leaf record` and the Act terminal below it, `template leaf
   write`, existed already: a new scalar costs no new terminal.
7. **The help block** above each function (chapter 11).
8. **The pin.** A new Act terminal gets its file
   `template/environment/VM_BAKE_INTERPRETER_<name>` (line 1 `sh` or
   `sudo sh`, line 2 why) and its name in both profile lists. The batches
   here need none.
9. `make metadata`, then the test (chapter 13): one unit test that reads
   the plan and the result through the API.

       $ vm-bake setintp template_mux_tmux cat
       $ vm-bake template mux tmux freebsd-15.1
       "$VM_BAKE_CONTEXT_SCRIPT" template check template 'freebsd-15.1'
       "$VM_BAKE_CONTEXT_SCRIPT" template leaf record 'freebsd-15.1' mux tmux
       $ vm-bake unsetintp template_mux_tmux
       $ vm-bake template mux screen freebsd
       # template freebsd: mux = screen

## 10 The techniques

**An enum is a word in the path.** Each variant is a word of the command
and has its own function; there is no `if` and no `case` on it. An
unknown word does not name a function, so the call falls to the shorter
stem with one argument more, a combinator that writes the error line:

    __template_mux2() {
    	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" error $(sq "template mux: unknown multiplexer $1 (screen | tmux)")"
    }

    $ vm-bake template mux foo freebsd
    # Error: template mux: unknown multiplexer foo (screen | tmux)

The word stands before the arguments, because the resolver tells words
apart only there. An enum that lives in the data is read when generating
and rewritten into the word: `image create <template> <image>` reads the
template's base and becomes `image create release ...` or `image create
image ...` (`__image_create2`, `include/image.sh`; the chain walk before
it left out):

    case "${base%% *}" in
    	release|image) printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" image create ${base%% *} $(sq "$1") $(sq "$2")" ;;
    	*) printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" error $(sq "image create: template $1 has no release or image base (${base:-none}; a stage base is not baked yet)")" ;;
    esac

One branch rewrites, the other is the error: that is a question, not a
dispatch.

**The argument stack grows to the right.** Each step finds out one detail
and appends it; the next step receives it as its last argument. Where the
order does not fit, a combinator in between reorders.

**An arity family: only the longest form works.** Every shorter form
writes only calls that carry its own words and arguments and more. It
never copies the body and never emits shell. The more is

- a definite value: `template add <template>` is `template add
  <template> empty`;

      __template_add1() {
      	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" template add $(sq "$1") empty"
      }

- each element, unrolled: the form without a name writes the form with a
  name once per element;
- or a word of an enum in the path.

The arity never selects another operation; a different operation gets its
own word. The family has one `@command` block, with the optional
argument in brackets; the other forms are `@internal arity-N sibling`. The only exceptions are the variadic commands of the machine:
`error`, `log`, `help`, `complete`, `batch`.
(`test_arity_family_delegates`)

**Optional means delegate, and the default is a useful value.** The form
without the argument determines the default and rewrites; it does not
answer with an error line where a sensible value exists (`session create
app <guest> <name>` is the same command with `~` as the directory). What
belongs to one call is an argument, not a line in a record.

**Unrolling.** `template show` writes one line per list family, read from
`TEMPLATE_FAMILIES` when generating:

    $ vm-bake setintp template_show cat
    $ vm-bake template show freebsd-15.1
    "$VM_BAKE_CONTEXT_SCRIPT" template check template 'freebsd-15.1'
    "$VM_BAKE_CONTEXT_SCRIPT" template chain head 'freebsd-15.1'
    "$VM_BAKE_CONTEXT_SCRIPT" template chain table 'freebsd-15.1' package
    "$VM_BAKE_CONTEXT_SCRIPT" template chain table 'freebsd-15.1' pkgfile
    ... (one line per family, 18 in all)
    $ vm-bake unsetintp template_show

A batch that finds nothing to do writes one `comment` line saying so:
`comment` is the neutral element, a no-op under `sh` and a reason under
`cat`.

**Inheriting and overriding.** Three places, one idea, the nearer wins:
the pin of an arity over the family over the class (6); local over
default over template (7); and the chain of templates. In the chain a
scalar (`base`, `bake`, `firmware`, `resource`, `topology`, `mux`) comes
from the nearest ancestor that sets it; a list is the union of the chain
minus the masks:

    $ vm-bake template package add freebsd git
    $ vm-bake template package add freebsd doas
    $ vm-bake template package drop freebsd-15.1 doas
    # Error: template freebsd-15.1: no own package entry doas (template package show freebsd-15.1; an inherited entry: template package mask)
    $ vm-bake template package mask freebsd-15.1 doas
    # template freebsd-15.1: package mask doas
    $ vm-bake template package show freebsd-15.1
    # package of freebsd-15.1 (origin  entry)
    #   freebsd          git

What only one guest shall get is a child template of its own, not a
parent plus masks. Records are immutable: drop, then add.

**Notes from acts.** A bare `# text` line in an Act terminal's emission
is a comment for `sh` and vanishes. An Act terminal reports with
`emit_note "..."`, which emits a `printf ... >&2`; a file with a `#` line
is written with a here-document. Display terminals print their `#` lines
plainly. (`test_terminal_notes_reach_stderr`)

## 11 Help is code

Every function has a block directly above it; the body carries no
comments, because the block is the place for them.
(`test_help_blocks_present`)

    #@help __template_add1
    # @command template add <template> [<parent>]
    # @summary Create a template below a parent (the root 'empty' when none is named): rewrite to 'template add <template> empty'
    # @group   template
    # @example vm-bake template add freebsd
    # @example vm-bake template add freebsd-15.1 freebsd
    # @see     template list
    # @see     template drop
    #@end
    __template_add1() {
    	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" template add $(sq "$1") empty"
    }

- A block is `@command` (with `@summary` and `@group`) or `@internal`
  with a sentence. Known tags only: `command summary group param option
  returns example see since env internal completion defcompletion
  defgroup order parent topic`. (`test_help_blocks_conform`)
- Every `@group` is defined, every `@see` names a command or group, no
  command path occurs twice, every `<placeholder>` has a completion
  source. (`test_help_graph_resolves`)
- An `@internal` command is absent from the overview; `help <command>`
  still shows it. It is a step of the engine, not a way to operate the
  tool: never give one to a user. (`test_help_internal_hidden`)
- The summary says what the function does in the terms of the chain: the
  checks, then the step it rewrites to. `help <command>`, `help <group>`,
  the manual and the shell completion are all rendered from these blocks.
- `make manpage` writes `docs/vm-bake.8.md`, `docs/vm-bake.8` and the
  HTML from `help manual`; run it when a public block changed.

## 12 Finding a fault

In this order; each step is cheaper than the next.

1. **The environment.** `getenv <VAR>` and `getintp <name>` name the
   layer that answers. Most surprises are a local override or a default
   that `environment init` has not refreshed.
2. **The command.** `setintp <name> cat`, type the command, read the
   emission, `unsetintp <name>`. Walk down the chain one function at a
   time.
3. **The trace.** Every call writes
   `<db>/.log/vm-bake/host/<date>/<time>.<pid>_<function>.trace`, and
   every nested call appends to it, indented by `>  ` per level. Five
   kinds of lines answer nearly everything:

       | process_arguments: provided arguments 'template mint demo freebsd' resolve to function call: '_template_mint2 'demo' 'freebsd''
       | process_arguments: Interpreter resolved: cat
       = process_arguments: --- input to interpreter ---
       > process_arguments: --- output from interpreter ---
       | process_arguments: producer exit code: 0
       | process_arguments: consumer exit code: 0
       | process_arguments: final EXIT_BITS: 0.0

   Which function, which interpreter, what the function printed, what
   the interpreter answered (the output of `pkg`, `ssh`, `zfs` is here),
   and which side failed: the producer is the function, the consumer the
   interpreter.
4. **The remains of a batch.** A failed batch keeps its lines and its
   record. `# Error: Command failed with exit 175` is slot 47:

       $ cat <db>/.tmp/batch.47
       "$VM_BAKE_CONTEXT_SCRIPT" template check template 'freebsd'
       "$VM_BAKE_CONTEXT_SCRIPT" template leaf record 'freebsd' bake autoinstall
       $ cat <db>/.tmp/batch-exits/47
       0|__template_check_template1 ''\''freebsd'\'''|
       1|__template_leaf_record3 ''\''freebsd'\''' 'bake' 'autoinstall'|

   One line per executed command: exit code, function, arguments.

A line `# ...` on your terminal comes from one of two functions of
`include/engine.sh`. `comment` is text for whoever reads a plan and a
no-op when run; `note` is a message that reaches stderr when run:

    _comment1() {
      printf '# %s\n' "$1"
    }

    _note1() {
            local t
            t=$(sq "$1"); t=${t#\'}; t=${t%\'}
            printf '%s\n' "printf '# %s\\n' '$t' >&2"
    }

| symptom | cause | where it shows |
|---|---|---|
| a variable before the command has no effect | the environment is discarded | `getenv` names the layer |
| a command prints shell instead of acting | no pin, or a pin not in the profile; the class default is `cat` | trace: `Interpreter resolved: cat` |
| `setenv` reports nothing and changes nothing | a batch class default set to `cat` | trace of `setenv`: its lines under `cat` |
| `parameter not set` after an update | defaults not refreshed | `environment init` |
| a new function is not found or not tested | `make metadata` not run | no `ANCHOR_STEM_` line in `vm-bake.sh` |
| a batch stops and names an exit above 128 | a line failed | `.tmp/batch-exits/<code - 128>` |
| a pin set inside a batch file seems ignored on its own line | it is effective from the next command | `# Set ... (effective next command)` |

## 13 Testing

**Which suite for what.**

- `vm-bake-architecture-test.sh`: the rules of chapters 3, 4, 6, 8, 10 and 11
  for every function, on a deliberately untidy database, with several
  argument variations each.
- `vm-bake-unit-test.sh`: one area per test: its plans (emissions), its
  messages and its records in a sandbox. Nothing touches vm-bhyve, zfs
  or the network.

**The shape of a unit test.**

    test_mux_plan() {
      test_header "multiplexer: the scalar mux on the template ..."
      test_setup
      image_chain
      run_vmbake template add freebsd-x freebsd-dev > /dev/null
      ...
      if run_vmbake image check pkgfiles x | grep -q "package file missing in $TEST_DIR/pkg: vscode-1.130.0.pkg"; then
        pass "check pkgfiles names a missing file"
      else
        fail "check pkgfiles: $(run_vmbake image check pkgfiles x)"
      fi
    }

The test reads plans such as the one of `___template_mux_tmux1`
(`include/template.sh`), pinned to `cat` by name:

    ___template_mux_tmux1() {
    	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" template check template $(sq "$1")"
    	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" template leaf record $(sq "$1") mux tmux"
    }

`test_setup` bootstraps a fresh database, `run_vmbake` calls the tool in
it, `pass` and `fail` count. A new test is registered with
`should_run_test test_<name>` in `main`.

**The rules.**

- Change the sandbox only through the API: a pin with `setintp`, a
  variable with `setenv`, a record with the command that owns it. Nothing
  writes into `.env/`, `.tmp/`, `template/`, `image/` or `guest/` by
  hand. By hand only what no API can produce: a database broken on
  purpose, a default taken away.
- Before calling an Act terminal that would touch the machine, pin it to
  `cat` through the API and check with `getintp` that it is; if it is not,
  fail and return.
- Read a plan by pinning the batch concerned to `cat` by its name, never
  the class.
- An expected count of lines is a number that every new step changes:
  check it for every template in the test, not only for the one you
  touched.
- The sandbox of a red test stays and its path is printed.

**Calling.**

    sh vm-bake-unit-test.sh --maxprocs 1 minimal false test_mux_plan
    sh vm-bake-architecture-test.sh --maxprocs 1 minimal false test_help_env_documented
    sh vm-bake-architecture-test.sh --maxprocs 1 minimal false test_terminal_function:session_script_x2

Profile and keep (`false`, or `true` to keep the databases) come first,
then the names. Without names the whole suite runs, in parallel. Read the
summary at the end, not the exit code alone; send the output to a file.

**Which change needs which test.**

| change | test |
|---|---|
| new or renamed function | `make metadata`; the architecture rules pick it up by its class |
| new command for the user | a unit test of its plan and of its error lines |
| new word of an enum | unit: the word, and an unknown word reaching the fallback |
| new arity of a family | unit: the short form's rewrite; `test_arity_family_delegates` |
| new Act terminal | unit: its emission under `cat`; `test_act_terminals_are_pinned`, `test_profile_template_bijection` |
| new step in a batch | every unit test that counts or orders the lines of that plan |
| new or removed variable | `test_help_env_documented`, `test_profile_template_bijection` |
| changed help block | `test_help_blocks_conform`, `test_help_graph_resolves`; `make manpage` |
| new record or dump line | unit: dump, restore into a fresh database, dump again, compare |

**Duration.** A single test takes seconds to a few minutes. The whole
architecture suite took 1 h 28 min and the unit suite 8 min in the last
full run: single tests while working, the full suites overnight.

## 14 Before the commit

1. `make metadata` if a function was added, renamed or removed.
2. `make check` (syntax of the script, the modules, the suites).
3. The unit tests of the area you touched.
4. The architecture rules of the kind you touched, for your functions:
   `test_terminal_function:<name>`, and the named rules of chapter 13's
   table.
5. `git diff`: no comments in bodies, no copied body, no new helper, no
   bare `# ...` emitted by an Act terminal. The note of an act is written
   with the engine's `emit_note` (`include/engine.sh`):

       emit_note() {
         local t
         t=$(sq "$*"); t=${t#\'}; t=${t%\'}
         printf '%s\n' "printf '%s\\n' '# $t' >&2"
       }
6. `make manpage` if a public help block or a variable changed.
7. Commit the generated tables and documents with the change.
8. The full suites overnight before a package goes onto a host.

## 15 Compiler and binary runner: understand and use

vm-bake has no compiler and no binary runner: there is no script that
turns a plan into a standalone program, and none is needed to use the
tool. What it has is the batch runner and the dump, and together they do
that job: a plan is a text file of command lines that can be read,
stored, and run later or elsewhere.

- **A plan is a file.** Every batch function prints one; pinned to `cat`
  by name you can keep it (`vm-bake <command> > plan.txt`), read it, and
  run it with `vm-bake batch plan.txt`. The runner (chapter 5) checks
  that every line begins with `"$VM_BAKE_CONTEXT_SCRIPT"`, resolves each
  line under its own pin, stops at the first failure and keeps the
  record of the run under `.tmp/`.
- **The dump is the plan of the whole database**, and `restore` is
  `batch` (`__dump0`, `__restore1`, `include/database.sh`):

      __dump0() {
      	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" dump all"
      }

      __restore1() {
      	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" batch $(sq "$1")"
      }

  Replayed into a fresh database of the same profile it rebuilds the
  records; a dump of the copy has the same lines:

      $ vm-bake dump > one.dump                  (database one)
      $ vm-bake restore /tmp/vmb-guide/one.dump  (database two)
      # Created template freebsd -> template-a5a1706a18ba (parent empty)
      # template freebsd: bake = chroot
      # template freebsd: package + git
      # Created template freebsd-15.1 -> template-2b5a48e12c73 (parent freebsd)

  A second replay changes nothing:

      # template freebsd already exists (idempotent add)
      # template freebsd: bake unchanged (chroot)
      # template freebsd: package + git
      # template freebsd-15.1 already exists (idempotent add)

  This is why every command that creates a record is idempotent and why
  the dump writes the longest form of each family.
- **`export <dump> <bundle>` and `import <dump> <bundle>`** move a
  database between machines: the dump, and beside it a bundle with the
  files of its collection, sealed against each other.
  `help export` and `help import` describe the checks.
- **For a developer:** a new kind of record needs its line in the dump,
  and a unit test that dumps, restores into a second database, dumps
  again and compares.

## 16 What is particular to vm-bake

- **Pins that execute.** The profile makes every command act when typed;
  reading first is the deliberate step (`setintp <name> cat`). A tool
  that only printed by default would hide a missing pin; here a missing
  pin shows at once as printed shell, and
  `test_act_terminals_are_pinned` catches it before.
- **An owner.** Acts pinned to `sh` run as `VM_BAKE_OWNER`; acts on zfs,
  md and vm-bhyve are pinned to `sudo sh`. A test never relies on what
  sudo would allow: it pins to `cat` first.
- **Chains of templates.** Most generators begin by walking the parent
  chain (at most 32 levels) and resolving a scalar or a list over it;
  `template/awk/template-table.awk` resolves the lists with their masks
  and origins. A new list family is a word in `TEMPLATE_FAMILIES` and its
  commands, a new scalar a word in `TEMPLATE_LEAVES`. The walk, as it
  stands in `___guest_log_show1` (`include/guest.sh`) and many others:

      IFS= read -r img 2>/dev/null < "$VM_BAKE_BASE/guest/$1/image" || img=""
      IFS= read -r t 2>/dev/null < "$VM_BAKE_BASE/image/$img/template" || t=empty
      cur=$t
      while test "$cur" != empty && test "$n" -lt 32; do
      	chain="$cur${chain:+ $chain}"
      	IFS= read -r p 2>/dev/null < "$VM_BAKE_BASE/template/$cur/parent" || p=empty
      	cur=$p; n=$((n + 1))
      done
- **Standalone.** The engine lives in `include/` of this repository and
  depends on no other tool at run time. (`test_engine_name_absent`)
- **The dump is the database.** `dump` prints the commands that rebuild
  every record, in an order that replays:

      $ vm-bake dump
      # vm-bake database dump
      ...
      "$VM_BAKE_CONTEXT_SCRIPT" template add 'freebsd' 'empty'
      "$VM_BAKE_CONTEXT_SCRIPT" template bake chroot 'freebsd'
      "$VM_BAKE_CONTEXT_SCRIPT" template mux screen 'freebsd'
      "$VM_BAKE_CONTEXT_SCRIPT" template package add 'freebsd' 'git'
      "$VM_BAKE_CONTEXT_SCRIPT" template package add 'freebsd' 'doas'
      "$VM_BAKE_CONTEXT_SCRIPT" template add 'freebsd-15.1' 'freebsd'
      "$VM_BAKE_CONTEXT_SCRIPT" template package mask 'freebsd-15.1' 'doas'

  It writes the longest form of every family, so a replay asks no
  defaults. A record a command can create must be a line the dump can
  write.
