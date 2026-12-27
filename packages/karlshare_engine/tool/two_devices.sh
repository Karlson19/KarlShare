#!/bin/sh
# Two KarlShare devices on one laptop, each with its own network, joined by a
# link that behaves like Wi-Fi. Linux only, needs no root.
#
#   tool/two_devices.sh <ks program> <file> [speed] [delay] [loss]
#   tool/two_devices.sh build/ks/bundle/bin/ks movie.mkv 600mbit 2ms 0.05%
#
# The sender finds the receiver by itself, so this tests discovery too.
set -e
if [ "$1" != "--inside" ]; then
  exec unshare --user --map-root-user --net --mount "$0" --inside \
    "$(realpath "$1")" "$(realpath "$2")" "${3:-600mbit}" "${4:-2ms}" "${5:-0.05%}"
fi
ks=$2 file=$3 speed=$4 delay=$5 loss=$6
work=$(mktemp -d "${KS_WORK:-$(dirname "$file")}/two.XXXX")
trap 'status=$?; kill $receiver $other 2>/dev/null; rm -rf "$work"; exit $status' EXIT

ip link set lo up
unshare --net sleep 100000 & other=$!
sleep 0.3
ip link add wlan0 type veth peer name wlan0 netns $other
ip addr add 192.168.77.1/24 brd + dev wlan0; ip link set wlan0 up
there() { nsenter --net=/proc/$other/ns/net "$@"; }
there ip link set lo up
there ip addr add 192.168.77.2/24 brd + dev wlan0; there ip link set wlan0 up
shape() { "$@" tc qdisc add dev wlan0 root netem rate "$speed" delay "$delay" loss "$loss" limit 4000; }
shape env; shape there

mkdir "$work/in"
there "$ks" receive --state "$work/b" --to "$work/in" --name Kofi --yes --once > "$work/receiver.log" 2>&1 & receiver=$!
sleep 1.5
"$ks" nearby --state "$work/a" --name Ama | tee "$work/nearby"
id=$(awk '/Kofi/ {print $1}' "$work/nearby")
[ -n "$id" ] || { echo "not found"; cat "$work/receiver.log"; exit 1; }
"$ks" send "$id" "$file" --state "$work/a" --name Ama --yes
wait $receiver || true
tail -n 1 "$work/receiver.log"
cmp "$file" "$work/in/$(basename "$file")" && echo identical
