#!/bin/sh
# One device behind a firewall that lets nobody in, as Windows has it until told
# otherwise: only answers to what it sent itself may enter. The other must still
# be able to send it a file. Linux only, needs no root, but `nft`.
#
#   tool/one_way.sh <ks program> <file>
#   tool/one_way.sh build/ks/bundle/bin/ks movie.mkv
set -e
if [ "$1" != "--inside" ]; then
  exec unshare --user --map-root-user --net --mount "$0" --inside \
    "$(realpath "$1")" "$(realpath "$2")"
fi
ks=$2 file=$3
work=$(mktemp -d "${KS_WORK:-$(dirname "$file")}/one.XXXX")
trap 'status=$?; kill $receiver $other 2>/dev/null; rm -rf "$work"; exit $status' EXIT

ip link set lo up
unshare --net sleep 100000 & other=$!
sleep 0.3
ip link add wlan0 type veth peer name wlan0 netns $other
ip addr add 192.168.77.1/24 brd + dev wlan0; ip link set wlan0 up
there() { nsenter --net=/proc/$other/ns/net "$@"; }
there ip link set lo up
there ip addr add 192.168.77.2/24 brd + dev wlan0; there ip link set wlan0 up
there "$(command -v nft || echo /usr/sbin/nft)" -f - <<'R'
table inet wall {
  chain in {
    type filter hook input priority 0; policy drop;
    iifname "lo" accept
    ct state established,related accept
  }
}
R

mkdir "$work/in"
there "$ks" receive --state "$work/b" --to "$work/in" --name Kofi --yes --once > "$work/receiver.log" 2>&1 & receiver=$!
sleep 3
id=$("$ks" nearby --state "$work/a" --name Ama | awk '/Kofi/ {print $1}')
[ -n "$id" ] || { echo "the sender does not see the receiver"; exit 1; }
"$ks" send "$id" "$file" --state "$work/a" --name Ama --yes
wait $receiver || true
cmp "$file" "$work/in/$(basename "$file")" && echo "arrived identical"
