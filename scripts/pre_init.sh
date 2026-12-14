probe_current() {
	rootdev=$(swupdate -g)

	[ "${rootdev#mmcblk}" = "$rootdev" ] || rootdev="/dev/$rootdev"
	[ -e "$rootdev" ] || rootdev="$(findfs "$rootdev")"
	[ -e "$rootdev" ] || error "Could not find what partition linux booted from to guess what to flash"

	if [ "${rootdev##*[a-z]}" = "1" ]; then
		ab=1
	else
		ab=0
	fi
	partdev="${rootdev%[0-9]}"
	rootdev="$partdev"
	[ "${partdev#/dev/mmcblk}" = "$partdev" ] \
		|| rootdev="${partdev%p}"
}

init_vars() {
	local debug
	# override from sw-description
	debug=$(awk '/DEBUG_FLASH_DEV/ { print $NF }' "$SWDESC")
	if [ -n "$debug" ]; then
		rootdev="$debug"
		partdev="$rootdev"
		[ "${partdev#/dev/mmcblk}" = "$partdev" ] \
			|| partdev="${rootdev}p"
	fi
	debug=$(awk '/DEBUG_FLASH_AB/ { print $NF }' "$SWDESC")
	[ -n "$debug" ] && ab="$debug"

	if [ -z "$rootdev" ] || [ -z "$ab" ]; then
		probe_current
	fi

	# non-fatal if not present
	board=$(awk '{print $1; exit}' /etc/hwrevision 2>/dev/null)
}

init_vars_update() {
	if needs_update base_os; then
		update_rootfs=baseos
	elif needs_update_regex "extra_os.*" \
	    || [ -n "$(mkswu_var CONTAINER_CLEAR)" ]; then
		update_rootfs=1
	fi
	if update_rootfs || needs_update boot; then
		needs_reboot=1
	fi
	set_post_action
	if [ "$post_action" != "container" ]; then
		needs_reboot=1
	fi
	if [ -e "/etc/fw_env.config" ] \
	    && fw_printenv upgrade_available | grep -qxE 'upgrade_available=[012]'; then
		upgrade_available=1
	fi
}

save_vars() {
	printf "%s\n" "$rootdev" > "$MKSWU_TMP/rootdev" \
		&& printf "%s\n" "$ab" > "$MKSWU_TMP/ab" \
		|| error "Could not save local variables"
	if needs_reboot; then
		touch "$MKSWU_TMP/needs_reboot" \
			|| error "Could not save need to reboot variable"
	fi
	if update_rootfs; then
		echo "$update_rootfs" > "$MKSWU_TMP/update_rootfs" \
			|| error "Could not save rootfs update variable"
	fi
}

fail_atmark_new_container() {
	local component
	# for tests
	local CONTAINER_CONF_DIR="${CONTAINER_CONF_DIR:-/etc/atmark/containers}"

	# Only check updates signed with atmark keys (atmark-2, atmark-4)
	# The binary public key is embedded in .sig (ASN1)
	local ATMARK_KEYS="3056301006072a8648ce3d020106052b8104000a0342000446444fe5e4d70531bbeb48049817c2073e1f5b261f531ddafac6321dee2e735b103766dabf17da065266c86238318fcf92387914355c75d65f8a5e79d9652859
3076301006072a8648ce3d020106052b8104002203620004c9707ab42cf1eee6fb3a81318aa79d0372ed8e45ca80cac56cdf47ff530004d2c5745fc8449da664d3807f519911723dd1a337befe570911e79d577175ecababdc5ff688cae9cbc21bd0657d90b50ec1ac52355d18b4c2e48710bca52aad76f8"
	xxd -p "$SWDESC.sig" | tr -d '\n' \
			| grep -qF "$ATMARK_KEYS" \
		|| return 0

	# we're clearing containers, so nothing to check
	[ -n "$(mkswu_var CONTAINER_CLEAR)" ] && return

	# atmark-vetted update: safe to install even if user applications are setup
	[ -n "$(mkswu_var ATMARK_PROD_UPDATE)" ] && return

	# [2026/01] temporarily keep for backwards compability with older SWUs:
	# base_os updates are allowed.
	[ -n "$(get_version base_os present)" ] && return

	# simple update? check if first version of swu had already been installed
	read -r component _ < "$MKSWU_TMP/sw-versions.present"
	[ -n "$(get_version "$component" old)" ] && return

	# We're installing a new container: only allow if no other container
	# is present
	if stat "$CONTAINER_CONF_DIR/"*.conf >/dev/null 2>/dev/null; then
		error "Refusing to install a new container from atmark official images" \
			"Please remove existing containers first with 'abos-ctrl container-clear'"
	fi
}

