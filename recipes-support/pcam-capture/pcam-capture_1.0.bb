SUMMARY = "PZ7020 OV5640 camera setup, capture, diagnostics and RTP streaming"
LICENSE = "CLOSED"
COMPATIBLE_MACHINE = "^pz7020-sdt-full$"

SRC_URI = " \
    file://setup.sh \
    file://ov5640-capture.sh \
    file://ov5640-test.sh \
    file://ov5640-stream.sh \
"

RDEPENDS:${PN} = " \
    media-ctl v4l-utils i2c-tools sudo \
    gstreamer1.0 \
    gstreamer1.0-plugins-base-videoconvertscale \
    gstreamer1.0-plugins-good-video4linux2 \
    gstreamer1.0-plugins-good-jpeg \
    gstreamer1.0-plugins-good-rtp \
    gstreamer1.0-plugins-good-udp \
"

do_install() {
    install -d ${D}${bindir}
    install -m 0755 ${WORKDIR}/setup.sh ${D}${bindir}/ov5640-setup.sh
    for script in ov5640-capture.sh ov5640-test.sh ov5640-stream.sh; do
        install -m 0755 ${WORKDIR}/$script ${D}${bindir}/
    done

    # Setup and streaming use this command to detect the patched kernel.
    ln -sf ov5640-capture.sh ${D}${bindir}/pcam-capture
}
