#
# SPDX-License-Identifier: BSD-2-Clause
#
# Copyright (c) 2026 Dr. Johannes Brügmann
# windows.sh - the unattend way of vm-bake: a Windows image installed by
# Windows Setup in a throwaway guest. The template's base is the install
# ISO; 'image unattend pack' writes it anew as install.iso (mkisofs, UDF and
# Joliet) with the EFI boot image that does not ask for a key, with
# autounattend.xml and the scripts of the bake at its root. Setup partitions
# the disk and reboots; 'image firstboot restart' powers the guest off
# before the medium boots again (vm-bhyve keeps it first in the boot order)
# and starts it from its disk. The first logon runs setup.ps1 -- OpenSSH
# server, remote desktop, the users, the packages by winget, the daemons as
# tasks -- and reports over COM1, which 'image firstboot report' reads like
# any first boot. A guest of the image reads a seed CD at every start
# (seed.ps1: name, address, ssh host key), as an OpenBSD guest does. Windows
# brings its own means: in-box drivers only (ahci-hd, e1000, xhci), no
# agent, no package but what winget installs.

#@help __image_make_windows1
# @internal arity-1 sibling of 'image make windows' (image make windows <image>  -- the full name img:<template>:<version>): rewrite to 'image make windows from <template> <version> <image>'
#@end
__image_make_windows1() {
	local t="${1#img:}"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" image make windows from $(sq "${t%%:*}") $(sq "${1##*:}") $(sq "$1")"
}

#@help __image_make_windows2
# @command image make windows <template> <version>
# @summary Bake a Windows image from the template under the version: the image is img:<template>:<version>, handed to 'image make windows from' -- the same three spellings as 'image make debian' (the full name alone, or a name of its own as third word)
# @group   image
# @param   version  the version field of the image name, a word of [A-Za-z0-9_.+-]
# @example vm-bake image make windows win11-office v1
# @see     image make windows from
# @see     image make openbsd
# @see     image make debian
# @see     image list
#@end
__image_make_windows2() {
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" image make windows from $(sq "$1") $(sq "$2") $(sq "img:$1:$2")"
}

#@help __image_make_windows3
# @internal arity-3 sibling of 'image make windows' (image make windows <template> <version> <image>  -- a name of its own): rewrite to 'image make windows from <template> <version> <image>'
#@end
__image_make_windows3() {
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" image make windows from $(sq "$1") $(sq "$2") $(sq "$3")"
}

#@help ___image_make_windows_from3
# @command image make windows from <template> <version> <image>
# @summary The bake behind the three spellings of 'image make windows': the template exists, the image name is img:<name>:<version> and free; then 'image create unattend' (an empty disk0.img of the resource's size), 'image install unattend' (the medium written anew with the answer file and the scripts of the template, one run of the throwaway guest VM_BAKE_FIRSTBOOT from it, the restart from the disk at the installer's reboot, the first logon's report over COM1), 'image close iso' (the digest) and 'image seal' -- no builder, no chroot, nothing typed: Windows Setup takes every answer from autounattend.xml
# @group   image
# @internal
# @see     image make windows
# @see     image create unattend
# @see     image install unattend
#@end
___image_make_windows_from3() {
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" note $(sq "image make windows: template $1, version $2 -> image $3 (create unattend, install unattend, close iso, seal)")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" template check template $(sq "$1")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" image name valid $(sq "$3")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" image check absent $(sq "$3")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" image create unattend $(sq "$1") $(sq "$3")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" image install unattend $(sq "$3")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" image close iso $(sq "$3")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" image seal $(sq "$3")"
}

#@help __image_check_unattend1
# @command image check unattend <template>
# @summary The template's resolved base is of kind iso and readable (the Windows install ISO as Microsoft ships it), its resolved bake is unattend, and mkisofs is on the host ('image unattend pack' writes the medium anew with UDF and Joliet, which Windows Setup wants and makefs cannot write: sysutils/cdrtools) -- all read at generation time: a comment line, else an error line
# @group   image
# @internal
# @see     image create unattend
# @see     image unattend pack
# @see     template base iso
# @see     template bake unattend
#@end
__image_check_unattend1() {
	local cur="$1" chain="" p="" n=0 a="" base="" bake="" kind="" path="" tool=""
	while test "$cur" != empty && test "$n" -lt 32; do
		chain="$cur${chain:+ $chain}"
		IFS= read -r p 2>/dev/null < "$VM_BAKE_BASE/template/$cur/parent" || p=empty
		cur=$p; n=$((n + 1))
	done
	for a in $chain; do test -f "$VM_BAKE_BASE/template/$a/base" && IFS= read -r base < "$VM_BAKE_BASE/template/$a/base"; done
	for a in $chain; do test -f "$VM_BAKE_BASE/template/$a/bake" && IFS= read -r bake < "$VM_BAKE_BASE/template/$a/bake"; done
	kind=${base%% *}; path=$(printf '%s' "$base" | awk '{ print $3 }')
	tool=$(command -v mkisofs 2>/dev/null || true)
	if test "$kind" = iso && test "$bake" = unattend && test -n "$path" && test -r "$path" && test -n "$tool"; then
		printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" comment $(sq "image: $1 installs from $path by autounattend.xml, the medium written by $tool")"
	else
		printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" error $(sq "image create unattend: template $1 needs a readable base of kind iso (has ${base:-none}), the bake unattend (has ${bake:-none}) and mkisofs on the host (has ${tool:-none}; pkg install cdrtools): template base iso, template bake unattend")"
	fi
}

#@help ___image_create_unattend2
# @command image create unattend <template> <image>
# @summary Step 1 of the Windows bake, the disk: the template exists with a resource, its base is the install ISO and its bake unattend, mkisofs is on the host, the image name is free; then the bake lock, the record, the dataset and an empty disk0.img of the resource's disk size (image disk create) -- Windows Setup partitions and fills it
# @group   image
# @internal
# @see     image make windows
# @see     image install unattend
# @env     VM_BAKE_IMAGE_DIR  where the image's dataset is created
#@end
___image_create_unattend2() {
	local cur="$1" chain="" p="" n=0 a="" size=""
	while test "$cur" != empty && test "$n" -lt 32; do
		chain="$cur${chain:+ $chain}"
		IFS= read -r p 2>/dev/null < "$VM_BAKE_BASE/template/$cur/parent" || p=empty
		cur=$p; n=$((n + 1))
	done
	for a in $chain; do test -f "$VM_BAKE_BASE/template/$a/resource" && IFS= read -r size < "$VM_BAKE_BASE/template/$a/resource"; done
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" template check template $(sq "$1")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" image check resource $(sq "$1")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" image check unattend $(sq "$1")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" image name valid $(sq "$2")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" image check absent $(sq "$2")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" image lock take $(sq "$2")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" image record write $(sq "$1") $(sq "$2")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" image tree ensure"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" image dataset create $(sq "$2")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" image disk create $(sq "$2") $(sq "${size##* }")"
}

#@help ___image_install_unattend1
# @command image install unattend <image>
# @summary Step 2 of the Windows bake, the installation: the image has a record; then the answer file and the scripts rendered from the template (image unattend write) with the files of the template's file lines (image unattend files place), the medium written anew as install.iso (image unattend pack), the throwaway guest VM_BAKE_FIRSTBOOT configured with the image's disk (image firstboot conf), linked where vm-bhyve looks, run from the medium (guest install: it rides along for this one run), powered off at the installer's first reboot and started again from its disk (image firstboot restart), the first logon's report awaited on the console (image firstboot report: setup.ps1 writes on COM1), the power-off waited out (image firstboot gone), its link and configuration removed again. The root acts are pinned 'sudo sh'; one sudo for the whole batch pins image_install_unattend to 'sudo -E sh -c "$VM_BAKE_BATCH_COMBINATOR_INTERPRETER"' and the acts that write the image's files (the eleven acts of image unattend write, image_unattend_files_place, image_firstboot_conf_windows, image_firstboot_conf_drop) to 'sudo -u <user> sh', as 'image install' describes
# @group   image
# @example vm-bake image install unattend img:win11-office:v1
# @see     image make windows
# @see     image unattend write
# @see     image unattend files place
# @see     image unattend pack
# @see     image firstboot restart
# @see     image firstboot report
# @see     image install
# @see     guest install
# @env     VM_BAKE_FIRSTBOOT  the throwaway guest's name
# @env     VM_BAKE_IMAGE_DIR  the image's directory, where install.iso lies
# @env     VM_BAKE_TEMPLATE_DIR  the awk program template/awk/template-table.awk
#@end
___image_install_unattend1() {
	local t="" cur="" chain="" p="" n=0 srcs=""
	IFS= read -r t 2>/dev/null < "$VM_BAKE_BASE/image/$1/template" || t=empty
	cur=$t
	while test "$cur" != empty && test "$n" -lt 32; do
		chain="$cur${chain:+ $chain}"
		IFS= read -r p 2>/dev/null < "$VM_BAKE_BASE/template/$cur/parent" || p=empty
		cur=$p; n=$((n + 1))
	done
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" image check record $(sq "$1")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" image check daemons $(sq "$1")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" image unattend write $(sq "$1")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" image unattend files place $(sq "$1")"
	srcs=$(awk -v base="$VM_BAKE_BASE" -v family=source -v chain="empty${chain:+ $chain}" -v plain=1 -f "$VM_BAKE_TEMPLATE_DIR/awk/template-table.awk")
	test -z "$srcs" || printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" note $(sq "image $1: source lines are apt sources, a Windows image takes its packages from winget: $(printf '%s' "$srcs" | awk '{ print $1 }' | tr '\n' ' ')")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" image unattend pack $(sq "$1")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" image switch ensure $(sq "$1")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" image firstboot conf $(sq "$1")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" guest link write $(sq "$VM_BAKE_FIRSTBOOT")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" guest install $(sq "$VM_BAKE_FIRSTBOOT") $(sq "$VM_BAKE_IMAGE_DIR/$1/install.iso")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" image firstboot restart"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" image firstboot report"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" image firstboot gone"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" guest link drop $(sq "$VM_BAKE_FIRSTBOOT")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" image firstboot conf drop"
}

#@help ___image_unattend_write1
# @command image unattend write <image>
# @summary The answer file and the scripts of the Windows bake under VM_BAKE_IMAGE_DIR/<image>/unattend.d, written aspect by aspect: 'image unattend answer write' (autounattend.xml), then setup.ps1 -- 'image unattend head write' (the report over COM1, the clock, remote desktop), 'image unattend ssh write' (the OpenSSH server), 'image unattend user write' (the template's users), 'image unattend env write', 'image unattend file write', 'image unattend package write' (winget), 'image unattend daemon write' (tasks at startup), 'image unattend tail write' (the seed task, the setup account retired, the report line, power off) -- and 'image unattend seed write' (seed.ps1, what a guest reads at every start). Every writer reads the template at generation time and appends to the one script, so the acts run in this order
# @group   image
# @internal
# @see     image install unattend
# @see     image unattend answer write
# @see     image unattend head write
# @see     image unattend ssh write
# @see     image unattend user write
# @see     image unattend env write
# @see     image unattend file write
# @see     image unattend package write
# @see     image unattend daemon write
# @see     image unattend tail write
# @see     image unattend seed write
#@end
___image_unattend_write1() {
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" image unattend answer write $(sq "$1")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" image unattend head write $(sq "$1")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" image unattend ssh write $(sq "$1")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" image unattend user write $(sq "$1")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" image unattend env write $(sq "$1")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" image unattend file write $(sq "$1")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" image unattend package write $(sq "$1")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" image unattend daemon write $(sq "$1")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" image unattend tail write $(sq "$1")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" image unattend seed write $(sq "$1")"
}

#@help _image_unattend_answer_write1
# @command image unattend answer write <image>
# @summary Act terminal: autounattend.xml, VM_BAKE_IMAGE_DIR/<image>/unattend.d/autounattend.xml -- the windowsPE pass: Setup's language VM_BAKE_WINDOWS_LANGUAGE, keyboard VM_BAKE_WINDOWS_KEYBOARD and locale VM_BAKE_WINDOWS_LOCALE, the LabConfig keys that skip the checks for TPM, Secure Boot, memory, cpu and disk (bhyve offers no TPM), disk 0 wiped and laid out GPT (EFI 300M, MSR, Windows on the rest), the edition VM_BAKE_WINDOWS_EDITION picked from install.wim with the key VM_BAKE_WINDOWS_KEY (a generic key picks the edition and activates nothing), the EULA accepted; the specialize pass: the computer name VM_BAKE_FIRSTBOOT, the timezone VM_BAKE_WINDOWS_TIMEZONE, the one adapter (by the MAC of VM_BAKE_FIRSTBOOT_ADDRESS) static on that address with the gateway of the template's switch (its record) as route and nameserver and VM_BAKE_GUEST_DOMAIN as its suffix, the OOBE network requirement bypassed; the oobeSystem pass: every OOBE page hidden, the setup account vmbake (Administrators, the password vmbake-setup, disabled by setup.ps1 and removed by seed.ps1) logged on once, its first logon running setup.ps1 from whichever drive letter the medium has (D to H tried)
# @group   image
# @internal
# @see     image unattend write
# @see     image unattend head write
# @env     VM_BAKE_IMAGE_DIR  the image's directory
# @env     VM_BAKE_WINDOWS_EDITION  the image name inside install.wim
# @env     VM_BAKE_WINDOWS_KEY  the product key that picks that edition
# @env     VM_BAKE_WINDOWS_LANGUAGE  the language of Setup and the desktop (the medium's)
# @env     VM_BAKE_WINDOWS_LOCALE  system and user locale
# @env     VM_BAKE_WINDOWS_KEYBOARD  the input locale
# @env     VM_BAKE_WINDOWS_TIMEZONE  the Windows timezone name
# @env     VM_BAKE_FIRSTBOOT  the throwaway guest's name, the computer name of the bake
# @env     VM_BAKE_FIRSTBOOT_ADDRESS  the bake's address, with prefix length
# @env     VM_BAKE_GUEST_SWITCH  the switch of a template without a net line (the bake's gateway is its record's)
# @env     VM_BAKE_GUEST_DOMAIN  its DNS suffix
# @env     VM_BAKE_TEMPLATE_DIR  the awk program template/awk/template-table.awk
#@end
_image_unattend_answer_write1() {
	local dir="$VM_BAKE_IMAGE_DIR/$1" c='processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS"' mac="" k="" n=0 t="" cur="" chain="" p="" n=0 sw="" gw=""
	IFS= read -r t 2>/dev/null < "$VM_BAKE_BASE/image/$1/template" || t=empty
	cur=$t
	while test "$cur" != empty && test "$n" -lt 32; do
		chain="$cur${chain:+ $chain}"
		IFS= read -r p 2>/dev/null < "$VM_BAKE_BASE/template/$cur/parent" || p=empty
		cur=$p; n=$((n + 1))
	done
	sw=$(awk -v base="$VM_BAKE_BASE" -v family=service -v chain="empty${chain:+ $chain}" -v plain=1 -f "$VM_BAKE_TEMPLATE_DIR/awk/template-table.awk" | awk '$1 == "net" { s = $2 } END { print s }'); sw=${sw:-$VM_BAKE_GUEST_SWITCH}
	IFS= read -r gw 2>/dev/null < "$VM_BAKE_BASE/switch/$sw/gateway" || { generate_error "image unattend answer write: the switch $sw of the template $t has no record (switch add $sw <bridge> <gateway/prefix>, or switch list)"; return 0; }; gw=${gw%/*}
	mac=$(printf '%s' "${VM_BAKE_FIRSTBOOT_ADDRESS%/*}" | awk -F. '{ printf "58-9C-FC-%02X-%02X-%02X", $2, $3, $4 }')
	printf '%s\n' "install -d -m 700 '$dir/unattend.d/vmbake' || exit 1"
	printf '%s\n' "cat > '$dir/unattend.d/autounattend.xml' <<'EOF_XML'"
	printf '%s\n' '<?xml version="1.0" encoding="utf-8"?>' '<unattend xmlns="urn:schemas-microsoft-com:unattend" xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State">' '  <settings pass="windowsPE">'
	printf '%s\n' "    <component name=\"Microsoft-Windows-International-Core-WinPE\" $c><SetupUILanguage><UILanguage>$VM_BAKE_WINDOWS_LANGUAGE</UILanguage></SetupUILanguage><InputLocale>$VM_BAKE_WINDOWS_KEYBOARD</InputLocale><SystemLocale>$VM_BAKE_WINDOWS_LOCALE</SystemLocale><UILanguage>$VM_BAKE_WINDOWS_LANGUAGE</UILanguage><UserLocale>$VM_BAKE_WINDOWS_LOCALE</UserLocale></component>"
	printf '%s\n' "    <component name=\"Microsoft-Windows-Setup\" $c>" '      <RunSynchronous>'
	for k in BypassTPMCheck BypassSecureBootCheck BypassRAMCheck BypassCPUCheck BypassStorageCheck; do n=$((n + 1)); printf '%s\n' "        <RunSynchronousCommand wcm:action=\"add\"><Order>$n</Order><Path>reg add HKLM\\SYSTEM\\Setup\\LabConfig /v $k /t REG_DWORD /d 1 /f</Path></RunSynchronousCommand>"; done
	printf '%s\n' '      </RunSynchronous>' '      <DiskConfiguration><WillShowUI>OnError</WillShowUI><Disk wcm:action="add"><DiskID>0</DiskID><WillWipeDisk>true</WillWipeDisk>' '        <CreatePartitions><CreatePartition wcm:action="add"><Order>1</Order><Type>EFI</Type><Size>300</Size></CreatePartition><CreatePartition wcm:action="add"><Order>2</Order><Type>MSR</Type><Size>16</Size></CreatePartition><CreatePartition wcm:action="add"><Order>3</Order><Type>Primary</Type><Extend>true</Extend></CreatePartition></CreatePartitions>' '        <ModifyPartitions><ModifyPartition wcm:action="add"><Order>1</Order><PartitionID>1</PartitionID><Format>FAT32</Format><Label>System</Label></ModifyPartition><ModifyPartition wcm:action="add"><Order>2</Order><PartitionID>3</PartitionID><Format>NTFS</Format><Label>Windows</Label><Letter>C</Letter></ModifyPartition></ModifyPartitions>' '      </Disk></DiskConfiguration>'
	printf '%s\n' "      <ImageInstall><OSImage><InstallFrom><MetaData wcm:action=\"add\"><Key>/IMAGE/NAME</Key><Value>$VM_BAKE_WINDOWS_EDITION</Value></MetaData></InstallFrom><InstallTo><DiskID>0</DiskID><PartitionID>3</PartitionID></InstallTo></OSImage></ImageInstall>"
	printf '%s\n' "      <UserData><AcceptEula>true</AcceptEula><ProductKey><Key>$VM_BAKE_WINDOWS_KEY</Key><WillShowUI>OnError</WillShowUI></ProductKey></UserData>" '    </component>' '  </settings>' '  <settings pass="specialize">'
	printf '%s\n' "    <component name=\"Microsoft-Windows-Shell-Setup\" $c><ComputerName>$VM_BAKE_FIRSTBOOT</ComputerName><TimeZone>$VM_BAKE_WINDOWS_TIMEZONE</TimeZone></component>"
	printf '%s\n' "    <component name=\"Microsoft-Windows-TCPIP\" $c><Interfaces><Interface wcm:action=\"add\"><Identifier>$mac</Identifier><Ipv4Settings><DhcpEnabled>false</DhcpEnabled><RouterDiscoveryEnabled>false</RouterDiscoveryEnabled></Ipv4Settings><UnicastIpAddresses><IpAddress wcm:action=\"add\" wcm:keyValue=\"1\">$VM_BAKE_FIRSTBOOT_ADDRESS</IpAddress></UnicastIpAddresses><Routes><Route wcm:action=\"add\"><Identifier>0</Identifier><Prefix>0.0.0.0/0</Prefix><NextHopAddress>$gw</NextHopAddress></Route></Routes></Interface></Interfaces></component>"
	printf '%s\n' "    <component name=\"Microsoft-Windows-DNS-Client\" $c><DNSDomain>$VM_BAKE_GUEST_DOMAIN</DNSDomain><Interfaces><Interface wcm:action=\"add\"><Identifier>$mac</Identifier><DNSServerSearchOrder><IpAddress wcm:action=\"add\" wcm:keyValue=\"1\">$gw</IpAddress></DNSServerSearchOrder></Interface></Interfaces></component>"
	printf '%s\n' "    <component name=\"Microsoft-Windows-Deployment\" $c><RunSynchronous><RunSynchronousCommand wcm:action=\"add\"><Order>1</Order><Path>reg add HKLM\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\OOBE /v BypassNRO /t REG_DWORD /d 1 /f</Path></RunSynchronousCommand></RunSynchronous></component>" '  </settings>' '  <settings pass="oobeSystem">'
	printf '%s\n' "    <component name=\"Microsoft-Windows-International-Core\" $c><InputLocale>$VM_BAKE_WINDOWS_KEYBOARD</InputLocale><SystemLocale>$VM_BAKE_WINDOWS_LOCALE</SystemLocale><UILanguage>$VM_BAKE_WINDOWS_LANGUAGE</UILanguage><UserLocale>$VM_BAKE_WINDOWS_LOCALE</UserLocale></component>"
	printf '%s\n' "    <component name=\"Microsoft-Windows-Shell-Setup\" $c>" '      <OOBE><HideEULAPage>true</HideEULAPage><HideOEMRegistrationScreen>true</HideOEMRegistrationScreen><HideOnlineAccountScreens>true</HideOnlineAccountScreens><HideWirelessSetupInOOBE>true</HideWirelessSetupInOOBE><ProtectYourPC>3</ProtectYourPC><SkipMachineOOBE>true</SkipMachineOOBE><SkipUserOOBE>true</SkipUserOOBE></OOBE>'
	printf '%s\n' '      <UserAccounts><LocalAccounts><LocalAccount wcm:action="add"><Name>vmbake</Name><Group>Administrators</Group><Password><Value>vmbake-setup</Value><PlainText>true</PlainText></Password></LocalAccount></LocalAccounts></UserAccounts>' '      <AutoLogon><Enabled>true</Enabled><LogonCount>1</LogonCount><Username>vmbake</Username><Password><Value>vmbake-setup</Value><PlainText>true</PlainText></Password></AutoLogon>'
	printf '%s\n' '      <FirstLogonCommands><SynchronousCommand wcm:action="add"><Order>1</Order><CommandLine>cmd /c for %i in (D E F G H) do if exist %i:\vmbake\setup.ps1 powershell -NoProfile -ExecutionPolicy Bypass -File %i:\vmbake\setup.ps1</CommandLine></SynchronousCommand></FirstLogonCommands>' '    </component>' '  </settings>' '</unattend>' 'EOF_XML'
	printf '%s\n' "printf '# image %s: autounattend.xml -- %s with the key %s, %s/%s/%s, timezone %s, %s as %s on %s, the setup account vmbake logs on once and runs setup.ps1\\n' $(sq "$1") $(sq "$VM_BAKE_WINDOWS_EDITION") '$VM_BAKE_WINDOWS_KEY' '$VM_BAKE_WINDOWS_LANGUAGE' '$VM_BAKE_WINDOWS_LOCALE' '$VM_BAKE_WINDOWS_KEYBOARD' $(sq "$VM_BAKE_WINDOWS_TIMEZONE") '$VM_BAKE_FIRSTBOOT' '$mac' '$VM_BAKE_FIRSTBOOT_ADDRESS' >&2"
}

#@help _image_unattend_head_write1
# @command image unattend head write <image>
# @summary Act terminal: setup.ps1 begun, VM_BAKE_IMAGE_DIR/<image>/unattend.d/vmbake/setup.ps1 -- a transcript under C:\ProgramData\vmbake\log\setup.log, COM1 opened at 115200 and the function Report that writes a line there and into the transcript (the host reads COM1 as the guest's console: image firstboot report), the medium's vmbake directory copied to C:\ProgramData\vmbake (the scripts, the host key, the files), the clock told to run in UTC (RealTimeIsUniversal: vm-bhyve hands the guest a UTC clock, Windows would read it as local time), remote desktop allowed with its firewall group, standby, display timeout and hibernation off (a guest that sleeps answers nothing); the list of what went missing begun, for the report
# @group   image
# @internal
# @see     image unattend write
# @see     image firstboot report
# @env     VM_BAKE_IMAGE_DIR  the image's directory
#@end
_image_unattend_head_write1() {
	local dir="$VM_BAKE_IMAGE_DIR/$1"
	printf '%s\n' "cat > '$dir/unattend.d/vmbake/setup.ps1' <<'EOF_PS'"
	printf '%s\n' '# written by vm-bake (image unattend write) -- the first logon of the bake: run once by Windows Setup as the setup account vmbake, every step reported on COM1, where image firstboot report listens'
	printf '%s\n' "\$ErrorActionPreference = 'Continue'" "\$vb = 'C:\\ProgramData\\vmbake'"
	printf '%s\n' "New-Item -ItemType Directory -Force -Path (\$vb + '\\log') | Out-Null" "Start-Transcript -Path (\$vb + '\\log\\setup.log') -Append | Out-Null"
	printf '%s\n' "\$com = New-Object System.IO.Ports.SerialPort 'COM1', 115200, 'None', 8, 'One'" "try { \$com.Open() } catch { \$com = \$null }"
	printf '%s\n' "function Report(\$s) { Write-Host \$s; if (\$com) { \$com.WriteLine(\$s) } }" "\$missing = @()"
	printf '%s\n' "Report '# vm-bake setup: begun'"
	printf '%s\n' "\$src = Split-Path -Parent \$MyInvocation.MyCommand.Path" "Copy-Item -Recurse -Force (\$src + '\\*') \$vb"
	printf '%s\n' "reg add 'HKLM\\SYSTEM\\CurrentControlSet\\Control\\TimeZoneInformation' /v RealTimeIsUniversal /t REG_DWORD /d 1 /f | Out-Null"
	printf '%s\n' "reg add 'HKLM\\SYSTEM\\CurrentControlSet\\Control\\Terminal Server' /v fDenyTSConnections /t REG_DWORD /d 0 /f | Out-Null" "Enable-NetFirewallRule -Group '@FirewallAPI.dll,-28752'"
	printf '%s\n' "powercfg /change standby-timeout-ac 0 | Out-Null; powercfg /change monitor-timeout-ac 0 | Out-Null; powercfg /hibernate off | Out-Null"
	printf '%s\n' "Report '# vm-bake setup: clock in UTC, remote desktop allowed, no standby'" "EOF_PS"
	printf '%s\n' "printf '# image %s: setup.ps1 begun -- the report over COM1, UTC clock, remote desktop\\n' $(sq "$1") >&2"
}

#@help _image_unattend_ssh_write1
# @command image unattend ssh write <image>
# @summary Act terminal: appended to setup.ps1 -- the OpenSSH server as the Windows capability OpenSSH.Server (fetched from Windows Update: the bake needs the way out), its sshd_config written anew under C:\ProgramData\ssh: VM_BAKE_SSH_PORT, keys only, no passwords, the host key the seed brings as the one HostKey (ssh_host_ed25519_key; sshd generates one at its first start, a guest's seed replaces it), VM_BAKE_HOST_KEY as administrators_authorized_keys (every user of the template is an administrator; the file readable by SYSTEM and Administrators alone, as sshd demands), the log to logs\sshd.log (SyslogFacility LOCAL0), PowerShell as the default shell, the firewall opened for the port, the service automatic and started; a capability that did not install goes on the missing list
# @group   image
# @internal
# @see     image unattend write
# @env     VM_BAKE_IMAGE_DIR  the image's directory
# @env     VM_BAKE_SSH_PORT  the port sshd listens on in every guest
#@end
_image_unattend_ssh_write1() {
	local dir="$VM_BAKE_IMAGE_DIR/$1"
	printf '%s\n' "cat >> '$dir/unattend.d/vmbake/setup.ps1' <<'EOF_PS'"
	printf '%s\n' "Report '# vm-bake setup: OpenSSH server'" "Add-WindowsCapability -Online -Name 'OpenSSH.Server~~~~0.0.1.0' | Out-Null"
	printf '%s\n' "if (Get-Service sshd -ErrorAction SilentlyContinue) {" "  \$sd = 'C:\\ProgramData\\ssh'" "  New-Item -ItemType Directory -Force -Path (\$sd + '\\logs') | Out-Null"
	printf '%s\n' "  Set-Content -Path (\$sd + '\\sshd_config') -Value @('Port $VM_BAKE_SSH_PORT', 'HostKey __PROGRAMDATA__/ssh/ssh_host_ed25519_key', 'PubkeyAuthentication yes', 'PasswordAuthentication no', 'AuthorizedKeysFile __PROGRAMDATA__/ssh/administrators_authorized_keys', 'SyslogFacility LOCAL0', 'LogLevel INFO', 'Subsystem sftp sftp-server.exe')"
	printf '%s\n' "  Copy-Item (\$vb + '\\hostkey.pub') (\$sd + '\\administrators_authorized_keys') -Force"
	printf '%s\n' "  icacls (\$sd + '\\administrators_authorized_keys') /inheritance:r /grant '*S-1-5-18:F' '*S-1-5-32-544:F' | Out-Null"
	printf '%s\n' "  New-Item -Path 'HKLM:\\SOFTWARE\\OpenSSH' -Force | Out-Null" "  Set-ItemProperty -Path 'HKLM:\\SOFTWARE\\OpenSSH' -Name DefaultShell -Value 'C:\\Windows\\System32\\WindowsPowerShell\\v1.0\\powershell.exe'"
	printf '%s\n' "  New-NetFirewallRule -Name vmbake-sshd -DisplayName 'vm-bake sshd' -Direction Inbound -Protocol TCP -LocalPort $VM_BAKE_SSH_PORT -Action Allow | Out-Null"
	printf '%s\n' "  Set-Service sshd -StartupType Automatic" "  Restart-Service sshd" "  Report '# vm-bake setup: sshd on $VM_BAKE_SSH_PORT, keys only, PowerShell as the shell'"
	printf '%s\n' "} else { \$missing += 'OpenSSH.Server'; Report '# vm-bake setup: the capability OpenSSH.Server did not install' }" "EOF_PS"
	printf '%s\n' "printf '# image %s: setup.ps1 -- OpenSSH server on %s, keys only\\n' $(sq "$1") '$VM_BAKE_SSH_PORT' >&2"
}

#@help _image_unattend_user_write1
# @command image unattend user write <image>
# @summary Act terminal: the template's users (read at generation time) appended to setup.ps1 -- each made with net user, a random password of twenty letters and digits (remote desktop takes no empty password, and the key alone opens ssh), in Administrators, the password never expiring and kept in C:\ProgramData\vmbake\password-<user> (readable by SYSTEM, Administrators and the user: read it over ssh for the first remote desktop logon, change it with net user <user> *); the uid of the line means nothing on Windows and is not read. No users: a comment
# @group   image
# @internal
# @see     image unattend write
# @see     template user add
# @see     session create rdp
# @env     VM_BAKE_IMAGE_DIR  the image's directory
# @env     VM_BAKE_TEMPLATE_DIR  the awk program template/awk/template-table.awk
#@end
_image_unattend_user_write1() {
	local dir="$VM_BAKE_IMAGE_DIR/$1" t="" cur="" chain="" p="" n=0 users="" u=""
	IFS= read -r t 2>/dev/null < "$VM_BAKE_BASE/image/$1/template" || t=empty
	cur=$t
	while test "$cur" != empty && test "$n" -lt 32; do
		chain="$cur${chain:+ $chain}"
		IFS= read -r p 2>/dev/null < "$VM_BAKE_BASE/template/$cur/parent" || p=empty
		cur=$p; n=$((n + 1))
	done
	users=$(awk -v base="$VM_BAKE_BASE" -v family=user -v chain="empty${chain:+ $chain}" -v plain=1 -f "$VM_BAKE_TEMPLATE_DIR/awk/template-table.awk" | awk '{ print $1 }')
	test -n "$users" || { printf '%s\n' "# image $1: no users in $t -- setup.ps1 makes none"; return 0; }
	printf '%s\n' "cat >> '$dir/unattend.d/vmbake/setup.ps1' <<'EOF_PS'"
	printf '%s\n' "Report '# vm-bake setup: users'"
	printf '%s\n' "function Make-User(\$u) {" "  \$pw = -join (((48..57) + (65..90) + (97..122)) | Get-Random -Count 20 | ForEach-Object { [char]\$_ })"
	printf '%s\n' "  net user \$u \$pw /add /y /expires:never | Out-Null" "  net localgroup Administrators \$u /add | Out-Null" "  Set-LocalUser -Name \$u -PasswordNeverExpires \$true"
	printf '%s\n' "  Set-Content -Path (\$vb + '\\password-' + \$u) -Value \$pw" "  icacls (\$vb + '\\password-' + \$u) /inheritance:r /grant '*S-1-5-18:F' '*S-1-5-32-544:F' (\$u + ':R') | Out-Null" "}"
	for u in $users; do printf '%s\n' "Make-User '$u'"; done
	printf '%s\n' "Report '# vm-bake setup: users made, passwords under C:\\ProgramData\\vmbake'" "EOF_PS"
	printf '%s\n' "printf '# image %s: setup.ps1 -- users %s as administrators with random passwords\\n' $(sq "$1") $(sq "$(printf '%s\n' "$users" | tr '\n' ' ' | sed 's/ $//')") >&2"
}

#@help _image_unattend_env_write1
# @command image unattend env write <image>
# @summary Act terminal: the template's env lines (read at generation time) appended to setup.ps1 as machine environment variables ([Environment]::SetEnvironmentVariable with the scope Machine), what every session and service sees. No env lines: a comment
# @group   image
# @internal
# @see     image unattend write
# @see     template env add
# @env     VM_BAKE_IMAGE_DIR  the image's directory
# @env     VM_BAKE_TEMPLATE_DIR  the awk program template/awk/template-table.awk
#@end
_image_unattend_env_write1() {
	local dir="$VM_BAKE_IMAGE_DIR/$1" t="" cur="" chain="" p="" n=0 envl="" line=""
	IFS= read -r t 2>/dev/null < "$VM_BAKE_BASE/image/$1/template" || t=empty
	cur=$t
	while test "$cur" != empty && test "$n" -lt 32; do
		chain="$cur${chain:+ $chain}"
		IFS= read -r p 2>/dev/null < "$VM_BAKE_BASE/template/$cur/parent" || p=empty
		cur=$p; n=$((n + 1))
	done
	envl=$(awk -v base="$VM_BAKE_BASE" -v family=env -v chain="empty${chain:+ $chain}" -v plain=1 -f "$VM_BAKE_TEMPLATE_DIR/awk/template-table.awk")
	test -n "$envl" || { printf '%s\n' "# image $1: no env lines in $t -- the machine environment stays"; return 0; }
	printf '%s\n' "cat >> '$dir/unattend.d/vmbake/setup.ps1' <<'EOF_PS'"
	printf '%s\n' "$envl" | while IFS= read -r line; do
		printf '%s\n' "[Environment]::SetEnvironmentVariable('${line%%=*}', '$(printf '%s' "${line#*=}" | sed "s/'/''/g")', 'Machine')"
	done
	printf '%s\n' "Report '# vm-bake setup: $(printf '%s\n' "$envl" | grep -c .) environment variables'" "EOF_PS"
	printf '%s\n' "printf '# image %s: setup.ps1 -- %s env lines into the machine environment\\n' $(sq "$1") '$(printf '%s\n' "$envl" | grep -c .)' >&2"
}

#@help _image_unattend_file_write1
# @command image unattend file write <image>
# @summary Act terminal: the template's file lines (read at generation time) appended to setup.ps1 -- each copied from C:\ProgramData\vmbake\files (where image unattend files place staged it and the head copied it) to its path, the line's absolute path read on drive C with its slashes turned (/ProgramData/vmbake/x is C:\ProgramData\vmbake\x), its directory made first; the mode of the line means nothing on Windows and is not read. No file lines: a comment
# @group   image
# @internal
# @see     image unattend write
# @see     image unattend files place
# @see     template file add
# @env     VM_BAKE_IMAGE_DIR  the image's directory
# @env     VM_BAKE_TEMPLATE_DIR  the awk program template/awk/template-table.awk
#@end
_image_unattend_file_write1() {
	local dir="$VM_BAKE_IMAGE_DIR/$1" t="" cur="" chain="" p="" n=0 files="" line="" w=""
	IFS= read -r t 2>/dev/null < "$VM_BAKE_BASE/image/$1/template" || t=empty
	cur=$t
	while test "$cur" != empty && test "$n" -lt 32; do
		chain="$cur${chain:+ $chain}"
		IFS= read -r p 2>/dev/null < "$VM_BAKE_BASE/template/$cur/parent" || p=empty
		cur=$p; n=$((n + 1))
	done
	files=$(awk -v base="$VM_BAKE_BASE" -v family=file -v chain="empty${chain:+ $chain}" -v plain=1 -f "$VM_BAKE_TEMPLATE_DIR/awk/template-table.awk")
	test -n "$files" || { printf '%s\n' "# image $1: no file lines in $t -- setup.ps1 copies none"; return 0; }
	printf '%s\n' "cat >> '$dir/unattend.d/vmbake/setup.ps1' <<'EOF_PS'"
	printf '%s\n' "$files" | while IFS= read -r line; do
		set -- $line
		w=$(printf '%s' "$2" | tr '/' '\\')
		printf '%s\n' "New-Item -ItemType Directory -Force -Path 'C:$(dirname "$2" | tr '/' '\\')' | Out-Null; Copy-Item (\$vb + '\\files$w') 'C:$w' -Force"
	done
	printf '%s\n' "Report '# vm-bake setup: $(printf '%s\n' "$files" | grep -c .) files from dowries'" "EOF_PS"
	printf '%s\n' "printf '# image %s: setup.ps1 -- %s files from dowries at their paths on C\\n' $(sq "$1") '$(printf '%s\n' "$files" | grep -c .)' >&2"
}

#@help _image_unattend_package_write1
# @command image unattend package write <image>
# @summary Act terminal: the template's packages (read at generation time; their names are winget ids, Mozilla.Thunderbird say) appended to setup.ps1 -- winget made ready the way Microsoft documents for a fresh system (the NuGet provider, the module Microsoft.WinGet.Client from the PowerShell Gallery, Repair-WinGetPackageManager -AllUsers -Latest), then winget install per package, exact id, silent, both agreements accepted, first for the machine (the setup account is retired, a per-user install would go with it), then without the scope when a package knows none; each checked with winget list, a package not listed goes on the missing list. No packages: a comment, winget is left alone
# @group   image
# @internal
# @see     image unattend write
# @see     template package add
# @env     VM_BAKE_IMAGE_DIR  the image's directory
# @env     VM_BAKE_TEMPLATE_DIR  the awk program template/awk/template-table.awk
#@end
_image_unattend_package_write1() {
	local dir="$VM_BAKE_IMAGE_DIR/$1" t="" cur="" chain="" p="" n=0 pkgs=""
	IFS= read -r t 2>/dev/null < "$VM_BAKE_BASE/image/$1/template" || t=empty
	cur=$t
	while test "$cur" != empty && test "$n" -lt 32; do
		chain="$cur${chain:+ $chain}"
		IFS= read -r p 2>/dev/null < "$VM_BAKE_BASE/template/$cur/parent" || p=empty
		cur=$p; n=$((n + 1))
	done
	pkgs=$(awk -v base="$VM_BAKE_BASE" -v family=package -v chain="empty${chain:+ $chain}" -v plain=1 -f "$VM_BAKE_TEMPLATE_DIR/awk/template-table.awk")
	test -n "$pkgs" || { printf '%s\n' "# image $1: no packages in $t -- winget is left alone"; return 0; }
	printf '%s\n' "cat >> '$dir/unattend.d/vmbake/setup.ps1' <<'EOF_PS'"
	printf '%s\n' "Report '# vm-bake setup: winget made ready'" "[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12"
	printf '%s\n' "Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Force | Out-Null" "Set-PSRepository -Name PSGallery -InstallationPolicy Trusted"
	printf '%s\n' "Install-Module -Name Microsoft.WinGet.Client -Force -Scope AllUsers" "Repair-WinGetPackageManager -AllUsers -Latest"
	printf '%s\n' "foreach (\$p in @($(printf '%s\n' "$pkgs" | sed "s/.*/'&'/" | tr '\n' ',' | sed 's/,$//'))) {"
	printf '%s\n' "  Report ('# vm-bake setup: winget install ' + \$p)"
	printf '%s\n' "  winget install --id \$p --exact --silent --scope machine --accept-package-agreements --accept-source-agreements --disable-interactivity | Out-Null"
	printf '%s\n' "  if (\$LASTEXITCODE -ne 0) { winget install --id \$p --exact --silent --accept-package-agreements --accept-source-agreements --disable-interactivity | Out-Null }"
	printf '%s\n' "  if (-not (winget list --id \$p --exact --accept-source-agreements | Select-String -SimpleMatch \$p -Quiet)) { \$missing += \$p }" "}" "EOF_PS"
	printf '%s\n' "printf '# image %s: setup.ps1 -- %s packages by winget\\n' $(sq "$1") '$(printf '%s\n' "$pkgs" | grep -c .)' >&2"
}

#@help _image_unattend_daemon_write1
# @command image unattend daemon write <image>
# @summary Act terminal: the template's daemon lines (read at generation time) appended to setup.ps1 -- each a scheduled task vmbake-<name> that runs at startup, highest run level, as SYSTEM for the user root and else as the named user with the password setup.ps1 made (a task of a user needs one; a changed password stops the task until it is registered again); the program runs through C:\ProgramData\vmbake\daemon-<name>.cmd, which appends its output to C:\ProgramData\vmbake\log\<name>.log. The program line is written with forward slashes (template program valid admits no backslash and no quote): the part up to the first .exe is the executable, its slashes turned and the whole quoted for cmd (so a path with blanks works: C:/Program Files/Proton/bridge.exe --noninteractive), the rest its arguments; a line without .exe is a program of the PATH followed by its arguments. No daemon lines: a comment
# @group   image
# @internal
# @see     image unattend write
# @see     template daemon add
# @env     VM_BAKE_IMAGE_DIR  the image's directory
# @env     VM_BAKE_TEMPLATE_DIR  the awk program template/awk/template-table.awk
#@end
_image_unattend_daemon_write1() {
	local dir="$VM_BAKE_IMAGE_DIR/$1" t="" cur="" chain="" p="" n=0 lines="" line="" d="" u="" prog="" args="" who=""
	IFS= read -r t 2>/dev/null < "$VM_BAKE_BASE/image/$1/template" || t=empty
	cur=$t
	while test "$cur" != empty && test "$n" -lt 32; do
		chain="$cur${chain:+ $chain}"
		IFS= read -r p 2>/dev/null < "$VM_BAKE_BASE/template/$cur/parent" || p=empty
		cur=$p; n=$((n + 1))
	done
	lines=$(awk -v base="$VM_BAKE_BASE" -v family=daemon -v chain="empty${chain:+ $chain}" -v plain=1 -f "$VM_BAKE_TEMPLATE_DIR/awk/template-table.awk")
	test -n "$lines" || { printf '%s\n' "# image $1: no daemon lines in $t -- setup.ps1 registers no task"; return 0; }
	printf '%s\n' "cat >> '$dir/unattend.d/vmbake/setup.ps1' <<'EOF_PS'"
	printf '%s\n' "$lines" | while IFS= read -r line; do
		d=${line%% *}; line=${line#* }; u=${line%% *}; prog=${line#* }; args=""
		case "$prog" in *.exe\ *) args=" ${prog#*.exe }"; prog="${prog%%.exe *}.exe" ;; *.exe) ;; *\ *) args=" ${prog#* }"; prog=${prog%% *} ;; esac
		prog="\"$(printf '%s' "$prog" | tr / '\\')\"$(printf '%s' "$args" | sed "s/'/''/g")"
		who="-User 'SYSTEM'"; test "$u" = root || who="-User '$u' -Password (Get-Content (\$vb + '\\password-$u'))"
		printf '%s\n' "Set-Content -Path (\$vb + '\\daemon-$d.cmd') -Value @('@echo off', '$prog >> C:\\ProgramData\\vmbake\\log\\$d.log 2>&1')"
		printf '%s\n' "Register-ScheduledTask -TaskName 'vmbake-$d' -Action (New-ScheduledTaskAction -Execute 'cmd.exe' -Argument ('/c ' + \$vb + '\\daemon-$d.cmd')) -Trigger (New-ScheduledTaskTrigger -AtStartup) $who -RunLevel Highest -Force | Out-Null"
	done
	printf '%s\n' "Report '# vm-bake setup: $(printf '%s\n' "$lines" | grep -c .) daemons as tasks at startup'" "EOF_PS"
	printf '%s\n' "printf '# image %s: setup.ps1 -- %s daemons as scheduled tasks\\n' $(sq "$1") '$(printf '%s\n' "$lines" | grep -c .)' >&2"
}

#@help _image_unattend_tail_write1
# @command image unattend tail write <image>
# @summary Act terminal: the end of setup.ps1 -- the task vmbake-seed registered (seed.ps1 at every startup as SYSTEM: image unattend seed write), the automatic logon of the setup account switched off and its password removed from the registry, the account disabled (seed.ps1 removes it with its profile at the next start), the report line on COM1 that image firstboot report reads ('# vm-bake firstboot: missing <names>' or '# vm-bake firstboot: packages complete'), the transcript closed, power off; the host seals the disk
# @group   image
# @internal
# @see     image unattend write
# @see     image unattend seed write
# @see     image firstboot report
# @env     VM_BAKE_IMAGE_DIR  the image's directory
#@end
_image_unattend_tail_write1() {
	local dir="$VM_BAKE_IMAGE_DIR/$1"
	printf '%s\n' "cat >> '$dir/unattend.d/vmbake/setup.ps1' <<'EOF_PS'"
	printf '%s\n' "Report '# vm-bake setup: the seed task, the setup account retired'"
	printf '%s\n' "Register-ScheduledTask -TaskName 'vmbake-seed' -Action (New-ScheduledTaskAction -Execute 'powershell.exe' -Argument ('-NoProfile -ExecutionPolicy Bypass -File ' + \$vb + '\\seed.ps1')) -Trigger (New-ScheduledTaskTrigger -AtStartup) -User 'SYSTEM' -RunLevel Highest -Force | Out-Null"
	printf '%s\n' "Set-ItemProperty -Path 'HKLM:\\SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion\\Winlogon' -Name AutoAdminLogon -Value '0'"
	printf '%s\n' "Remove-ItemProperty -Path 'HKLM:\\SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion\\Winlogon' -Name DefaultPassword -ErrorAction SilentlyContinue"
	printf '%s\n' "Disable-LocalUser -Name vmbake"
	printf '%s\n' "if (\$missing.Count -gt 0) { Report ('# vm-bake firstboot: missing ' + (\$missing -join ' ')) } else { Report '# vm-bake firstboot: packages complete' }"
	printf '%s\n' "Stop-Transcript | Out-Null" "if (\$com) { \$com.Close() }" "Stop-Computer -Force" "EOF_PS"
	printf '%s\n' "printf '# image %s: setup.ps1 done -- the seed task, the report line, power off\\n' $(sq "$1") >&2"
}

#@help _image_unattend_seed_write1
# @command image unattend seed write <image>
# @summary Act terminal: seed.ps1, VM_BAKE_IMAGE_DIR/<image>/unattend.d/vmbake/seed.ps1 -- what the task vmbake-seed runs at every start as SYSTEM, with a transcript under C:\ProgramData\vmbake\log\seed.log: the setup account vmbake removed with its profile when it still exists; then a CD with seed.ini looked for (guest seed write unattend: hostname, domain, address, prefix, gateway, dns, and the ssh host key as hostkey.key and hostkey.pub) -- none: done; one: the first adapter set static to the seed's address with its gateway when it has not got it yet, its DNS server and suffix set, the host key installed under C:\ProgramData\ssh (readable by SYSTEM and Administrators alone) and sshd restarted when it differs, and when the computer name differs from the seed's, Rename-Computer with a restart (Windows takes a new name only at a boot: a new guest starts twice at its first start, with its address from the first one on)
# @group   image
# @internal
# @see     image unattend write
# @see     guest seed write unattend
# @env     VM_BAKE_IMAGE_DIR  the image's directory
#@end
_image_unattend_seed_write1() {
	local dir="$VM_BAKE_IMAGE_DIR/$1"
	printf '%s\n' "cat > '$dir/unattend.d/vmbake/seed.ps1' <<'EOF_PS'"
	printf '%s\n' '# written by vm-bake (image unattend seed write) -- at every start, as SYSTEM: a seed CD (guest seed write unattend) names, addresses and keys this guest; the setup account of the bake is removed'
	printf '%s\n' "\$ErrorActionPreference = 'Continue'" "\$vb = 'C:\\ProgramData\\vmbake'" "Start-Transcript -Path (\$vb + '\\log\\seed.log') -Append | Out-Null"
	printf '%s\n' "if (Get-LocalUser -Name vmbake -ErrorAction SilentlyContinue) { Remove-LocalUser -Name vmbake; Get-CimInstance Win32_UserProfile | Where-Object { \$_.LocalPath -like '*\\vmbake' } | Remove-CimInstance }"
	printf '%s\n' "\$cd = Get-Volume | Where-Object { \$_.DriveType -eq 'CD-ROM' -and \$_.DriveLetter -and (Test-Path (\$_.DriveLetter + ':\\seed.ini')) } | Select-Object -First 1"
	printf '%s\n' "if (-not \$cd) { Write-Host 'no seed CD'; Stop-Transcript | Out-Null; exit 0 }"
	printf '%s\n' "\$d = \$cd.DriveLetter + ':'" "\$s = ConvertFrom-StringData (Get-Content -Raw (\$d + '\\seed.ini'))" "Write-Host ('seed from ' + \$d + ': ' + \$s.hostname + ' ' + \$s.address + '/' + \$s.prefix)"
	printf '%s\n' "\$if = Get-NetAdapter | Where-Object Status -ne 'Disabled' | Sort-Object ifIndex | Select-Object -First 1"
	printf '%s\n' "if ((Get-NetIPAddress -InterfaceIndex \$if.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue).IPAddress -notcontains \$s.address) {"
	printf '%s\n' "  Remove-NetIPAddress -InterfaceIndex \$if.ifIndex -AddressFamily IPv4 -Confirm:\$false -ErrorAction SilentlyContinue" "  Remove-NetRoute -InterfaceIndex \$if.ifIndex -DestinationPrefix 0.0.0.0/0 -Confirm:\$false -ErrorAction SilentlyContinue"
	printf '%s\n' "  New-NetIPAddress -InterfaceIndex \$if.ifIndex -IPAddress \$s.address -PrefixLength \$s.prefix -DefaultGateway \$s.gateway | Out-Null" "}"
	printf '%s\n' "Set-DnsClientServerAddress -InterfaceIndex \$if.ifIndex -ServerAddresses \$s.dns" "Set-DnsClient -InterfaceIndex \$if.ifIndex -ConnectionSpecificSuffix \$s.domain"
	printf '%s\n' "\$kd = 'C:\\ProgramData\\ssh'" "\$k = \$kd + '\\ssh_host_ed25519_key'"
	printf '%s\n' "if (-not (Test-Path \$k) -or ((Get-FileHash \$k).Hash -ne (Get-FileHash (\$d + '\\hostkey.key')).Hash)) {"
	printf '%s\n' "  Copy-Item (\$d + '\\hostkey.key') \$k -Force; Copy-Item (\$d + '\\hostkey.pub') (\$k + '.pub') -Force" "  icacls \$k /inheritance:r /grant '*S-1-5-18:F' '*S-1-5-32-544:F' | Out-Null"
	printf '%s\n' "  Restart-Service sshd -ErrorAction SilentlyContinue; Write-Host 'host key installed'" "}"
	printf '%s\n' "if (\$env:COMPUTERNAME -ine \$s.hostname) { Write-Host ('renaming to ' + \$s.hostname + ', restart'); Stop-Transcript | Out-Null; Rename-Computer -NewName \$s.hostname -Force -Restart; exit 0 }"
	printf '%s\n' "Stop-Transcript | Out-Null" "EOF_PS"
	printf '%s\n' "printf '# image %s: seed.ps1 -- name, address, DNS and host key from a seed CD at every start\\n' $(sq "$1") >&2"
}

#@help _image_unattend_files_place1
# @command image unattend files place <image>
# @summary Act terminal: the template's file lines (read at generation time) staged for the medium -- each dowry's object under VM_BAKE_IMAGE_DIR/<image>/unattend.d/vmbake/files at its path with the mode of the line; setup.ps1 copies the directory to C:\ProgramData\vmbake and each file to its path on C (image unattend file write). No file lines: a comment
# @group   image
# @internal
# @see     image install unattend
# @see     image unattend file write
# @see     template file add
# @env     VM_BAKE_IMAGE_DIR  the image's directory
# @env     VM_BAKE_TEMPLATE_DIR  the awk program template/awk/template-table.awk
#@end
_image_unattend_files_place1() {
	local dir="$VM_BAKE_IMAGE_DIR/$1" t="" cur="" chain="" p="" n=0 files="" line=""
	IFS= read -r t 2>/dev/null < "$VM_BAKE_BASE/image/$1/template" || t=empty
	cur=$t
	while test "$cur" != empty && test "$n" -lt 32; do
		chain="$cur${chain:+ $chain}"
		IFS= read -r p 2>/dev/null < "$VM_BAKE_BASE/template/$cur/parent" || p=empty
		cur=$p; n=$((n + 1))
	done
	files=$(awk -v base="$VM_BAKE_BASE" -v family=file -v chain="empty${chain:+ $chain}" -v plain=1 -f "$VM_BAKE_TEMPLATE_DIR/awk/template-table.awk")
	test -n "$files" || { printf '%s\n' "# image $1: no file lines in $t -- the medium carries the scripts alone"; return 0; }
	printf '%s\n' "$files" | while IFS= read -r line; do
		set -- $line
		printf '%s\n' "install -d -m 755 '$dir/unattend.d/vmbake/files$(dirname "$2")' && install -m $3 '$VM_BAKE_BASE/dowry/$1/object' '$dir/unattend.d/vmbake/files$2' || exit 1"
	done
	printf '%s\n' "printf '# image %s: %s files from dowries staged for the medium\\n' $(sq "$1") '$(printf '%s\n' "$files" | grep -c .)' >&2"
}

#@help _image_unattend_pack1
# @command image unattend pack <image>
# @summary Act terminal (root): the medium of the bake, VM_BAKE_IMAGE_DIR/<image>/install.iso -- the template's install ISO (read at generation time) attached read-only as md and mounted by its UDF side (install.wim exceeds 4G, the ISO 9660 side cannot hold it), then written anew by mkisofs with UDF and Joliet (level 3, limited size allowed, relaxed names) and ONE El Torito entry: efisys_noprompt.bin from the medium as the EFI boot image, so the firmware boots Setup without the 'Press any key' that the stock medium wants typed within seconds (bhyve offers no keyboard but VNC); autounattend.xml and the vmbake directory of unattend.d grafted at the root, where Setup looks for the answer file; unmounted and detached whatever mkisofs returned, the medium 0600
# @group   image
# @internal
# @see     image install unattend
# @see     image unattend write
# @see     image check unattend
# @env     VM_BAKE_IMAGE_DIR  the image's directory
#@end
_image_unattend_pack1() {
	local dir="$VM_BAKE_IMAGE_DIR/$1" t="" cur="" chain="" p="" n=0 a="" base="" iso=""
	IFS= read -r t 2>/dev/null < "$VM_BAKE_BASE/image/$1/template" || t=empty
	cur=$t
	while test "$cur" != empty && test "$n" -lt 32; do
		chain="$cur${chain:+ $chain}"
		IFS= read -r p 2>/dev/null < "$VM_BAKE_BASE/template/$cur/parent" || p=empty
		cur=$p; n=$((n + 1))
	done
	for a in $chain; do test -f "$VM_BAKE_BASE/template/$a/base" && IFS= read -r base < "$VM_BAKE_BASE/template/$a/base"; done
	iso=$(printf '%s' "$base" | awk '{ print $3 }')
	printf '%s\n' "md=\$(mdconfig -a -t vnode -o readonly -f '$iso') || exit 1"
	printf '%s\n' "mkdir -p '$dir/medium' && mount_udf \"/dev/\$md\" '$dir/medium' || { mdconfig -d -u \"\${md#md}\"; exit 1; }"
	printf '%s\n' "efi=\$(cd '$dir/medium' && find efi -iname efisys_noprompt.bin | head -1)"
	printf '%s\n' "rm -f '$dir/install.iso'; rc=1"
	printf '%s\n' "test -n \"\$efi\" && mkisofs -quiet -iso-level 3 -udf -allow-limited-size -J -joliet-long -D -N -relaxed-filenames -V VMBAKEWIN -eltorito-platform efi -b \"\$efi\" -no-emul-boot -graft-points -o '$dir/install.iso' '$dir/medium' 'autounattend.xml=$dir/unattend.d/autounattend.xml' 'vmbake/=$dir/unattend.d/vmbake'; rc=\$?"
	printf '%s\n' "umount '$dir/medium'; mdconfig -d -u \"\${md#md}\"; rmdir '$dir/medium'"
	printf '%s\n' "test -n \"\$efi\" || { printf '# Error: image %s: no efisys_noprompt.bin under efi on %s -- not a Windows install medium?\\n' '$1' '$iso' >&2; exit 1; }"
	printf '%s\n' "test \"\$rc\" = 0 && chmod 600 '$dir/install.iso' || { printf '# Error: image %s: mkisofs failed (%s)\\n' '$1' \"\$rc\" >&2; exit 1; }"
	printf '%s\n' "printf '# image %s: install.iso (%s) -- %s written anew, %s as the EFI boot image, autounattend.xml and vmbake at the root\\n' '$1' \"\$(du -h '$dir/install.iso' | cut -f1)\" '$iso' \"\$efi\" >&2"
}

#@help __image_firstboot_conf_unattend1
# @internal the unattend case of 'image firstboot conf <image>' (image firstboot conf unattend <image>): rewrite to 'image firstboot conf windows <image>' -- the devices Windows drives in-box, no CD in the configuration: 'guest install' hangs the medium on the first run only
#@end
__image_firstboot_conf_unattend1() {
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" image firstboot conf windows $(sq "$1")"
}

#@help _image_firstboot_conf_windows1
# @command image firstboot conf windows <image>
# @summary Act terminal (the invoking user: the directory is theirs): the throwaway guest's vm-bhyve configuration VM_BAKE_GUEST_DIR/<firstboot>/<firstboot>.conf for a Windows bake -- UEFI, cpu and memory from the image's template (read at generation time), the switch, the MAC of VM_BAKE_FIRSTBOOT_ADDRESS, the image's disk0.img as ahci-hd (Windows carries no virtio drivers; ahci and e1000 it drives in-box) with an e1000 adapter, a framebuffer with VNC on 127.0.0.1 (vm-bhyve picks the port from 5900: watch the installer with a VNC viewer over an ssh tunnel, nothing has to be typed), an xhci tablet for the mouse, the clock in UTC, debug for bhyve.log; no CD: 'guest install' hangs install.iso on for the one run
# @group   image
# @internal
# @see     image firstboot conf
# @see     image install unattend
# @env     VM_BAKE_GUEST_DIR  the guests' directory
# @env     VM_BAKE_GUEST_SWITCH  the switch of a template without a net line
# @env     VM_BAKE_FIRSTBOOT  the throwaway guest's name
# @env     VM_BAKE_FIRSTBOOT_ADDRESS  the throwaway guest's address, the MAC is derived from it
# @env     VM_BAKE_IMAGE_DIR  the image's directory
# @env     VM_BAKE_TEMPLATE_DIR  the awk program template/awk/template-table.awk
#@end
_image_firstboot_conf_windows1() {
	local g="$VM_BAKE_FIRSTBOOT" conf="$VM_BAKE_GUEST_DIR/$VM_BAKE_FIRSTBOOT/$VM_BAKE_FIRSTBOOT.conf" t="" cur="" chain="" p="" n=0 a="" res="" sw=""
	IFS= read -r t 2>/dev/null < "$VM_BAKE_BASE/image/$1/template" || t=empty
	cur=$t
	while test "$cur" != empty && test "$n" -lt 32; do
		chain="$cur${chain:+ $chain}"
		IFS= read -r p 2>/dev/null < "$VM_BAKE_BASE/template/$cur/parent" || p=empty
		cur=$p; n=$((n + 1))
	done
	sw=$(awk -v base="$VM_BAKE_BASE" -v family=service -v chain="empty${chain:+ $chain}" -v plain=1 -f "$VM_BAKE_TEMPLATE_DIR/awk/template-table.awk" | awk '$1 == "net" { s = $2 } END { print s }'); sw=${sw:-$VM_BAKE_GUEST_SWITCH}
	for a in $chain; do test -f "$VM_BAKE_BASE/template/$a/resource" && IFS= read -r res < "$VM_BAKE_BASE/template/$a/resource"; done
	set -- "$1" ${res:-1 1G 0} "$(guest_mac "$VM_BAKE_FIRSTBOOT_ADDRESS")"
	printf '%s\n' "install -d -m 755 '$VM_BAKE_GUEST_DIR/$g' && cat > '$conf' <<'EOF_CONF'"
	printf '%s\n' 'loader="uefi"' "cpu=$2" "memory=$3" 'network0_type="e1000"' "network0_switch=\"$sw\"" "network0_mac=\"$5\"" 'disk0_type="ahci-hd"' "disk0_name=\"$VM_BAKE_IMAGE_DIR/$1/disk0.img\"" 'disk0_dev="custom"' 'graphics="yes"' 'graphics_listen="127.0.0.1"' 'graphics_res="1280x800"' 'xhci_mouse="yes"' 'utctime="yes"' 'debug="yes"'
	printf '%s\n' "EOF_CONF"
	printf '%s\n' "printf '# firstboot %s: %s boots %s as ahci-hd with e1000 and a VNC framebuffer on 127.0.0.1\\n' '$g' '$conf' '$VM_BAKE_IMAGE_DIR/$1/disk0.img' >&2"
}

#@help _image_firstboot_restart0
# @command image firstboot restart
# @summary Act terminal (root): the throwaway guest started again from its disk at the installer's first reboot -- bhyve waited for (a minute), its pid kept, then watched until that pid is gone (an hour: Windows Setup copies the image and reboots), then the guest powered off (vm poweroff -f until vm list says Stopped) and 'vm start'ed: vm-bhyve keeps the medium first in the boot order through every restart of its run loop, and a medium that asks no key (image unattend pack) would run Setup once more; from the disk the installation goes on through its own reboots, which vm-bhyve's loop carries, to the first logon that image firstboot report reads. A wait that runs out ends in an error with the guest powered off
# @group   image
# @internal
# @see     image install unattend
# @see     image firstboot report
# @see     image firstboot gone
# @env     VM_BAKE_FIRSTBOOT  the throwaway guest's name
#@end
_image_firstboot_restart0() {
	printf '%s\n' "g=$(sq "$VM_BAKE_FIRSTBOOT")"
	cat <<'EOF_RESTART'
give_up() { printf '# Error: firstboot %s: %s\n' "$g" "$1" >&2; vm poweroff -f "$g" >/dev/null 2>&1; exit 1; }
n=0; until pid=$(pgrep -f "bhyve: $g\$"); do n=$((n + 1)); test "$n" -lt 60 || give_up "no bhyve within a minute"; sleep 1; done
printf '# firstboot %s: bhyve %s runs the installer from the medium\n' "$g" "$pid" >&2
t=0; while test "$(pgrep -f "bhyve: $g\$")" = "$pid"; do t=$((t + 1)); test "$t" -lt 3600 || give_up "the installer did not reboot within an hour"; sleep 1; done
n=0; until vm list | grep "^$g  *.*Stopped" >/dev/null; do n=$((n + 1)); test "$n" -le 30 || give_up "still running a minute after the installer's reboot"; vm poweroff -f "$g" >/dev/null 2>&1; sleep 2; done
vm start "$g" >&2 || give_up "vm start failed after the installer's reboot"
printf '# firstboot %s: the installer rebooted after %s s, the guest powered off before the medium could boot again and started from its disk\n' "$g" "$t" >&2
EOF_RESTART
}

#@help __guest_conf_unattend1
# @internal the unattend case of 'guest conf <guest>' (guest conf unattend <guest>): rewrite to 'guest conf windows write <guest>' -- the devices Windows drives in-box, and the seed as its CD
#@end
__guest_conf_unattend1() {
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" guest conf windows write $(sq "$1")"
}

#@help _guest_conf_windows_write1
# @command guest conf windows write <guest>
# @summary Act terminal (the invoking user: the clone is theirs): the vm-bhyve configuration VM_BAKE_GUEST_DIR/<guest>/<guest>.conf of a Windows guest -- UEFI, cpu and memory from the image's template (read at generation time), the cpu layout as cpu_sockets, cpu_cores and cpu_threads (the template's topology record, else 1 socket of <cpu> cores with 1 thread each; the product has to be the cpu count, else an error), disk0.img as ahci-hd and an e1000 adapter on VM_BAKE_GUEST_SWITCH with the MAC of the guest's address (the drivers Windows has in-box; no virtio), the seed as disk1 (ahci-cd: guest seed write unattend), a framebuffer with VNC on 127.0.0.1 (vm-bhyve picks the port from 5900; the desktop itself comes over remote desktop: session create rdp), an xhci tablet, the clock in UTC, debug for bhyve.log. No view: Windows mounts no 9p share
# @group   guest
# @internal
# @see     guest conf
# @see     guest seed write unattend
# @see     session create rdp
# @see     template topology
# @env     VM_BAKE_GUEST_DIR  the guests' directory
# @env     VM_BAKE_GUEST_SWITCH  the switch of a template without a net line
# @env     VM_BAKE_TEMPLATE_DIR  the awk program template/awk/template-table.awk
#@end
_guest_conf_windows_write1() {
	local conf="$VM_BAKE_GUEST_DIR/$1/$1.conf" img="" t="" cur="" chain="" p="" n=0 a="" res="" top="" addr="" mac="" sw=""
	IFS= read -r img 2>/dev/null < "$VM_BAKE_BASE/guest/$1/image" || img=""
	IFS= read -r t 2>/dev/null < "$VM_BAKE_BASE/image/$img/template" || t=empty
	cur=$t
	while test "$cur" != empty && test "$n" -lt 32; do
		chain="$cur${chain:+ $chain}"
		IFS= read -r p 2>/dev/null < "$VM_BAKE_BASE/template/$cur/parent" || p=empty
		cur=$p; n=$((n + 1))
	done
	sw=$(awk -v base="$VM_BAKE_BASE" -v family=service -v chain="empty${chain:+ $chain}" -v plain=1 -f "$VM_BAKE_TEMPLATE_DIR/awk/template-table.awk" | awk '$1 == "net" { s = $2 } END { print s }'); sw=${sw:-$VM_BAKE_GUEST_SWITCH}
	for a in $chain; do test -f "$VM_BAKE_BASE/template/$a/resource" && IFS= read -r res < "$VM_BAKE_BASE/template/$a/resource"; done
	for a in $chain; do test -f "$VM_BAKE_BASE/template/$a/topology" && IFS= read -r top < "$VM_BAKE_BASE/template/$a/topology"; done
	IFS= read -r addr 2>/dev/null < "$VM_BAKE_BASE/guest/$1/address" || addr=""
	mac=$(guest_mac "$addr")
	set -- "$1" ${res:-1 1G 0}
	top=${top:-1 $2 1}
	test "$(printf '%s' "$top" | awk '{ print $1 * $2 * $3 }')" = "$2" || { generate_error "guest conf windows write: the topology of $t is '$top', whose product is not the cpu count $2 of its resource record (template topology $t <sockets> <cores> <threads>, or template resource)"; return 0; }
	printf '%s\n' "cat > '$conf' <<'EOF_CONF'"
	printf '%s\n' 'loader="uefi"' "cpu=$2" "memory=$3" "cpu_sockets=$(printf '%s' "$top" | cut -d' ' -f1)" "cpu_cores=$(printf '%s' "$top" | cut -d' ' -f2)" "cpu_threads=$(printf '%s' "$top" | cut -d' ' -f3)" 'network0_type="e1000"' "network0_switch=\"$sw\"" "network0_mac=\"$mac\"" 'disk0_type="ahci-hd"' 'disk0_name="disk0.img"' 'disk1_type="ahci-cd"' "disk1_name=\"$VM_BAKE_GUEST_DIR/$1/seed.iso\"" 'disk1_dev="custom"' 'graphics="yes"' 'graphics_listen="127.0.0.1"' 'graphics_res="1280x800"' 'xhci_mouse="yes"' 'utctime="yes"' 'debug="yes"'
	printf '%s\n' "EOF_CONF"
	printf '%s\n' "printf '# guest %s: %s (cpu %s as %s, memory %s, ahci-hd, e1000 %s, the seed as disk1, VNC on 127.0.0.1)\\n' '$1' '$conf' '$2' $(sq "$top") '$3' '$mac' >&2"
}

#@help __guest_disk_write_unattend1
# @internal the unattend case of 'guest disk write <guest>' (guest disk write unattend <guest>): rewrite to 'guest seed write unattend <guest>'
#@end
__guest_disk_write_unattend1() {
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" guest seed write unattend $(sq "$1")"
}

#@help _guest_seed_write_unattend1
# @command guest seed write unattend <guest>
# @summary Act terminal: the guest's seed VM_BAKE_GUEST_DIR/<guest>/seed.iso for a Windows image (makefs cd9660, label vmbakeseed) -- seed.ini with hostname (the guest's name: a Windows computer name has at most 15 characters, a longer name is an error), domain VM_BAKE_GUEST_DOMAIN, address and prefix from the guest's record, gateway and dns the gateway of the template's switch (its record), and the ssh host key the guest carries as hostkey.key and hostkey.pub (the binding of its record, read at generation time; the key files are copied when the act runs, never emitted). The task vmbake-seed of the image (image unattend seed write) applies the seed at every start. 'guest conf windows write' hangs the seed on the guest as disk1
# @group   guest
# @internal
# @see     guest disk write
# @see     guest conf windows write
# @see     image unattend seed write
# @env     VM_BAKE_GUEST_DIR  the guests' directory
# @env     VM_BAKE_GUEST_SWITCH  the switch of a template without a net line
# @env     VM_BAKE_TEMPLATE_DIR  the awk program template/awk/template-table.awk
# @env     VM_BAKE_GUEST_DOMAIN  the domain the guest names live in
#@end
_guest_seed_write_unattend1() {
	local dir="$VM_BAKE_GUEST_DIR/$1" addr="" hk="" k="" img="" t="" cur="" chain="" p="" n=0 sw="" gw=""
	IFS= read -r img 2>/dev/null < "$VM_BAKE_BASE/guest/$1/image" || img=""
	IFS= read -r t 2>/dev/null < "$VM_BAKE_BASE/image/$img/template" || t=empty
	cur=$t
	while test "$cur" != empty && test "$n" -lt 32; do
		chain="$cur${chain:+ $chain}"
		IFS= read -r p 2>/dev/null < "$VM_BAKE_BASE/template/$cur/parent" || p=empty
		cur=$p; n=$((n + 1))
	done
	sw=$(awk -v base="$VM_BAKE_BASE" -v family=service -v chain="empty${chain:+ $chain}" -v plain=1 -f "$VM_BAKE_TEMPLATE_DIR/awk/template-table.awk" | awk '$1 == "net" { s = $2 } END { print s }'); sw=${sw:-$VM_BAKE_GUEST_SWITCH}
	IFS= read -r gw 2>/dev/null < "$VM_BAKE_BASE/switch/$sw/gateway" || { generate_error "guest seed write unattend: the switch $sw of the template $t has no record (switch add $sw <bridge> <gateway/prefix>, or switch list)"; return 0; }; gw=${gw%/*}
	IFS= read -r addr 2>/dev/null < "$VM_BAKE_BASE/guest/$1/address" || addr=""
	IFS= read -r hk 2>/dev/null < "$VM_BAKE_BASE/guest/$1/hostkey" || hk=""
	test ${#1} -le 15 || { generate_error "guest seed write: the guest name $1 has ${#1} characters, a Windows computer name at most 15"; return 0; }
	test -n "$hk" || { generate_error "guest seed write: the guest $1 carries no ssh host key (guest hostkey use $1 <hostkey>)"; return 0; }
	k="$(secret_dir)/hostkey/$hk/key" kp="$VM_BAKE_BASE/hostkey/$hk/key.pub"
	test -f "$k" || { generate_error "guest seed write: the guest $1 carries the hostkey $hk, whose private half is not in $(secret_dir) (hostkey list)"; return 0; }
	printf '%s\n' "install -d -m 700 '$dir/seed' || exit 1"
	printf '%s\n' "printf '%s\\n' 'hostname=$1' 'domain=$VM_BAKE_GUEST_DOMAIN' 'address=${addr%/*}' 'prefix=${addr#*/}' 'gateway=$gw' 'dns=$gw' > '$dir/seed/seed.ini'"
	printf '%s\n' "cp '$k' '$dir/seed/hostkey.key' && cp '$kp' '$dir/seed/hostkey.pub' && chmod 600 '$dir/seed/hostkey.key' || exit 1"
	printf '%s\n' "rm -f '$dir/seed.iso' && makefs -t cd9660 -o rockridge -o label=vmbakeseed '$dir/seed.iso' '$dir/seed' && chmod 600 '$dir/seed.iso' || exit 1"
	printf '%s\n' "printf '# guest %s: seed.iso -- %s/%s, gateway %s, hostkey %s\\n' '$1' '${addr%/*}' '${addr#*/}' '$gw' $(sq "$hk") >&2"
}

#@help ___session_create_rdp1
# @command session create rdp <guest>
# @summary The desktop session of a Windows guest: the guest has a record; then the script that opens remote desktop to <guest>.VM_BAKE_GUEST_DOMAIN with VM_BAKE_RDP_CLIENT as the invoking user (the password is the user's own: C:\ProgramData\vmbake\password-<user> after the bake, read over ssh; net user <user> * changes it), the server's certificate taken on first sight, the window resizable, the clipboard shared. Printed, not run: keep it where you like
# @group   session
# @example vm-bake session create rdp raetia > ~/bin/raetia-desktop
# @see     session create ssh
# @see     session create console
# @see     image make windows
#@end
___session_create_rdp1() {
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" guest check record $(sq "$1")"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" session check protocol $(sq "$1") rdp"
	printf '%s\n' "\"\$VM_BAKE_CONTEXT_SCRIPT\" session script rdp $(sq "$1")"
}

#@help _session_script_rdp1
# @command session script rdp <guest>
# @summary Display terminal: the remote desktop client script for the guest -- exec VM_BAKE_RDP_CLIENT /v:<guest>.VM_BAKE_GUEST_DOMAIN /u:<user> /cert:tofu /dynamic-resolution +clipboard, further arguments passed on
# @group   session
# @internal
# @see     session create rdp
# @env     VM_BAKE_RDP_CLIENT  the remote desktop client on the host (xfreerdp3 of net/freerdp3)
# @env     VM_BAKE_GUEST_DOMAIN  the domain the guest's name lives in
#@end
_session_script_rdp1() {
	printf '%s\n' '#!/bin/sh' "# vm-bake session rdp: guest $1 (session create rdp $1), the desktop over $VM_BAKE_RDP_CLIENT -- the password is the user's own (C:\\ProgramData\\vmbake\\password-<user> after the bake, net user <user> * to change it)"
	printf '%s\n' "exec $VM_BAKE_RDP_CLIENT /v:'$1.$VM_BAKE_GUEST_DOMAIN' /u:'$VM_BAKE_OWNER' /cert:tofu /dynamic-resolution +clipboard \"\$@\""
}
