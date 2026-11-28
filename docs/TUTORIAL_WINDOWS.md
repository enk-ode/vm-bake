# Tutorial: the unattend way -- a Windows image from the install ISO

One topic: baking a Windows 11 image unattended, with nothing but what
Windows brings along. Windows Setup looks at the root of every medium for
an `autounattend.xml`, an answer file that drives the three passes of the
installation: windowsPE (language, disk layout, the edition), specialize
(computer name, the network) and oobeSystem (the account that logs on
first and what its first logon runs). vm-bake renders that answer file
from the template, puts it together with a PowerShell script `setup.ps1`
on a copy of the install ISO, boots the throwaway guest from that copy,
and the first logon of a setup account runs the script: OpenSSH server,
users, environment, files, packages by winget, daemons as scheduled
tasks, and a report line on COM1 that the host reads before it seals the
disk. No agent, no third-party tool in the guest.

This is the newest of the five ways. Its first bake on real hardware is
the test of three assumptions: that bhyve's UEFI boots the repacked medium
without the `Press any key` of the stock ISO, that Setup finds the answer
file on a UDF medium made by mkisofs, and that the generic key picks the
edition of a stock ISO without asking.

Prerequisites: `TUTORIAL_QUICKSTART.md`; `VM_BAKE_CONSOLE` set to
vm-bhyve's console kind; on the host `pkg install cdrtools` (mkisofs, for
the medium) and `pkg install freerdp3` (xfreerdp3, for the rdp session);
the install ISO of Windows 11 on the host, by path and sha256 --
Microsoft hands it out at
<https://www.microsoft.com/software-download/windows11> without a key. A
Windows guest drives bhyve's devices with its in-box drivers: an AHCI
disk, an e1000 adapter, a USB tablet and the frame buffer; no virtio, so
the guest is slower on disk and net than a FreeBSD guest, and needs no
driver medium.

## The chain

The base is the install ISO by path and sha256; the bake is `unattend`:

    vm-bake template add windows
    vm-bake template bake unattend windows
    vm-bake template add win11-24h2 windows
    vm-bake template base iso win11-24h2 amd64 /data/iso/Win11_24H2_English_x64.iso <sha256>
    vm-bake template add win11-office win11-24h2
    vm-bake template resource win11-office 4 8G 60G
    vm-bake template package add win11-office Mozilla.Thunderbird
    vm-bake template package add win11-office Git.Git
    vm-bake template env add win11-office EDITOR notepad
    vm-bake template user add win11-office brj host
    vm-bake template tag add win11-office os windows
    vm-bake template session add win11-office rdp
    vm-bake template show win11-office

Windows wants its resources: 4 cpus, 8G and a disk of 60G are the floor
for Setup and a desktop that answers. Packages are winget ids (`winget
search thunderbird` on any Windows shows them); the first logon makes
winget ready the way Microsoft documents for a fresh system and installs
each id for the machine (the setup account is retired, a per-user install
would go with it), then without the scope when a package knows none; each
is checked with `winget list`, a missing one ends the bake. The tag `os
windows` tells `guest log` which logs a Windows guest has (see below).
The user line's uid means nothing on Windows and is not read.

A `daemon` line (`template daemon add <template> <name> <user>
'<program>'`) becomes a scheduled task `vmbake-<name>` at startup, as
SYSTEM for the user root and else as the named user with the password
setup.ps1 made for it. The program line is written with forward slashes
(the validator admits no backslash and no quote): the part up to the
first `.exe` is the executable, quoted for cmd with its slashes turned,
the rest its arguments -- `C:/Program Files/Proton/bridge.exe
--noninteractive` works. The program runs through
`C:\ProgramData\vmbake\daemon-<name>.cmd`, which appends its output to
`C:\ProgramData\vmbake\log\<name>.log`.

The scalars of the answer file are environment lines of the template
family and have defaults: `VM_BAKE_WINDOWS_EDITION` (`Windows 11 Pro`),
`VM_BAKE_WINDOWS_KEY` (the generic Pro key, which picks the edition and
activates nothing), `VM_BAKE_WINDOWS_LANGUAGE` (`en-US`),
`VM_BAKE_WINDOWS_LOCALE` (`de-DE`), `VM_BAKE_WINDOWS_KEYBOARD`
(`0407:00000407`, German) and `VM_BAKE_WINDOWS_TIMEZONE` (`W. Europe
Standard Time`). Another edition or language: `vm-bake environment set`.

## What the template becomes

`image unattend write` renders the answer file and setup.ps1 aspect by
aspect into `unattend.d/`. Readable under `cat`:

    vm-bake image record write win11-office img:win11-office:v1
    vm-bake setintp image_unattend_answer_write cat
    vm-bake image unattend answer write img:win11-office:v1
    vm-bake unsetintp image_unattend_answer_write
    vm-bake image drop img:win11-office:v1

- `autounattend.xml`: the windowsPE pass sets language, keyboard and
  locale, the LabConfig keys that skip the checks for TPM, Secure Boot,
  memory, cpu and disk (bhyve offers no TPM), wipes disk 0 and lays it out
  GPT (EFI 300M, MSR, Windows on the rest), picks the edition from
  install.wim with the key and accepts the EULA. The specialize pass
  names the computer `VM_BAKE_FIRSTBOOT`, sets the timezone and the one
  adapter (by the MAC of `VM_BAKE_FIRSTBOOT_ADDRESS`) static on that
  address with the gateway of the template's switch (its record) as route and nameserver, and
  bypasses the OOBE network requirement. The oobeSystem pass hides every
  OOBE page, logs the setup account `vmbake` on once and runs setup.ps1
  from whichever drive letter the medium has.
