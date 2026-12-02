# Walkthrough: the FreeBSD development guest

The first vertical cut through vm-bake: a chain of templates from the root
to `freebsd-dev`, the template that will bake the guest with VS Code and
Claude Code. Everything below is bookkeeping in the database; nothing
touches vm-bhyve or zfs yet; the image, the builder, the guest and the
rebuild follow below.

## The database

vm-bake keeps its records in `~/.vm-bake/<name>`, `~/.vm-bake/db` pointing
at the active one. The engine's bootstrap creates it; the root template
`empty` exists from that moment on without a record of its own.

    vm-bake bootstrap production minimal
    vm-bake template list

## The chain

A template inherits from its parent: scalars (base, bake, firmware,
resource, mux) from the nearest ancestor that sets them, lists (package, rc,
user, service, forbid, data, session, app) as the union of the chain minus the
masks. The words of an enum stand before the template (`bake chroot
<template>`, `firmware uefi <template>`, `base release <template> ...`),
the way the engine dispatches: a word it does not know falls to the error
line.

    vm-bake template add freebsd
    vm-bake template firmware uefi freebsd
    vm-bake template bake chroot freebsd
    vm-bake template add freebsd-15.1 freebsd
    vm-bake template base release freebsd-15.1 amd64 15.1-RELEASE
    vm-bake template add freebsd-16.0 freebsd
    vm-bake template base release freebsd-16.0 amd64 16.0-RELEASE
    vm-bake template add freebsd-stage freebsd
    vm-bake template base stage freebsd-stage amd64 daily-v1
    vm-bake template add freebsd-dev freebsd-15.1
    vm-bake template resource freebsd-dev 8 32G 64G
    vm-bake template topology freebsd-dev 1 8 1
    printf 'vscode\nclaude-code\n' | vm-bake template package add stdin freebsd-dev
    vm-bake template rc add freebsd-dev linux_enable YES
    vm-bake template rc add freebsd-dev sshd_enable YES
    vm-bake template user add freebsd-dev brj host
    vm-bake template service add freebsd-dev display x
    vm-bake template service add freebsd-dev audio pulse
    vm-bake template service add freebsd-dev clipboard take
    vm-bake template service add freebsd-dev clipboard give
    vm-bake template service add freebsd-dev net dev
    vm-bake template data add freebsd-dev home 64G proton
    vm-bake template forbid add net freebsd-dev 192.0.2.0/24
    vm-bake template forbid add usb freebsd-dev
    vm-bake template session add freebsd-dev ssh
    vm-bake template session add freebsd-dev x
    vm-bake template show freebsd-dev

The `topology` record is optional: without it a guest gets one socket of
<cpu> cores with one thread each. vm-bhyve passes only `-c <n>` otherwise,
and bhyve then invents two threads per core -- the guest's scheduler
believes in SMT that is not there (`1 package x 4 cache groups x 1 core x 2
hardware threads` in its dmesg). With the record the layout is yours; its
product has to be the cpu count of `resource`, and `guest conf write` checks
that when it writes the configuration.

`16.0-RELEASE` is allowed today: add stores, the bake checks whether the
repository exists.

## Changing a decision

Records are immutable: a differing scalar is refused, drop it first.

    vm-bake template base drop freebsd-16.0
    vm-bake template base release freebsd-16.0 amd64 16.0-RC1

An inherited list entry is not dropped in the child, it is masked there --
and `unmask` takes that back, so a mask is as reversible as everything else:

    vm-bake template package add freebsd emacs
    vm-bake template package show freebsd-dev
    vm-bake template package mask freebsd-dev emacs
    vm-bake template package show freebsd-dev
    vm-bake template package unmask freebsd-dev emacs
    vm-bake template package show freebsd-dev

Every list family has the same five verbs: `add`, `drop`, `mask`, `unmask`,
`show`. `drop` works on the template's own list, `mask` and `unmask` on
what the chain hands down; `template dump record <template>` shows both
lists as replay lines, which is also where you see the masks.

## Dump and restore

The dump is the replay: the commands above, parents before children. A
replay is idempotent, an existing template is never re-minted.

    vm-bake template dump all > templates.vmb
    vm-bake template restore templates.vmb

