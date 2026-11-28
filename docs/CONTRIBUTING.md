# Working on vm-bake

vm-bake is a standalone tool: its engine (dispatch, interpreter pins, the
layered environment, the batch runner, bootstrap, the generated help) lives
in this repository under `include/`, forked from elvboot and renamed. The
first rule of the architecture test keeps it that way: the name of the
engine it was forked from does not occur in this code base. Nothing here
depends on another tool at run time.

The engine's doctrine applies: three function classes (`_` terminal emits
shell, `__` combinator emits one re-invocation, `___` batch emits a
sequence), no helpers, an enum is a word in the command path with one
function per word, records are immutable (drop, then add), every anchor
carries a help block (`#@help ... #@end`), and the architecture suite
enforces all of it.

After adding or renaming anchors:

    make metadata
    make check
    make test

`make metadata` rewrites the tables in `vm-bake.sh` and in both suites;
commit the result with the change. The unit suite bootstraps a sandbox
database per test under `$TMPDIR`; vm-bake execs its own script, so the
checkout must lie where exec is allowed. The home lines of its templates
point into a fixture directory `~/.vm-bake-unit-test.<pid>` the suite
makes and removes on exit, because the generators read the invoking
user's real home: the suite assumes nothing about the dotfiles there, and
where no ZFS dataset below a parent carries the home (a guest's p9fs
home, say) it asserts the refusal of `guest view tree ensure` instead
of its plan.

A development install is a wrapper that execs this checkout:

    make PREFIX=$HOME install        -> ~/bin/vm-bake

The suites change the sandbox database only through the API: a pin with
`setintp`/`unsetintp`, a variable with `setenv`/`unsetenv`, a record with the
command that owns it (`image record place`, `template home add`, `guest
hostkey drop`). Nothing in a test writes into `.env/`, `template/`, `image/`,
`guest/` or `.tmp/` by hand; a plan is read by pinning the batch concerned
to `cat` (`setintp <stem> cat`), not by editing its interpreter file. The one
exception is what no API can produce: a database broken on purpose, a
default taken away, a record of an older layout.
