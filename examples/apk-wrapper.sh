#!/bin/sh
# SPDX-License-Identifier: MIT

# wrapper to run apk-tool, extracted from https://github.com/alpinelinux/alpine-make-rootfs.git
ATMARK_OLD_SIGNING_KEY=atmark-601a0e69.rsa.pub
ATMARK_OLD_SIGNING_KEY2=atmark-62b116af.rsa.pub
ATMARK_NEW_SIGNING_KEY=atmark-6b1abd5a.rsa.pub
APK_KEYS="
$ATMARK_NEW_SIGNING_KEY:MIICIjANBgkqhkiG9w0BAQEFAAOCAg8AMIICCgKCAgEApYJ//EGP9yN7b1aXNBUfICl7EFmTPUTDQS00dr7XUGkjimSZyxJt8Du0VbyGA9xCENYM8EtJMmT/ImgLoSy+LZT0b3yStZV58maUOvss2ql0E5q3z+Nla7Sssuw8DmmQScks2zpFIHWG8UgFpDcxyqsaY8P+v9mwerZ+TzIzzQnQHbH7Jf7UeJNT/jEShEvRWIv3qKkc74UchQAA6Z4OCPykh1nvokGUVCYN21Mm9zrZacZTESUcg9CpJ6EUdVLmL7iDIlu4uXfrwRiNNoz04uV8cLoTApgdIp93REEUbL0lOdH8DgOdjpjbGm+fvKP9UoYA8n40LZfZM73pHFLw001u764T9wD/GIq9Bo8F3In07MvSHKKwizimePwQWKFMD3Ghd2sz4T3mBn/tK6RgRIq29hKru9uyJC5Ecb3XZxXfE5Oh93BAivIIXGxAQ8FbyT2MElI73DM8CKg70ZpD3J2lDIUq/Obhz5nlLdzLYGFvWAQmeJtHrjrLBL1E5TTQ/oeaFdXgMFO1uUxVQJjTQ3kdgzmcwWzgJfPKeiRLTV9ZTaWQNyL4c4DfuuMB6lfaQ4QRwBrgO26Tf3/q+7RAR6KzeIXV2GMz0nKkfa76/0EFhNb9+T99rEALeYVOZQVsqnGncox26eiofLbYjj9D1QBFLjfRExVG/x+kYrefpTECAwEAAQ==
"
: "${APK_REPOS:="https://download.atmark-techno.com/alpine/current/atmark"}"
: "${APK:=apk}"
: "${CACHE_DIR:="$HOME/.cache/mkswu"}"
# APK_ARCH default --arch value if passed in arguments, or $(apk --print-arch)
# APK_ROOT default $CACHE_DIR/apkroot_$APK_ARCH
: "${APK_TOOLS_URI:="https://gitlab.alpinelinux.org/api/v4/projects/5/packages/generic/v2.14.0/x86_64/apk.static"}"
: "${APK_TOOLS_SHA256:="1c65115a425d049590bec7c729c7fd88357fbb090a6fc8c31d834d7b0bc7d6f2"}"

dump_apk_keys() {
	local dest_dir="$1"
	local content file line

	mkdir -p "$dest_dir"
	for line in $APK_KEYS; do
		file=${line%%:*}
		content=${line#*:}

		printf -- "-----BEGIN PUBLIC KEY-----\n%s\n-----END PUBLIC KEY-----\n" \
			"$content" > "$dest_dir/$file"
	done
}

init_repo() {
	# TODO: this could check which REPOS are used and set keys appropriately
	# (e.g. old atmark keys if pointing at specific older version or alpine's keys
	# if pointing at alpine repos)

	# new root?
	if ! stat "$APK_ROOT/var/cache/apk/APKINDEX"* >/dev/null 2>&1; then
		echo "Initializing repo in $APK_ROOT"
		dump_apk_keys "$APK_ROOT/etc/apk/keys"
		echo "$APK_REPOS" > "$APK_ROOT/etc/apk/repositories"
		"$APK" --arch "$APK_ARCH" --root "$APK_ROOT" --initdb add
		return
	fi

	# Upgrade apk keys if old were present
	if ! [ -e "$APK_ROOT/etc/apk/keys/$ATMARK_NEW_SIGNING_KEY" ] \
	    && [ -e "$APK_ROOT/etc/apk/keys/$ATMARK_OLD_SIGNING_KEY" ]; then
		echo "Updating trusted keys in $APK_ROOT"
		dump_apk_keys "$APK_ROOT/etc/apk/keys"
		rm -f "$APK_ROOT/etc/apk/keys/$ATMARK_OLD_SIGNING_KEY" \
			"$APK_ROOT/etc/apk/keys/$ATMARK_OLD_SIGNING_KEY2"
	fi
}

curl_and_check() (
	local url="$1"
	local sha256="$2"
	local dest="${3:-.}"

	mkdir -p "$dest"
	cd "$dest" \
		&& curl -sSf -O "$url" \
		&& echo "$sha256  ${url##*/}" | sha256sum -c
)

find_or_get_apk() {
	command -v "$APK" >/dev/null && return
	APK="$CACHE_DIR/apk.static"
	command -v "$APK" >/dev/null && return
	echo "$APK not found, downloading static apk-tools"
	curl_and_check "$APK_TOOLS_URI" "$APK_TOOLS_SHA256" "${APK%/*}" || exit
	chmod +x "$APK" || exit
}

main() {
	local arg next="" set_arch=1
	find_or_get_apk

	if [ -z "$APK_ARCH" ]; then
		for arg in "$@"; do
			if [ -n "$next" ]; then
				APK_ARCH="$arg"
				next=""
				set_arch=""
				continue
			fi
			[ "$arg" = "--arch" ] && next=1
		done
		[ -n "$APK_ARCH" ] || APK_ARCH=$("$APK" --print-arch)
	fi
	[ -n "$APK_ROOT" ] || APK_ROOT="$CACHE_DIR/apkroot_$APK_ARCH"

	init_repo

	"$APK" ${set_arch:+--arch "$APK_ARCH"} --root "$APK_ROOT" "$@"
}

main "$@"
