#!/bin/sh
set -eu
# Run on EDF after loading the matching PL firmware and overlay.
case ${1:-720} in
    720|720p30) w=1280 h=720 blank=405 gain=96 ;;
    1080|1080p30) w=1920 h=1080 blank=24 gain=64 ;;
    *) echo "Usage: $0 [720|1080] [frame.nv12]" >&2; exit 2 ;;
esac
fail() { echo "$*" >&2; exit 1; }

[ "$#" -le 2 ] || fail "Usage: $0 [720|1080] [frame.nv12]"
if [ "$#" -eq 2 ]; then
    [ ! -e "$2" ] || fail "$2 already exists"
# The existing EDF image installs this command as a marker for the patched kernel.
    if command -v pcam-capture >/dev/null 2>&1; then
        exec sh "$(dirname "$0")/ov5640-capture.sh" "$1" "$2"
    fi
    legacy=$(dirname "$0")/ov5640-test.sh
    [ -r "$legacy" ] || fail "Copy ov5640-test.sh next to setup.sh for the original EDF image"
    exec sh "$legacy" "${h}p30" "$2"
fi

# Match both ends of this pipeline even if the device numbers change.
found=no
for media in /dev/media*; do
    graph=$(media-ctl -d "$media" -p 2>/dev/null) || continue
    case "$graph" in *vcap_v_proc_ss_scaler*) ;; *) continue ;; esac
    case "$graph" in *ov5640*) found=yes; break ;; esac
done
[ "$found" = yes ] || fail "No OV5640 and vcap_v_proc_ss_scaler on the same media device. Check PL loading and media-ctl -p."
entity() {
    name=$(printf '%s\n' "$graph" | awk -v prefix="$1" '
        /entity [0-9]+: / {
            sub(/^.*entity [0-9]+: /,""); sub(/ \([0-9]+ pad.*/,"")
            if (index($0,prefix)==1) print
        }')
    case "$name" in ''|*'
'*) fail "Missing or ambiguous $1 on $media. Check PL and media-ctl -p." ;; esac
    printf '%s\n' "$name"
}
capture=$(entity vcap_v_proc_ss_scaler)
sensor=$(entity 'ov5640 ')
csi=$(entity 43c00000.)
demo=$(entity 43c10000.)
gamma=$(entity 43c30000.)
csc=$(entity 43c40000.)
scaler=$(entity 43c80000.)
video=$(media-ctl -d "$media" -e "$capture")
subdev=$(media-ctl -d "$media" -e "$sensor")
echo "$media: $sensor ($subdev) -> $video, ${w}x$h NV12"

pad() {
    spec="\"$1\":$2 [fmt:$3/${w}x$h field:none]"
    media-ctl -d "$media" --set-v4l2 "$spec" || fail "Failed setting $spec"
}
pair() { pad "$1" 0 "$2"; pad "$1" 1 "$3"; }
raw=SRGGB8_1X8
rgb=RBG888_1X24
# EDF OV5640 exposes BGGR. Match the KV260 ISP Bayer interpretation
# at the demosaic input to account for the fixed R/B swap.
pad "$sensor" 0 SBGGR8_1X8
pad "$csi" 0 SBGGR8_1X8
pair "$demo" "$raw" "$rgb"
bridge=$(printf '%s
' "$graph" | awk -v src="$demo" '
    /entity [0-9]+: / { active=index($0, ": " src " (")>0 }
    active && /-> ".*":0 .*ENABLED/ { split($0,a,/"/); print a[2]; exit }
')
[ -n "$bridge" ] || fail "Missing Demosaic link"
if [ "$bridge" != "$gamma" ]; then
    printf '%s
' "$graph" | awk -v src="$bridge" -v dst="$gamma" '
        /entity [0-9]+: / { active=index($0, ": " src " (")>0 }
        active && /-> ".*":0 .*ENABLED/ { split($0,a,/"/); if (a[2]==dst) ok=1 }
        END { exit !ok }' || fail "Unexpected Demosaic to Gamma path"
    pair "$bridge" "$rgb" "$rgb"
fi
pair "$gamma" "$rgb" "$rgb"
# CSC converts RGB to YUV444. Scaler subsamples to YUV420.
pair "$csc" "$rgb" VUY8_1X24
pair "$scaler" VUY8_1X24 VYYUYY8_1X24
gamma_dev=$(media-ctl -d "$media" -e "$gamma")
csc_dev=$(media-ctl -d "$media" -e "$csc")
v4l2-ctl -d "$subdev" -c test_pattern=0,auto_exposure=1,gain_automatic=0
v4l2-ctl -d "$subdev" -c vertical_blanking=$blank
v4l2-ctl -d "$subdev" -c exposure=800,analogue_gain=$gain
v4l2-ctl -d "$gamma_dev" -c red_gamma_correction_1_0_1_10=5,green_gamma_correction_1_0_1_1=5,blue_gamma_correction_1_0_1_10=5
v4l2-ctl -d "$csc_dev" -c csc_brightness=60,csc_contrast=47
v4l2-ctl -d "$video" --set-fmt-video="width=$w,height=$h,pixelformat=NV12,bytesperline=$w"
fmt=$(v4l2-ctl -d "$video" --get-fmt-video)
echo "$fmt"
case "$fmt" in *"$w/$h"*NV12*) ;; *) fail "Unexpected capture format" ;; esac