skip_atmark_kernel_version() {
	local reason="$1"
	shift

	# if doing a chained update that already started, and the linux SWU is in swupdate.watch,
	# comment it out.
	if [ "$SWUPDATE_CHAIN_STARTED" ]; then
		local baseos_linux
		baseos_linux=$(sed -n -e 's@^http.*/\(baseos-[^-]*-linux.*swu\)@\1@p' /target/etc/swupdate.watch)
		if [ -n "$baseos_linux" ]; then
			sed -i -e 's@http.*/baseos-[^-]*-linux.*swu@# &@' /target/etc/swupdate.watch \
				|| error "Could not remove $baseos_linux from swupdate.watch"
			info "$baseos_linux was commented out of /etc/swupdate.watch" \
				"to save bandwidth"
		fi
	fi

	local old_kver replace
	old_kver=$(get_version extra_os.kernel old)
	if [ -n "$old_kver" ]; then
		replace="s/^extra_os.kernel .*/extra_os.kernel $old_kver/"
	else
		replace="/^extra_os.kernel /d"
	fi
	sed -i -e "$replace" "$MKSWU_TMP/sw-versions.merged" \
		|| error "Could not restore sw-versions.merged"
	info "Linux kernel install skipped: $reason" "$@"
}

check_atmark_kernel_version() {
	# This checks kernel is installable early on to allow falling back to
	# nothing to do.
	# Only check atmark kernel updates.
	[ -z "$(mkswu_var ATMARK_PROD_KERNEL_UPDATE)" ] && return

	local swu_kver installed_kver
	swu_kver=$(get_version extra_os.kernel present)

	if device-info --is-secure secureboot 2>/dev/null; then
		skip_atmark_kernel_version "secureboot is enabled"
		return
	fi

	local mod=/target/lib/modules/
	# for combined SWU there is no /target yet
	[ -e /target/lib ] || mod=/lib/modules
	for installed_kver in "$mod"/[0-9]*; do :; done
	if [ -d "$installed_kver" ]; then
		installed_kver="${installed_kver#"$mod/"}"
	else
		echo "No modules installed? Could not detect previous kernel version, falling back to uname"
		installed_kver="$(uname -r)"
	fi

	# Major kernel upgrade must consider /opt/firmware (which might exist but not
	# be used when this is installed), refuse even if we could try to update firmware
	# as well out-of-band... (protecting from denial of service > ease of use here)
	local kmajor="${swu_kver%.*-*}"
	if ! [ -e /lib/modules/abos_kernel_upgrade_major ] \
	    && ! echo "$installed_kver" | grep -qE "^$kmajor"; then
		skip_atmark_kernel_version "trying to install a $kmajor kernel on $installed_kver" \
			"switch kernel[1] or create /lib/modules/abos_kernel_upgrade_major" \
			"[1] https://armadillo.atmark-techno.com/howto/abos-kernel-upgrade"
		return
	fi


	# Only install as an upgrade from an atmark kernel
	# We can't rely on apk here (files get copied on update without metadata), so rely on uname:
	# atmark kernels version get set in APKBUILD to `x.y.z-$pkgrel-$flavor` e.g. `5.10.266-0-at`,
	# whereas kernels built manually will have x.y.z-at0 (since 5.10.236-r2, just 'x.y.z' before)
	# (or 5.10.276-cip81-0-at vs 5.10.276-cip81-at0)
	if ! [ -e /lib/modules/abos_kernel_upgrade_non_at ] \
	    && ! echo "$installed_kver" | grep -qE '^[0-9]+\.[0-9]+\.[0-9]+(-cip[0-9]*)?-[0-9]+-at$'; then
		skip_atmark_kernel_version "it does not look like you are using an official kernel ($installed_kver)," \
			"run abos-ctrl restore-kernel or create /lib/modules/abos_kernel_upgrade_non_at"
		return
	fi

	# This marker is checked by linux updates: this ensures kernel is not installed
	# if we decided to skip here (necessary with userspace+kernel archive combined SWUs),
	# and also serves as a double-check mkswu & release scripts are in sync
	touch "$MKSWU_TMP/linux_install_allowed"
}

