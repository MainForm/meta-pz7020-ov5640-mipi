FILESEXTRAPATHS:prepend := "${THISDIR}/files:"

SRC_URI:append:pz7020-sdt-full = " \
    file://rtl8822bu.cfg \
    file://ov5640.cfg \
    file://0001-ov5640-pz7020-raw8.patch \
    file://usb-debug.cfg \
"
