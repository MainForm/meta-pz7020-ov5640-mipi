SUMMARY = "Xilinx PL bitstream and device tree overlay"
DESCRIPTION = "Package the SDT bitstream and generated PL overlay for runtime loading."
LICENSE = "CLOSED"

inherit dfx_user_dts

COMPATIBLE_MACHINE = "^pz7020-sdt-full$"

# Read the original bitstream and gen-machine.sh output without duplicating them.
PZ7020_SDT_DIR := "${THISDIR}/../../hw/sdt"
FILESEXTRAPATHS:prepend := "${PZ7020_SDT_DIR}:${THISDIR}/../../conf/dts/${MACHINE_NAME}/pl-overlay-full:"

def pz7020_find_bitstream(d):
    import glob
    import os

    sdt_dir = os.path.normpath(d.getVar('PZ7020_SDT_DIR'))
    # Reparse when a bitstream is added, removed or renamed.
    bb.parse.mark_dependency(d, sdt_dir)
    bitstreams = sorted(os.path.basename(path)
                        for path in glob.glob(os.path.join(sdt_dir, '*.bit'))
                        if os.path.isfile(path))
    if len(bitstreams) != 1:
        raise bb.parse.SkipRecipe(
            'Expected exactly one .bit file in %s; found: %s. '
            'Keep one .bit file or set PZ7020_BITSTREAM to its filename in local.conf.'
            % (sdt_dir, ', '.join(bitstreams) or '(none)'))
    return bitstreams[0]

PZ7020_BITSTREAM ?= "${@pz7020_find_bitstream(d)}"

SRC_URI = " \
    file://${PZ7020_BITSTREAM} \
    file://pl.dtso \
    file://ov5640.dtsi \
"

DT_FILES = "pl.dtso"

# Include OV5640 settings after the generated PL nodes in the build copy only.
python do_configure:append() {

    path = os.path.join(d.getVar('S'), 'pl.dtso')
    include = '#include "ov5640.dtsi"'
    with open(path, 'r') as f:
        content = f.read()
    if include not in content:
        with open(path, 'a') as f:
            f.write('\n' + include + '\n')
}