The whole database is `dump`: a header (generator, format, date, profile,
base), the environment the replay needs, every template, then the image
and guest records as witnesses -- what was baked from which template, with
which digest, which guest ran it at which address with which tags. A
replay of those lines places the records only; the images and clones stay
where they were made. On a host that has none, the records say what to
bake: `image drop` lets a witness go, `image make <template> <image>` bakes
it anew, `guest make` clones it.

    vm-bake dump > vm-bake.dump
    vm-bake restore vm-bake.dump

## Export and import

What the dump cannot carry travels in the bundle: the ssh host keys of the
database (the guests keep their identity, known_hosts stays right), the
package files of
every `pkgfile` list, the home seeds of every `home` list. `export` writes
the pair -- the dump to a path you commit, the bundle to a store of your
own -- and seals the dump with the bundle's sha256. Nothing is signed or
encrypted by vm-bake: the signed commit that carries the dump is the
signature, and the bundle holds private keys, so it stays private.

    vm-bake export ~/git/vm-bake-dump/illyria/production/dump.sh \
        ~/Infrastruktur/vm-bake-export/illyria/production/20261103.tar.gz

The bundle is built in the database under `export/`: `collection` lists
the files, `tree/` is their copy with the `MANIFEST` (sha256 per file,
symlinks by target), readable before it is packed. `import` checks the
pair end to end before a byte lands: the seal, the MANIFEST against the
unpacked tree under `~/.vm-bake/incoming/`, then every file against its
place here -- absent or identical passes, a file that differs is refused
by name and nothing is placed. Then the missing files land (keys in the
database, packages in VM_BAKE_PKG_DIR, seeds in your home) and the dump
replays. Bootstrap the database first; the dump's `# Profile:` header
names the profile.

    vm-bake bootstrap production minimal
    vm-bake import ~/git/vm-bake-dump/illyria/production/dump.sh \
        ~/Infrastruktur/vm-bake-export/illyria/production/20261103.tar.gz

## Inspect first

The engine shows shell before it runs it. The bookkeeping terminals of the
templates are pinned to `sh` so that add, drop and mask act directly; the
display terminals to `cat`. Any single act can be read instead of run:

    vm-bake setintp template_mint cat
    vm-bake template add probe
    vm-bake unsetenv VM_BAKE_INTERPRETER_template_mint

`vm-bake help template` lists the family, `vm-bake help template base
release` one command.

## The image

An image is the template baked onto a sparse UFS disk under
`VM_BAKE_IMAGE_DIR/<image>` (a ZFS dataset of its own), from the pkgbase
repository of the template's release, sealed by the snapshot `@image`.
The bake is five commands; `image make freebsd` is the chain over them.
An image is called `img:<name>:<version>`: three fields, `:` the one
separator, the name the template's unless you say otherwise, the version
yours (`v1`, `v2`, `v20261107`). `image make freebsd <template> <version>`
composes the name, `image make freebsd img:<template>:<version>` takes it
whole, `image make freebsd <template> <version> <image>` bakes under a name
of its own; all three meet in `image make freebsd from`. A name that is
taken stops at `image create`, and the next version is the answer:

    vm-bake image create freebsd-dev img:freebsd-dev:v1   # lock, record, dataset, disk, GPT, newfs, mount
    vm-bake image base   img:freebsd-dev:v1               # keys, pkg -r set-minimal + kernel + pkg, repos, loader, fstab
    vm-bake image burn   img:freebsd-dev:v1               # packages, rc.conf, users with the host key, sshd
    vm-bake image close  img:freebsd-dev:v1               # reports, umount, md detach, sha256
    vm-bake image seal   img:freebsd-dev:v1               # snapshot @image, readonly, lock dropped
    vm-bake image list

