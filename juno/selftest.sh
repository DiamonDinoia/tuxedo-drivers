#!/bin/bash
# juno/selftest.sh -- host-only checks, no EC access, no root. Usage: make test
#   flexicharger  src/clevo_keyboard.h flexicharger code against a fake EC
#                 (juno/flexicharger-test.c), built with ASan/UBSan
#   provenance    dkms.conf names the release in package.yml of juno/BASE-REF,
#                 and that commit is the one the fork's patches sit on
#   build         make -C build -j2, run from outside the tree, of the module
#                 trio against KDIR (default: running kernel) exits 0 with no
#                 warning line; kbuild's "compiler differs" note is host
#                 state, filtered and printed
set -uo pipefail
REPO=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
RC=0

H=$REPO/src/clevo_keyboard.h
{
	sed -n '/^int clevo_evaluate_method2(/,/^EXPORT_SYMBOL(clevo_evaluate_method);/p' "$H"
	sed -n '/^static u8 clevo_legacy_flexicharger_start_values/,/^static struct acpi_battery_hook battery_hook/p' "$H" | sed '$d'
} >"$T/flexicharger-extract.h"
if gcc -std=gnu11 -Wall -Werror -g -fsanitize=address,undefined -fno-sanitize-recover=all \
	-I"$T" -o "$T/flexicharger-test" "$REPO/juno/flexicharger-test.c" &&
	"$T/flexicharger-test"; then
	echo "CHECK flexicharger PASS"
else
	echo "CHECK flexicharger FAIL"
	RC=1
fi

ver=$(sed -n 's/^PACKAGE_VERSION=\(.*\)+diamon[0-9]*$/\1/p' "$REPO/dkms.conf")
base=$(cat "$REPO/juno/BASE-REF")
up=$(git -C "$REPO" show "$base:package.yml" | sed -n 's/^  - version: "\(.*\)"/\1/p' | head -1)
# The first fork patch deletes package.yml, so its parent is the real base.
real=$(git -C "$REPO" rev-parse -q --verify "$(git -C "$REPO" log -1 --format=%H --diff-filter=D HEAD -- package.yml)^")
bad=
if [ -z "$up" ]; then
	bad="no version in package.yml of juno/BASE-REF '$base'"
elif [ -z "$ver" ]; then
	bad="dkms.conf PACKAGE_VERSION is not <version>+diamonN"
elif [ "$ver" != "$up" ]; then
	bad="dkms.conf has $ver, package.yml of juno/BASE-REF has $up"
elif [ -z "$real" ] || [ "$real" != "$base" ]; then
	bad="juno/BASE-REF has '$base', the fork's patches sit on '$real'"
fi
if [ -z "$bad" ]; then
	echo "CHECK provenance PASS ($ver is $base)"
else
	echo "CHECK provenance FAIL ($bad)"
	RC=1
fi

mkdir "$T/build"
cp -r "$REPO/Makefile" "$REPO/src" "$T/build/"
find "$T/build/src" \( -name '*.ko' -o -name '*.o' -o -name '*.mod*' -o -name '.*.cmd' \) -delete
(cd "$T" && env -u MAKEFLAGS -u MFLAGS -u MAKELEVEL make -C build -j2) >"$T/build.log" 2>&1
st=$?
for m in clevo_keyboard clevo_wmi clevo_acpi; do
	[ -f "$T/build/src/$m.ko" ] || st="$st, missing $m.ko"
done
grep -A2 'warning: the compiler differs' "$T/build.log" | sed 's/^/  filtered: /'
warn=$(grep 'warning' "$T/build.log" | grep -v 'warning: the compiler differs')
if [ "$st" = 0 ] && [ -z "$warn" ]; then
	echo "CHECK build PASS (exit 0, clevo_keyboard/clevo_wmi/clevo_acpi .ko, no warnings)"
else
	echo "CHECK build FAIL (exit $st)"
	cat "$T/build.log"
	RC=1
fi

exit $RC