fail_redundant_update() {
	# if no version changed, clean up and fail script to avoid
	# downloading the rest of the image
	if [ -z "$(mkswu_var FORCE_VERSION)" ]; then
		if check_nothing_to_do; then
			NOTHING_TO_DO=1 \
				error "Nothing to do -- failing on purpose to save bandwidth"
		fi
		# also check B-side unless SW_ALLOW_ROLLBACK is set
		local dev="${partdev#/dev/}$((ab+1))"
		if [ -z "$SW_ALLOW_ROLLBACK" ] \
		    && [ -n "$upgrade_available" ] \
		    && cmp -s "/var/log/swupdate/sw-versions-$dev" "$MKSWU_TMP/sw-versions.merged"; then
			error "Update looks like it already had been installed but rolled back, failing on purpose." \
				"Set SW_ALLOW_ROLLBACK=1 environment variable to force installing anyway."
		fi
	fi
}

init_fail_command() {
	local action fail_file="$TMPDIR/.swupdate_post_fail_action.$PPID"

	if [ -e "$fail_file" ]; then
		echo "previous NOTIFY_FAIL script $fail_file was still here, bug?"
		rm -f "$fail_file"
	fi

	# Older swupdate did not provide any generic way of executing a
	# command after swupdate failure, or when it is over. . .
	# - for old swupdate, it will remove the scripts dir and we can
	# watch this here: if $fail_file still exists this was a failure
	# and we should run it.
	# - for newer swupdate, cleanup.sh will be run immediately on
	# failure; so we can skip this.
	# SWUPDATE_VERSION was first added in 2023.12, so don't bother
	# checking value.
	if [ -n "$SWUPDATE_VERSION" ]; then
		return
	fi

	action="$(mkswu_var NOTIFY_FAIL_CMD)"
	[ -z "$action" ] && return

	(
		umask 0077
		tmpfile=$(mktemp "$fail_file.XXXXXX") \
			&& echo "$action" > "$tmpfile" \
			&& mv "$tmpfile" "$fail_file"
	) || error "Could not record NOTIFY_FAIL command"

	(
		# inotifyd exits when it cannot watch anymore, but
		# we need to chdir out of it first...
		cd / || exit
		inotifyd - "$TMPDIR/scripts-mkswu":x >/dev/null || exit
		[ -e "$fail_file" ] || exit 0
		if [ "$(stat -c "%u.%a" "$fail_file")" != 0.600 ]; then
			warning "NOTIFY FAIL script was not root owned/0600! refusing to run it"
		else
			sh "$fail_file"
		fi
		rm -f "$fail_file"
	) &
}

