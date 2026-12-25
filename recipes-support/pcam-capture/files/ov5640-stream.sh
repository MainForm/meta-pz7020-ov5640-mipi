#!/bin/sh
# Stream the tested OV5640 720p and 1080p profiles to the receiver's UDP port 5000.
set -eu
host=${1:?Usage: ov5640-stream.sh PC_IP [720p30|1080p30] [quality]}
shift
case ${1:-} in
    1080p30|1080p) w=1920 h=1080 blank=24 gain=64; shift ;;
    720p30|720p) w=1280 h=720 blank=405 gain=96; shift ;;
    *) w=1280 h=720 blank=405 gain=96 ;;
esac
[ "$#" -le 1 ] || exit 2
quality=${1:-50}
case "$quality" in ''|*[!0-9]*) exit 2 ;; esac
[ "$quality" -le 100 ] || exit 2
fail() { echo "$*" >&2; exit 1; }
for element in v4l2src queue videoconvert jpegenc rtpjpegpay udpsink; do
    gst-inspect-1.0 "$element" >/dev/null || fail "Missing $element"
done
pm=/sys/bus/i2c/devices/0-003c/power
[ "$(cat "$pm/control")" = auto ] || fail "Unexpected runtime PM setting"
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
sleep 2
[ "$(cat "$pm/runtime_status")" = suspended ] || fail "Stop streaming first"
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
# Patched images program the sensor in the kernel during stream-on.
# The existing EDF image installs this command as a marker for the patched kernel.
if ! command -v pcam-capture >/dev/null 2>&1; then
    # Keep runtime PM on until gst-launch stops. Run this branch as root
    # so cleanup does not depend on a cached sudo credential.
    [ "$(id -u)" = 0 ] || fail "Run sudo sh ov5640-stream.sh $host"
    power() { echo "$1" > "$pm/control"; }
    readreg() { i2ctransfer -f -y 0 w2@0x3c "$1" "$2" "r$3"; }
    trap 'power auto' EXIT
    trap 'exit 1' INT TERM HUP
    power on
    [ "$(readreg 0x30 0x0a 2)" = "0x56 0x40" ] || fail "Chip ID mismatch"
    if [ "$h" = 1080 ]; then
        [ "$(readreg 0x30 0x34 4)" = "0x18 0x12 0x94 0x13" ] || fail "Unexpected 1080p PLL"
        [ "$(readreg 0x36 0x18 1)" = "0x04" ] || fail "Unexpected sensor mode"
        i2ctransfer -f -y 0 w3@0x3c 0x36 0x18 0x00
        [ "$(readreg 0x36 0x18 1)" = "0x00" ] || fail "Readback failed"
    else
        [ "$(readreg 0x30 0x34 4)" = "0x18 0x12 0x7c 0x13" ] || fail "Unexpected 720p PLL"
        i2ctransfer -f -y 0 w4@0x3c 0x30 0x35 0x22 0xd8
        i2ctransfer -f -y 0 w3@0x3c 0x48 0x37 0x11
        [ "$(readreg 0x30 0x35 2)" = "0x22 0xd8" ] &&
            [ "$(readreg 0x48 0x37 1)" = "0x11" ] || fail "Readback failed"
    fi
fi
gst-launch-1.0 -e -v v4l2src device="$video" io-mode=mmap do-timestamp=true ! \
    video/x-raw,format=NV12,width=$w,height=$h,framerate=30/1 ! \
    queue max-size-buffers=2 max-size-bytes=0 max-size-time=0 leaky=downstream ! \
    videoconvert ! video/x-raw,format=I420 ! jpegenc quality="$quality" ! \
    rtpjpegpay pt=26 mtu=1400 ! udpsink host="$host" port=5000 sync=false async=false