- `vmbake/setup.ps1`, written in ten parts: the head (a transcript to
  `C:\ProgramData\vmbake\log\setup.log`, the `Report` function that
  writes on COM1, the clock told to run UTC the way bhyve hands it), ssh
  (the capability OpenSSH.Server, sshd on `VM_BAKE_SSH_PORT` with keys
  only, the host key installed by the seed, `administrators_authorized_keys`
  from the keys of the template's users, PowerShell as the shell, the
  firewall opened, sshd's own log under `C:\ProgramData\ssh\logs`), the
  users (each with `net user`, a random password of twenty letters and
  digits kept in `C:\ProgramData\vmbake\password-<user>`, in
  Administrators, the password never expiring), env (machine variables),
  file (each dowry copied from the medium to its path on C, `/a/b` written
  as `C:\a\b`), package (winget as above), daemon (the tasks), the tail
  (the task `vmbake-seed` at startup as SYSTEM, the automatic logon of the
  setup account switched off and the account disabled, remote desktop
  allowed, the report line `# vm-bake firstboot: packages complete` or
  `missing <names>`, power off) and seed.ps1.
- `vmbake/seed.ps1`: runs at every start as SYSTEM, removes the setup
  account with its profile, looks on every CD drive for a `seed.ini`,
  takes hostname, domain, address, prefix, gateway, dns and the ssh host
  key, sets the adapter and restarts sshd, and renames the computer with a
  restart when the name differs. Its log is
  `C:\ProgramData\vmbake\log\seed.log`.

The template's `file` lines go into `unattend.d/vmbake/files<path>`
(`image unattend files place`); setup.ps1 copies each to its path. `image
unattend pack` (root) attaches the stock ISO read-only, mounts its UDF
side (install.wim exceeds 4G, the ISO 9660 side cannot hold it) and
writes `install.iso` anew with mkisofs: UDF and Joliet, one El Torito
entry, `efisys_noprompt.bin` as the EFI boot image, so the firmware boots
Setup without the `Press any key` that the stock medium wants typed within
seconds, and `autounattend.xml` with the `vmbake` directory grafted at
the root.

## The bake

    vm-bake image make windows win11-office v1

`image create unattend` makes the record and an empty disk; `image
install unattend` renders and packs the medium, configures the throwaway
guest (UEFI, the disk as ahci-hd, e1000, the tablet, the frame buffer on
VNC 127.0.0.1 and `utctime`), runs it from the medium with `vm install`
and waits in three steps: `image firstboot restart` watches bhyve's pid
until Setup's first reboot (an hour at most), powers the guest off and
starts it from the disk -- vm-bhyve keeps the medium first in the boot
order and a medium that asks no key would run Setup once more --, `image
firstboot report` reads the report line of setup.ps1 on the console (the
installation goes on through its own reboots, which vm-bhyve's loop
carries), `image firstboot gone` waits out the power-off. `image close
iso` takes the digest, `image seal` the snapshot.

Watching: the frame buffer of the throwaway guest is on VNC; `vm list`
shows the guest, `vm info` its port, and a VNC viewer on the host shows
Setup. A bake takes the better part of an hour even on fast disks; the
first logon's winget run adds as many minutes as the packages weigh.

The root acts are pinned to `sudo sh` as in the OpenBSD way: `image
unattend pack` and `image firstboot restart`. One sudo over the whole
batch pins `image_install_unattend` the way `vm-bake help image install`
describes, with the ten acts of `image unattend write`,
`image_unattend_files_place`, `image_firstboot_conf_windows` and
`image_firstboot_conf_drop` on `sudo -u <user> sh`.

## The guest

A Windows guest reads its own seed CD (`guest seed write unattend`):
`seed.ini` with hostname, domain, address, prefix, gateway and dns, and
the ssh host key the guest carries as `hostkey.key` and `hostkey.pub`.
The guest's name is its computer name: at most 15 characters, a longer
name is an error at `guest make`. `guest conf windows write` hangs the
seed on the guest as disk1 and gives it the devices of the bake.

    vm-bake guest make img:win11-office:v1 raetia 172.16.100.108/24
    vm-bake guest start raetia
    ssh -i <key> -p 2222 brj@raetia.local   # <key>: the private half of VM_BAKE_HOST_KEY
    ssh -i <key> -p 2222 brj@raetia.local Get-Content C:/ProgramData/vmbake/password-brj
    vm-bake session create rdp raetia > ~/bin/raetia-desktop && chmod +x ~/bin/raetia-desktop
    ~/bin/raetia-desktop

The shell over ssh is PowerShell. The password setup.ps1 made is for the
first remote desktop logon; `net user brj *` over ssh changes it (a task
of that user needs registering again). The session of protocol `rdp` runs
`VM_BAKE_RDP_CLIENT` (`xfreerdp3`) against the guest's name as the
invoking user, with the certificate taken on first use, dynamic
resolution and the clipboard; further arguments pass on.

`guest log list` and `guest log show` know a Windows guest by the tag `os
windows`: sshd's log, setup.log and seed.log, the System event log
(`Get-WinEvent`) and `C:\ProgramData\vmbake\log\<name>.log` of every
daemon line; `guest log show` runs one ssh with PowerShell, `Get-Content
-Tail` per file. The host's vm-bhyve.log is shown as for every guest.
