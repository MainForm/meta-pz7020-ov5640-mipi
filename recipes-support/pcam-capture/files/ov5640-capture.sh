#!/bin/sh
# Requires the PZ7020 OV5640 kernel patch and loaded PL overlay.
set -eu
mode=${1:-1080p30}
case "$mode" in
    720p30|720|bars) w=1280 h=720 blank=405 gain=96 ;;
    1080p30|1080) w=1920 h=1080 blank=24 gain=64 ;;
    *) echo "Usage: $0 [720p30|1080p30|bars] [output.nv12]" >&2; exit 2 ;;
esac
out=${2:-ov5640-$mode.nv12}
fail() { echo "$*" >&2; exit 1; }
[ ! -e "$out" ] || fail "$out already exists"
[ -c /dev/media0 ] || fail "Missing /dev/media0. Check the PL overlay and camera drivers."
graph=$(media-ctl -d /dev/media0 -p)
# Entity IDs and /dev/v4l-subdevN change when the converter is enumerated.
entity() {
    printf '%s\n' "$graph" | awk -v prefix="$1" '
        /entity [0-9]+: / {
            sub(/^.*entity [0-9]+: /,""); sub(/ \([0-9]+ pad.*/,"")
            if (index($0,prefix)==1) { name=$0; count++ }
        }
        END { if (count!=1) exit 1; print name }
    ' || fail "Missing or ambiguous entity $1"
}
camera=$(entity "ov5640 0-003c")
csi=$(entity "43c00000.")
demo=$(entity "43c10000.")
gamma=$(entity "43c30000.")
csc=$(entity "43c40000.")
scaler=$(entity "43c80000.")
capture=$(entity "vcap_v_proc_ss_scaler output 0")
node() { media-ctl -d /dev/media0 -e "$1"; }
camera_dev=$(node "$camera")
gamma_dev=$(node "$gamma")
csc_dev=$(node "$csc")
video=$(node "$capture")
next_pad0() {
    printf '%s\n' "$graph" | awk -v from="$1" '
        /entity [0-9]+: / {
            sub(/^.*entity [0-9]+: /,""); sub(/ \([0-9]+ pad.*/,"")
            active=($0==from)
        }
        active && /-> ".*":0 .*ENABLED/ { split($0,parts,/"/); next_name=parts[2]; count++ }
        END { if (count!=1) exit 1; print next_name }
    ' || fail "Check links from $1"
}
bridge=$(next_pad0 "$demo")
if [ "$bridge" != "$gamma" ]; then
    [ "$(next_pad0 "$bridge")" = "$gamma" ] || fail "Unexpected Demosaic to Gamma path"
fi
pad() { media-ctl -d /dev/media0 -V "\"$1\":$2 [fmt:$3/${w}x${h} field:none]"; }
rgb=RBG888_1X24
pad "$camera" 0 SBGGR8_1X8
pad "$csi" 0 SBGGR8_1X8
# Keep the CSI source and Demosaic in RGGB. The PL swaps red and blue once.
pad "$demo" 0 SRGGB8_1X8
pad "$demo" 1 "$rgb"
if [ "$bridge" != "$gamma" ]; then
    pad "$bridge" 0 "$rgb"
    pad "$bridge" 1 "$rgb"
fi
pad "$gamma" 0 "$rgb"
pad "$gamma" 1 "$rgb"
pad "$csc" 0 "$rgb"
pad "$csc" 1 VUY8_1X24
pad "$scaler" 0 VUY8_1X24
pad "$scaler" 1 VYYUYY8_1X24
sensor() { v4l2-ctl -d "$camera_dev" -c "$1"; }
sensor test_pattern=0,auto_exposure=1,gain_automatic=0
sensor vertical_blanking=$blank
sensor exposure=800,analogue_gain=$gain
v4l2-ctl -d "$gamma_dev" -c red_gamma_correction_1_0_1_10=5,green_gamma_correction_1_0_1_1=5,blue_gamma_correction_1_0_1_10=5
v4l2-ctl -d "$csc_dev" -c csc_brightness=60,csc_contrast=47
if [ "$mode" = bars ]; then
    trap 'sensor test_pattern=0' EXIT
    sensor test_pattern=1
fi
timeout 15 v4l2-ctl -d "$video" --set-fmt-video="width=$w,height=$h,pixelformat=NV12,bytesperline=$w" \
    --stream-mmap=4 --stream-poll --stream-skip=120 --stream-count=1 --stream-to="$out"
[ "$(wc -c < "$out")" -eq "$((w*h*3/2))" ] || fail "Unexpected frame length"
wc -c "$out"