The acts that need root (zfs, md, gpart, newfs, mount, pkg -r, pw) are
pinned to `sudo sh`; sudo asks once per terminal within its timeout. Three
variables shape the bake: `VM_BAKE_IMAGE_DIR` (default `/data/vm/vm-bake/image`; vm-bake's datasets live under `VM_BAKE_DIR`, vm-bhyve's vm_dir is `VM_BAKE_VM_DIR`, where every vm-bake guest appears as a link),
`VM_BAKE_SSH_PORT` (default 2222, the port the host's pf passes into the
guest network) and `VM_BAKE_HOST_KEY` (the public key every user of the
image gets, one key per line as in authorized_keys; the guests know no password). Each step shows its plan under
`vm-bake setintp image_create cat` (the pin of that batch, never the class
batch: pinned to cat it silences setenv and unsetenv too), each act its shell
under `vm-bake setintp image_pkg_base cat`; `unsetintp` takes a pin back. A
bake that died with
the lock held is released with `vm-bake image lock drop`.

After an update of the checkout, `vm-bake bootstrap <name> minimal` again:
the re-run refreshes `.env/default` with the variables of the new version
(the pins of `image` among them) and leaves `.env/local` alone -- without
it a terminal that reads a new variable stops with `parameter not set`. `init` and
`environment init` are its inner lines, not commands to type.

## The builder

