#!/bin/bash

set -ex

cd "$(dirname "$0")"

. ./common.sh

rm -rf "$TESTS_DIR/out/genkey" "$TESTS_DIR/out/genkey-"[0-9]
"$MKSWU" --config-dir "$TESTS_DIR/out/genkey" --genkey --cn test --plain

cp -a "$TESTS_DIR/out/genkey" "$TESTS_DIR/out/genkey-1"
echo y | "$MKSWU" --config-dir "$TESTS_DIR/out/genkey-1" --genkey --cn test --plain --config-add multisig_installnew
(
	CONFIG_DIR="$TESTS_DIR/out/genkey-1"
	. ../mkswu.conf.defaults
	. "$CONFIG_DIR/mkswu.conf"
	[ "$UPDATE_CERTS" = "$CONFIG_DIR/swupdate-2.pem" ] || error "bad UPDATE_CERTS: $UPDATE_CERTS"
	[ "$PUBKEY" = "$CONFIG_DIR/swupdate.pem,$CONFIG_DIR/swupdate-2.pem" ] || error "bad PUBKEY: $PUBKEY"
	[ "$PRIVKEY" = "$CONFIG_DIR/swupdate.key,$CONFIG_DIR/swupdate-2.key" ] || error "bad PRIVKEY: $PRIVKEY"
) || error "genkey multisig_installnew test failed"

cp -a "$TESTS_DIR/out/genkey" "$TESTS_DIR/out/genkey-2"
echo y | "$MKSWU" --config-dir "$TESTS_DIR/out/genkey-2" --genkey --cn test --plain --config-add oldsig_installnew
(
	CONFIG_DIR="$TESTS_DIR/out/genkey-2"
	. ../mkswu.conf.defaults
	. "$CONFIG_DIR/mkswu.conf"
	[ "$UPDATE_CERTS" = "$CONFIG_DIR/swupdate-2.pem" ] || error "bad UPDATE_CERTS: $UPDATE_CERTS"
	[ "$PUBKEY" = "$CONFIG_DIR/swupdate.pem" ] || error "bad PUBKEY: $PUBKEY"
	[ "$PRIVKEY" = "$CONFIG_DIR/swupdate.key" ] || error "bad PRIVKEY: $PRIVKEY"
) || error "genkey oldsig_installnew test failed"

cp -a "$TESTS_DIR/out/genkey" "$TESTS_DIR/out/genkey-3"
echo y | "$MKSWU" --config-dir "$TESTS_DIR/out/genkey-3" --genkey --cn test --plain --config-add oldsig_installboth
(
	CONFIG_DIR="$TESTS_DIR/out/genkey-3"
	. ../mkswu.conf.defaults
	. "$CONFIG_DIR/mkswu.conf"
	[ "$UPDATE_CERTS" = "$CONFIG_DIR/swupdate.pem,$CONFIG_DIR/swupdate-2.pem" ] || error "bad UPDATE_CERTS: $UPDATE_CERTS"
	[ "$PUBKEY" = "$CONFIG_DIR/swupdate.pem" ] || error "bad PUBKEY: $PUBKEY"
	[ "$PRIVKEY" = "$CONFIG_DIR/swupdate.key" ] || error "bad PRIVKEY: $PRIVKEY"
) || error "genkey oldsig_installboth test failed"

cp -a "$TESTS_DIR/out/genkey-1" "$TESTS_DIR/out/genkey-4"
echo y | "$MKSWU" --config-dir "$TESTS_DIR/out/genkey-4" --genkey --cn test --plain --config-add multisig_installnew
(
	CONFIG_DIR="$TESTS_DIR/out/genkey-4"
	. ../mkswu.conf.defaults
	. "$CONFIG_DIR/mkswu.conf"
	[ "$UPDATE_CERTS" = "$CONFIG_DIR/swupdate-3.pem" ] || error "bad UPDATE_CERTS: $UPDATE_CERTS"
	[ "$PUBKEY" = "$CONFIG_DIR/swupdate.pem,$CONFIG_DIR/swupdate-2.pem,$CONFIG_DIR/swupdate-3.pem" ] || error "bad PUBKEY: $PUBKEY"
	[ "$PRIVKEY" = "$CONFIG_DIR/swupdate.key,$CONFIG_DIR/swupdate-2.key,$CONFIG_DIR/swupdate-3.key" ] || error "bad PRIVKEY: $PRIVKEY"
) || error "genkey multisig_installnew (repeat) test failed"

cp -a "$TESTS_DIR/out/genkey-1" "$TESTS_DIR/out/genkey-5"
echo y | "$MKSWU" --config-dir "$TESTS_DIR/out/genkey-5" --genkey --cn test --plain --config-add oldsig_installboth
(
	CONFIG_DIR="$TESTS_DIR/out/genkey-5"
	. ../mkswu.conf.defaults
	. "$CONFIG_DIR/mkswu.conf"
	[ "$UPDATE_CERTS" = "$CONFIG_DIR/swupdate.pem,$CONFIG_DIR/swupdate-2.pem,$CONFIG_DIR/swupdate-3.pem" ] || error "bad UPDATE_CERTS: $UPDATE_CERTS"
	[ "$PUBKEY" = "$CONFIG_DIR/swupdate.pem,$CONFIG_DIR/swupdate-2.pem" ] || error "bad PUBKEY: $PUBKEY"
	[ "$PRIVKEY" = "$CONFIG_DIR/swupdate.key,$CONFIG_DIR/swupdate-2.key" ] || error "bad PRIVKEY: $PRIVKEY"
) || error "genkey multisig_installnew + oldsig_installboth test failed"
