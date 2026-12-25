#!/bin/sh
# PZ7020 StarLite, EDF 6.18.10. One-shot diagnostic for the tested camera graph.
# Run as the camera user, with other capture and sensor controls stopped.
set -eu
case ${1:-manual} in
    bars|manual|720|720p30) w=1280 h=720 blank=405 gain=96 ;;
    1080|1080p30) w=1920 h=1080 blank=24 gain=64 ;;
    *) echo "Usage: $0 [bars|manual|720|1080|720p30|1080p30] [output.nv12]" >&2; exit 2 ;;
esac
out=${2:-ov5640-${1:-manual}.nv12}
fail() { echo "$*" >&2; exit 1; }
[ ! -e "$out" ] || fail "$out already exists"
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
case ${1:-manual} in bars|manual) ;; *) sudo -v ;; esac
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
case ${1:-manual} in
    bars) sensor test_pattern=1; trap 'sensor test_pattern=0' EXIT ;;
    manual) : ;;
    *)
        power() { echo "$1" | sudo -n tee "$pm/control" >/dev/null; }
        readreg() { sudo -n i2ctransfer -f -y 0 w2@0x3c "$1" "$2" "r$3"; }
        trap 'power auto' EXIT
        trap 'exit 1' INT TERM HUP
        power on
        [ "$(readreg 0x30 0x0a 2)" = "0x56 0x40" ] || fail "Chip ID mismatch"
        case "$(readreg 0x30 0x34 4)" in
            '0x18 0x12 0x7c 0x13'|'0x18 0x12 0x94 0x13') ;;
            *) fail "Unexpected PLL defaults" ;;
        esac
        writecam() { sudo -n i2ctransfer -f -y 0 "$@"; }
        case ${1:-manual} in
            1080p30)
                # Keep EDF 592 Mb/s timing. OV5640 vertical-line workaround.
                [ "$(readreg 0x30 0x36 1)" = 0x94 ] || fail "Expected 1080p PLL"
                [ "$(readreg 0x36 0x18 1)" = 0x04 ] || fail "Unexpected sensor mode"
                writecam w3@0x3c 0x36 0x18 0x00
                [ "$(readreg 0x36 0x18 1)" = 0x00 ] || fail "Readback failed"
                ;;
            720p30)
                # 12 MHz / 3 * 216 / 2 = 432 Mb/s per lane.
                [ "$(readreg 0x30 0x36 1)" = 0x7c ] || fail "Expected 720p PLL"
                writecam w4@0x3c 0x30 0x35 0x22 0xd8
                writecam w3@0x3c 0x48 0x37 0x11
                [ "$(readreg 0x30 0x35 2)" = "0x22 0xd8" ] && [ "$(readreg 0x48 0x37 1)" = 0x11 ] || fail "Readback failed"
                ;;
            *)
                # Original lower-rate experiments.
                writecam w3@0x3c 0x30 0x36 0x6c
                writecam w3@0x3c 0x48 0x37 0x11
                [ "$(readreg 0x30 0x36 1)" = 0x6c ] && [ "$(readreg 0x48 0x37 1)" = 0x11 ] || fail "Readback failed"
                ;;
        esac
        ;;
esac
timeout 15 v4l2-ctl -d "$video" --set-fmt-video="width=$w,height=$h,pixelformat=NV12,bytesperline=$w" \
    --stream-mmap=4 --stream-poll --stream-skip=120 --stream-count=1 --stream-to="$out"
[ "$(wc -c < "$out")" -eq "$((w*h*3/2))" ] || fail "Unexpected frame length"
wc -c "$out"