A host at securelevel 1 cannot install pkgbase with `pkg -r`: FreeBSD-runtime
carries files with the schg flag, and pkg refuses them at any securelevel
above -1, wherever the root is. So a release base is baked in the builder,
a FreeBSD guest at securelevel -1 that gets the image's disk as its second
disk and mounts it under the same path. The builder itself comes from the
official FreeBSD VM image (base kind `image`: fetched, verified against the
template's sha256, written, grown, relabelled), baked on the host:

    vm-bake template add freebsd-builder freebsd
    vm-bake template base image freebsd-builder amd64 15.1-RELEASE https://download.freebsd.org/releases/VM-IMAGES/15.1-RELEASE/amd64/Latest/FreeBSD-15.1-RELEASE-amd64-ufs.raw.xz a8e2c0f8331be615ef008c167069076833a417e968ff6b7d8e83b4ac762e9409
    vm-bake template resource freebsd-builder 2 4G 16G
    vm-bake template package add freebsd-builder doas
    vm-bake template rc add freebsd-builder sshd_enable YES
    vm-bake template user add freebsd-builder bake 1010
    vm-bake image make freebsd freebsd-builder v1
    vm-bake guest make img:freebsd-builder:v1 bake 172.16.100.250/24
    vm-bake image builder use
    vm-bake image make freebsd freebsd-dev v1              # Name: img:freebsd-dev:v1
    vm-bake image make freebsd freebsd-x v1 img:ides:v1    # oder ein eigener Name

A template that lists `doas` gives its users doas without a password; that
is how the builder's user escalates. `image builder use` sets
`VM_BAKE_BAKE_IN=builder` and pins the twenty-three content terminals to
`ssh ... doas sh`, one setintp line each; `image builder leave` takes them
back. The emissions are the same on both sides: the interpreter decides
where they run.
Run `image builder use` again after a pull that brings a new content
terminal: until then it sits on the profile's `sudo sh` and would act on
the host, where the image is not mounted. Every bake step checks the pins
first (`image check pins`) and stops with the strays named.

What pkg says during `image pkg install` -- every try under a header with
time, image and try number, then the progress and the error lines -- is
kept in `/var/log/vm-bake/pkg-install.log` where the install runs, the
builder or the host. For the builder the source is implied, no template
line needed:

    vm-bake guest log show bake pkg-install

A bake whose fetches break off gets `VM_BAKE_PKG_DEBUG_LEVEL` set to 1 for
the next run: pkg then writes its own account of each fetch into that log
(the URL, the options, a resume). The break-off line of the bake names the
place to read.

## The guest

A guest is a clone of the image's snapshot `@image` under
`VM_BAKE_GUEST_DIR/<guest>`, with a rendered vm-bhyve configuration (UEFI,
cpu and memory from the template, the topology, virtio disk and network
on the template's switch (`service net <switch>`, a `switch add` record; without a net line `VM_BAKE_GUEST_SWITCH`), the 9p share when the template has a view) and
a link where vm-bhyve looks for it. The host writes what the guest needs
before its first start, because no one is root inside: a FreeBSD guest
gets hostname, address and resolver into its rc.conf and its ssh host key
into /etc/ssh with the clone mounted; a Linux, OpenBSD or Alpine guest
gets the same as a seed CD its image reads at every boot.

    vm-bake guest make img:freebsd-dev:v1 dalmatia 172.16.100.101/24
    vm-bake guest start dalmatia
    vm-bake guest list
    vm-bake guest show dalmatia
    ssh -i <key> -p 2222 brj@dalmatia.local   # <key>: the private half of VM_BAKE_HOST_KEY
    vm-bake guest stop dalmatia

`guest make` is content with an ssh host key named after the guest and
makes it when it is missing (`hostkey list`), so the guest answers with
the same identity after every rebuild; the host's known_hosts learns it
once. `guest start` places the dowry, hangs the overlays of the view in,
writes the report of the records into the view and makes sure the guest's
repository clones are there; `guest stop` fetches the guest's commits
first, then shuts it down over ACPI and lets the overlays go. Starting and
stopping are vm-bhyve's (`vm start`, `vm stop`); vm-bake wraps them so
that the view and the repositories are handled on the way.

## Rebuilding

A new decision in the template is a new version of the image. The guest
moves to it; the old image goes when no guest is made from it; what the
guest has to keep is in its view, not on its disk:

    vm-bake template package add freebsd-dev tmux
    vm-bake image make freebsd freebsd-dev v2
    vm-bake guest stop dalmatia
    vm-bake guest drop dalmatia
    vm-bake guest make img:freebsd-dev:v2 dalmatia 172.16.100.101/24
    vm-bake guest start dalmatia
    vm-bake image prune
    vm-bake image list

`guest drop` refuses a running guest and a guest whose commits the host
has not fetched (`guest drop unfetched` gives them up); it keeps the view
and the ssh host key. `image prune` drops every sealed image no guest
names, notes an open one (a bake under way, or one that died with the
lock -- `image lock drop`, then `image drop` by name) and comments on
every image in use. A guest that differs from its template is a vm-bake
bug: it is fixed in the code, baked and made again, never patched by hand.

## The session

A session is a client script, printed by `session create`, kept wherever you
like. `ssh` opens a terminal in the guest, `console` the guest's serial
console through vm-bhyve (`sudo vm console`: the loader, the kernel and a
panic speak there and nowhere else; one reader at a time), `x` shows one
program of the guest in a Xephyr compartment on the host's display. Every
session follows the same rule, `ssh -> screen -> program`: the program runs
in the guest under a screen session named `<program>@<guest>`, the host only
looks at it, and a dropped connection, a closed window or the end of the
host's X session leave the program running where it is -- the script again
takes it back.

    vm-bake template add freebsd-x freebsd-dev
    vm-bake template service add freebsd-x display x
    vm-bake template package add freebsd-x xpra
    vm-bake template package add freebsd-x intellij
    vm-bake image make freebsd freebsd-x v1
    vm-bake guest make img:freebsd-x:v1 xenia 172.16.100.102/24
    vm-bake session create ssh xenia > ~/bin/xenia && chmod +x ~/bin/xenia
    vm-bake session create ssh screen xenia claude > ~/bin/claude@xenia && chmod +x ~/bin/claude@xenia
    vm-bake session create console xenia > ~/bin/console@xenia && chmod +x ~/bin/console@xenia
    vm-bake session create x xenia idea > ~/bin/xenia-idea && chmod +x ~/bin/xenia-idea

For `x` the guest runs its own X server: in the screen session `idea@xenia`
xpra starts an Xvfb and the program on it (`xpra start --daemon=no
--session-name=idea --start-child=idea --exit-with-children=yes`), and the
host attaches to that server over ssh (`xpra attach ssh://brj@xenia:2222/idea`,
the name resolved in the guest against the live servers) with the client
drawing into the compartment. The program never touches the host's X server,
not even by forwarding: sshd in the guest grants no X11Forwarding. The
service `display x` says the guest shows programs this way; the template
carries the package `xpra` (on FreeBSD it brings Xvfb and xauth; Debian takes
xpra from xpra.org's repository with `template source add`, Alpine from
community, both with `xvfb`); the host needs the packages `xpra` and
`xephyr`. The compartment takes `VM_BAKE_XEPHYR_SCREEN` and
`VM_BAKE_XEPHYR_DPI` (xpra's server reports the same dpi to the program);
its display number is the one Xephyr takes itself when the script runs
(`-displayfd`). Inside it `VM_BAKE_XEPHYR_WM` (ratpoison) gives every window the
whole compartment; the manager must start nothing of its own, since it shares
the display with xpra's client. A separate X server per compartment is the
isolation: a compartment shares no selection with the host's display. Text
crosses only when you say so, one transfer per call and each direction its
own script, which the template must allow (service clipboard take|give):

    vm-bake clipboard create take raetia thunderbird > ~/.wmx/commands/Guest/raetia/copy
    vm-bake clipboard create give raetia thunderbird > ~/.wmx/commands/Guest/raetia/paste

Mark with the mouse, run the script from the menu or a key, paste with the
middle button. The scripts need xclip on the host.

The compartment keeps the keymap of the host display: the script copies it
in with xkbcomp once Xephyr answers, so AltGr and the layout are the ones you
type on (Xephyr alone starts with a US map). Closing the compartment ends the
attach and nothing else; the program ending ends xpra (`--exit-with-children`)
and with it the screen, and the compartment closes. `screen -r idea@xenia`
in the guest shows xpra's log. The script logs into
`~/.vm-bake/db/.log/session/<guest>/<program>.log`, the window manager beside
it in `<program>.wm.log`; the traces of vm-bake itself lie under
`~/.vm-bake/db/.log/vm-bake/host/<date>/`.

## Applications

What a guest offers to the host can be written down once, at the template:
a name, the session protocol, and for a program the program line.

    vm-bake template app add freebsd console console
    vm-bake template app add freebsd-dev sh ssh
    vm-bake template app add program freebsd-dev claude xterm claude
    vm-bake template app add program freebsd-x idea x idea
    vm-bake template app show freebsd-x

Put a line on the first template of the chain that can carry it: `console`
on the root of a family, a shell where sshd and the user come in, a program
on the template that brings its package. Every template below inherits it,
so a guest offers exactly what its chain brings. A name is taken once over
the chain; a child that wants it differently masks the inherited line and
adds its own. Because the name says which line is meant, `drop`, `mask`
and `unmask` take the template and the name alone:

    vm-bake template app mask thunderbird claude
    vm-bake template app drop freebsd-dev claude

    vm-bake guest app list xenia
    vm-bake session create app xenia idea > ~/bin/idea@xenia && chmod +x ~/bin/idea@xenia

`guest app list` prints one line per application, origin first, then name,
protocol and program. `session create app` prints the script `session
create` prints for that line: `console` and `rdp` as they are, `ssh` and
`xterm` a shell or the program under the guest's multiplexer, `x` the
program in a compartment.

A program in a terminal can be given the directory it starts in. The
directory is an argument of the script, not a line of the template: one
application yields one script per repository, each with a session of its
own, and no guest is rebuilt to move from one to the next:

    vm-bake session create app dalmatia claude git/local/Infrastruktur > ~/bin/claude@dalmatia
    vm-bake session create app dalmatia claude git/local/vpn-switch > ~/bin/claude-vpn-switch@dalmatia

The sessions are `claude@dalmatia:Infrastruktur` and
`claude@dalmatia:vpn-switch`. The path is one below the user's home in the
guest, or an absolute one. Without a directory the command is itself with
`~`, the home; a directory the guest does not have is no error either, the
program starts in the home.

The multiplexer is what keeps a program alive in the guest when the window
or the ssh is gone. It is screen unless a template of the chain says tmux;
the nearest template that names one wins, and the template carries the
package:

    vm-bake template mux tmux openbsd
    vm-bake template mux screen freebsd
    vm-bake template mux drop freebsd

A tmux session is named like a screen session, with an underscore where the
name would carry a colon or a dot. vm-bake only prints; where the scripts are kept is yours. One
loop yields them all:

    for g in $(vm-bake guest list | sed -n 's/^#   //p' | awk '{ print $1 }'); do
        mkdir -p ~/apps/$g
        for a in $(vm-bake guest app list $g | sed -n 's/^#   //p' | awk '$1 != "(none)" { print $2 }'); do
            vm-bake session create app $g $a > ~/apps/$g/$a && chmod +x ~/apps/$g/$a
        done
    done

## Package files and ports

Two more lists of a template, both installed after its packages:

- `template pkgfile add <template> <file>`: a .pkg file you keep under
  `VM_BAKE_PKG_DIR` (default `/data/vm/vm-bake/distfiles/pkg`), of the host's ABI, for
  example the package another host fetched from the signed repository while
  the cluster has not rebuilt it yet. The bake checks it is there, stages
  it into the image (copied on the host, streamed over ssh into the
  builder) and installs it with `pkg add`; the dependencies come from the
  repositories.
- `template port add <template> <origin>`: a port built from source in the
  builder guest (`image port build`: the ports tree on
  `VM_BAKE_PORTS_BRANCH`, the missing dependencies from the repositories,
  `make package`), then installed into the image (`image port install`).
  Built packages stay in the builder under `/usr/ports/packages`. Ports
  build only in the builder; a bake on the host refuses them.

    scp /var/cache/pkg/vscode-1.130.0~*.pkg illyria:/data/vm/vm-bake/distfiles/pkg/vscode-1.130.0.pkg
    vm-bake template pkgfile add freebsd-x vscode-1.130.0.pkg
    vm-bake template port add freebsd-x editors/neovim

## Tags

Tags tell templates, images and guests apart and answer questions like
"which guest can run IntelliJ": a key and a text, the keys are yours.
`template tag` is a list family like the others, inherited down the chain
and masked where a child disagrees; `guest tag` holds what belongs to one
guest (owner, note). `template find` and `guest find` search by key and
pattern over the resolved tags, from the records, without starting anything:

    vm-bake template tag add freebsd-dev purpose 'development on FreeBSD with Claude Code'
    vm-bake template tag add freebsd-x can intellij
    vm-bake guest tag add caledonia owner JB
    vm-bake guest tag show caledonia
    vm-bake guest find can intellij

## Homes and host keys

What a guest sees of your home is a list of the template:
`template home add <template> <path> [<mode>]` names a path of your own
home (relative: `.themes/NsCDE`, `.config/gtk-3.0`) and how the guest sees
it, `ro` unless you say `rw`. A guest without a view gets each path copied
into the home of every user of the template at `guest make`, offline
through the clone's disk, owned by that user; a rebuilt guest gets the
files again.

An ssh host key is a resource of the database under a name of its own, not
a part of the guest: `hostkey create <name>` makes one, `hostkey add <name>
<path>` takes one in from a backup or another host, `hostkey list` names
them with their fingerprint and the guest that carries them. A guest takes
one with `guest hostkey use <guest> <hostkey>`, and no two guests ever
carry the same -- the binding is refused when another guest has it. That is
why the identity outlives the guest: `guest drop` removes the record and
the clone, the key stays, and the guest built again under that name answers
with the same fingerprint, so the host's known_hosts keeps its word.
The record holds the public half; the private half lies beside the
database, in `.secret/<database>/hostkey/<name>/key`, where no view of a
guest reaches it -- `template home add` refuses a path that holds that
tree or lies in it. A database from before the secret tree moves its keys
with `environment init` (`hostkey secret ensure`).
`guest make` is content with a key named after the guest and makes it when
it is missing; `guest hostkey drop <guest>` lets go of one, `hostkey drop
<name>` throws it out once no guest carries it.

    vm-bake template home add freebsd-x .themes/NsCDE
    vm-bake template home add freebsd-x .config/gtk-3.0 rw
    vm-bake template home show freebsd-x

    vm-bake hostkey create dalmatia
    vm-bake guest hostkey use dalmatia dalmatia
    vm-bake hostkey list

## The view: one home

There is one home, yours on the host. `guest view tree ensure` makes the
datasets that carry the views, once per host: beside the dataset that
carries your home, under its parent, with the path of `VM_BAKE_VIEW_DIR`
below the home as the dataset path, slash for slash -- `~/vm-bake/guest`
becomes `<parent>/vm-bake/guest`, the head carries the mount point and
everything below inherits it. A view is a dataset of its own, so it is not
in the snapshots of the home's dataset: a backup takes the parent
recursively. A template that says `service files view` then gives its
guests a view:
`guest make` makes the ZFS dataset `VM_BAKE_VIEW_DIR/<guest>` below that
one, which inherits the mount point, and writes the share into the guest's
configuration as `bhyve_options`; the image learns at `image burn` to load
`virtio_p9fs` and to mount the share `home` on the home of the user whose
uid is `host`. What the guest writes -- its dotfiles, the state of its
tools -- lies in the view, in your home, and is backed up with it; only
its clones lie on its disk, under `git/local` (see Repositories of a
guest). A new image replaces the guest, not its view: `guest drop` keeps
the view, `guest view drop` is the command that throws it away.

Of the rest of your home the guest sees what the template's home lines
allow: `guest start` hangs each one into the view as a nullfs overlay, `ro`
or `rw` as the line says, `guest stop` lets them go once the guest's bhyve
process is gone. The login does not hang on the mount: sshd reads the keys
from `/etc/ssh/authorized_keys/%u` as well, where `image user make` puts
them.

    vm-bake guest view tree ensure          # once per host, needs root
    vm-bake template service add freebsd-dev files view
    vm-bake template user add freebsd-dev brj host
    vm-bake template home add freebsd-dev .vm-bake/db
    vm-bake guest make img:freebsd-dev:v1 dalmatia 172.16.100.101/24
    vm-bake guest start dalmatia
    vm-bake guest view drop dalmatia        # the view and everything in it

## The printer

The host owns the printer and prints for its guests: its cupsd listens on
the gateway of each switch and allows the guests' network. A template that
says `service print cups` gives every image of its chain a cups
`client.conf` with `ServerName <gateway>:631` -- the gateway of the
template's switch (`service net <switch>`, else `VM_BAKE_GUEST_SWITCH`),
read from the switch record at generation time, so a program that prints
through libcups (GTK, Thunderbird, `lp`) sends its job to the host without
a printer of its own. The image carries the client: the package `cups` on
FreeBSD and OpenBSD, `cups-client` on Debian and Alpine. The burn writes
`/usr/local/etc/cups/client.conf` (`image print write`); the seed, the
site set and the overlay write `/etc/cups/client.conf` on their first boot.
Without the service nothing is written.

    vm-bake template service add freebsd-dev print cups
    vm-bake template package add freebsd-dev cups
    vm-bake setintp image_print_write cat
    vm-bake image print write img:freebsd-dev:v1   # what the burn writes
    vm-bake unsetintp image_print_write

## The dowry

An overlay shows a guest something of YOUR home and takes it back when the
guest stops. A dowry is the other case: an object the guest is to **own**.
`dowry add <dowry> <source>` copies it into the database under a name, and a
template hands it to the home of every guest it stands for -- where it lands
says the template, because that may differ from guest to guest:

    vm-bake dowry add claude-state /home/brj/vm-bake/guest/dalmatia/.claude
    vm-bake dowry list
    vm-bake template home copy idem freebsd-dev claude-state .claude
    vm-bake template home show freebsd-dev

`idem` places it only where the destination is missing -- the guest keeps
what it has made of it, which is what you want for anything it works in.
`overwrite` replaces the destination at every start, for things that are to
stay as they are. `guest start` places them before it hangs the overlays
in, so no overlay can hide a destination.

The rule is a line of the `home` family like any other, so it inherits:
`template home unlink idem <t> <dowry> <dest>` takes the template's own rule
back, `template home mask idem <child> <dowry> <dest>` keeps an inherited
one from reaching a child, and `unmask` lets it through again. The object
itself travels in the export bundle and the dump carries its record as a
witness (`dowry record restore`), so a dowry is reproducible on another host.

## What the guest knows about itself

`guest show <guest>` is everything the records say about one guest: its own
record (image, address, created, the name and fingerprint of the ssh host key it carries), the
template behind its image with the resolved chain and its resources, whether
it has a view and where, and every list family resolved over the chain with
its origin. That is the SOLL of the guest.

`guest report <guest>` writes exactly that text into the guest's own view, as
`.vm-bake/GUEST.txt`, beside the records it may read -- and `guest start` does it on every start, so
the file is never older than the running guest. From inside, the guest holds
its own findings against that file: the host key fingerprint it reports,
the modes of its overlays, the forbid lines it must not reach. A guest
without a view has nowhere to put the file and gets a comment instead.

    vm-bake guest show dalmatia
    vm-bake guest report dalmatia
    ssh -i <key> -p 2222 brj@dalmatia.local 'head -12 ~/.vm-bake/GUEST.txt'

## Repositories of a guest

A repository of the host is never hung writable into a view: git runs what
`.git/config` and the hooks say, so a guest that fell would own the host.
And a clone in the view cannot commit at all: git creates every object as
a read-only file opened for writing, which p9fs refuses. So the guest's
clones live on its own disk, and what the guest reads of the host's
repositories is a bare mirror it cannot change:

- `VM_BAKE_REPO_VIEWS` (`git/views`) is the mirrors' directory, the same
  path in your home and in the view; `guest make` and `guest start` make
  it when it is missing (guest repo tree ensure, before the check of the
  template's home paths -- the one home path the tool owns, no hand makes
  it). `guest repo add` makes the bare mirror `git/views/<name>` of your
  repository there (or refreshes it); the template's home line hangs the
  directory read-only into every view. `guest repo add` wants the guest
  running (guest check running): the guest is started first, the
  repositories added then:

      vm-bake template home add freebsd-dev git/views

- `VM_BAKE_REPO_LOCAL` (`git/local`) is the clones' directory under the
  guest's home -- the one place in the view that is the guest's disk: the
  image hangs `/var/git` there (`image view write`, a nullfs line in fstab
  after the p9fs line, `failok`), `guest view mount` makes the mount
  point. `guest repo add` clones the mirror into it over ssh, with your
  git identity as it holds in that repository of yours (global or the
  repository's own; a clone that is there already gets it set as well, so
  a second add or the next `guest start` repairs one made without); the
  guest commits there, unsigned, and pulls from the mirror as `origin`.

The repository is recorded for the guest (`guest/<guest>/repo`, replayed
by the dump): `guest start` ends with `guest repo apply`, which waits for
the guest's sshd and clones what the list names and the disk lacks. The
list outlives `guest drop`, as the ssh host key does: a guest made anew
under its name gets its clones back, and `guest repo truncate` is the act
that ends the list. `guest stop` begins with
`guest repo hold`: every recorded repository fetched over ssh into YOUR
repository, `refs/remotes/<guest>/*`, then the mark `fetched` written;
`guest drop` refuses without that mark (`guest drop unfetched` gives the
commits up). `guest repo fetch` is the same fetch on demand, and it ends
in a comment that names the `git log` and the `git merge --ff-only` for
the branch your repository has checked out -- the continuation to paste.
`guest repo pull` does both: the fetch, then `guest repo merge`, the
fast-forward of your checked-out branch onto the guest's, the commits
listed first; a branch that diverged stops with an error. git runs only
in your repository, never inside the guest's clone.

    vm-bake guest repo add dalmatia git/Infrastruktur
    vm-bake guest repo show dalmatia
    vm-bake guest repo fetch dalmatia git/Infrastruktur
    git -C ~/git/Infrastruktur log dalmatia/main
    git -C ~/git/Infrastruktur merge --ff-only dalmatia/main
    vm-bake guest repo pull dalmatia git/Infrastruktur     # fetch and fast-forward in one
    vm-bake guest repo add dalmatia git/Infrastruktur      # refreshes the mirror

## Further reading

- `TUTORIAL_QUICKSTART.md` -- install, the database, pins and traces.
- `TUTORIAL_FREEBSD.md`, `TUTORIAL_DEBIAN.md`, `TUTORIAL_OPENBSD.md`,
  `TUTORIAL_ALPINE.md` -- one tutorial per way of baking.
- `TUTORIAL_VIEW.md` -- one home: the view, the dowry, the repositories.
- `vm-bake help <command>` and the manual `vm-bake(8)` for every command.