init_really_starting() {
	# if we got here we're really updating:
	# - mark the other partition as unbootable for rollback
	# - mark update as started in MKSWU_TMP (for cleanup)
	# - handle a fail command if there is one (older swupdate only)
	# - signal we're starting an update if instructed
	if [ -e "/etc/fw_env.config" ]; then
		local no_upgrade_available=00
		# older ABOS ? supported from 3.22-at.5 (2025/9), cosmetic
		grep -q upgrade_available=00 /usr/libexec/abos-ctrl/status.sh 2>/dev/null \
			|| no_upgrade_available=''
		fw_setenv_nowarn upgrade_available $no_upgrade_available
		case "$?" in
		0) ;; # ok
		243)
			# -EBADF usually means it tried to access default environment
			# This should normally never happen, but if the boot partition got
			# wiped out we should not leave swupdate unusable so try harder
			# to provide default env.
			grep -qE '^bootcmd=' /boot/uboot_env.d/* 2>/dev/null \
				|| error "Could not set u-boot environment variable and no default was provided, refusing to run"
			info "Could not set u-boot environment variable without defaults, retrying with a default file"
			cat /boot/uboot_env.d/* \
				| fw_setenv_nowarn --defenv - upgrade_available $no_upgrade_available \
				|| error "Could not set u-boot environment variable, refusing to run"
			;;
		*)
			error "Could not set u-boot environment variable, refusing to run"
		esac
	fi

	touch "$MKSWU_TMP/update_started"
	log_status "UPDATE_STARTED"
	init_fail_command

	action="$(mkswu_var NOTIFY_STARTING_CMD)"
	( eval "$action"; ) || error "NOTIFY_STARTING_CMD failed"
}

# when run in installer environment we skip most of the scripts
pre_installer() {
	gen_newversion
	needs_update base_os && error "Cannot update base OS in installer"
	needs_update boot && error "Cannot update boot image in installer"
}

# for chained updates after the first one
pre_chained_update() {
	info "Processing chain $SWUPDATE_CHAIN_ID update $SWUPDATE_CHAIN_IDX / $SWUPDATE_CHAIN_COUNT"

	if [ -z "$SWUPDATE_CHAIN_STARTED" ]; then
		# chain not started yet -- setup normally
		echo "$SWUPDATE_CHAIN_ID" > "$MKSWU_TMP/swupdate_chain_id" \
			|| error "Could not write state file"
		return
	fi

	local old_id
	read -r old_id < "$MKSWU_TMP/swupdate_chain_id"
	[ "$old_id" = "$SWUPDATE_CHAIN_ID" ] \
		|| error "SWU chain id mismatch (expected $old_id, got $SWUPDATE_CHAIN_ID)"

	mountpoint -q /target \
		|| error "SWU chain but /target is not mounted"

	# sanity check: /target/etc/sw-versions must be the same as /etc/sw-versions
	# or swupdate will not install the correct software
	cmp -s /etc/sw-versions /target/etc/sw-versions \
		|| error "/etc/sw-versions does not match target's"

	gen_newversion
	if needs_update base_os || needs_update boot || [ -n "$(mkswu_var CONTAINER_CLEAR)" ]; then
		# we can't handle base_os or boot update mid-chain,
		# finish what we have now and this will be installed
		# after reboot
		local what
		if needs_update base_os; then
			what=base_os
		elif needs_update boot; then
			what=boot
		else
			what=CONTAINER_CLEAR
		fi
		info "$what update required mid SWU chain. Stopping chain here to continue after reboot"
		# This needs some fiddling to avoid bumping versions
		# with what we just get and post to not skip work...
		cp "$MKSWU_TMP/sw-versions.old" "$MKSWU_TMP/sw-versions.merged" \
			|| error "Failed cleanup"
		unset SWUPDATE_CHAIN_IDX SWUPDATE_CHAIN_COUNT
		exec "$SCRIPTSDIR/post.sh"
		exit 1
	fi
	init_vars_update
	fail_atmark_new_container
	check_atmark_kernel_version
	fail_redundant_update

	# chain update ok: skip rest of pre script
	info "Skipping pre ($SWUPDATE_CHAIN_IDX / $SWUPDATE_CHAIN_COUNT)"

	touch "$MKSWU_TMP/update_started"
	log_status "UPDATE_STARTED"

	if needs_reboot && ! [ -e "$MKSWU_TMP/needs_reboot" ]; then
		touch "$MKSWU_TMP/needs_reboot" \
			|| error "Could not save need to reboot variable"
		echo "needs_reboot enabled mid-chain"
	fi
	if update_rootfs && ! [ -e "$MKSWU_TMP/update_rootfs" ]; then
		# note: value must be 1 as base_os is only allowed on first update,
		# and there is no need to check for value change
		echo "$update_rootfs" > "$MKSWU_TMP/update_rootfs" \
			|| error "Could not save rootfs update variable"
		echo "update_rootfs enabled mid-chain"

		update_rootfs_timestamp
	fi

	exit 0
}

check_until() {
	local until_start until_end now

	until_start=$(mkswu_var UNTIL)

	# not set = ok
	[ -z "$until_start" ] && return

	# format: start_ts end_ts (in seconds since epoch)
	until_end="${until_start#* }"
	until_start="${until_start% *}"
	now=$(date +%s)

	[ "$now" -gt "$until_start" ] \
		|| error "This SWU cannot be installed before $(date -d @"$until_start") -- is clock synchronized?"
	[ "$now" -lt "$until_end" ] \
		|| error "This SWU cannot be installed after $(date -d @"$until_end")"
}

init() {
	lock_update

	check_until
	init_vars

	if [ -n "$SWUPDATE_FROM_INSTALLER" ]; then
		info "SWU pre install in installer"
		pre_installer
		exit 0
	fi
	if [ -n "$SWUPDATE_CHAIN_IDX" ]; then
		# this exits early if further setup is not needed
		pre_chained_update
	fi

	cleanup

	gen_newversion
	init_vars_update

	fail_atmark_new_container
	check_atmark_kernel_version
	fail_redundant_update
	printf "Using %s on boot %s. Reboot%s required.\n" "$rootdev" "$ab" \
		"$(needs_reboot || echo " not")"

	init_really_starting

	save_vars
}

[ -n "$TEST_SCRIPTS" ] && return

init
