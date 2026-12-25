# PZ7020 StarLite OV5640 MIPI Yocto Layer

## 1. Layer 소개

`meta-pz7020`은 PZ7020 StarLite 보드에서 OV5640 카메라를 사용할 수 있도록 구성한
Yocto Scarthgap 기반 AMD EDF BSP 레이어입니다. 카메라 센서가 출력하는 RAW8 영상을
PL(Programmable Logic)에서 처리하고, Linux에서 NV12 프레임으로 저장하거나
JPEG로 인코딩해 네트워크로 전송합니다.

PL 설계에 사용한 Vivado 프로젝트는 [MainForm/pz7020_ov5640_hw](https://github.com/MainForm/pz7020_ov5640_hw)에서 확인할 수 있습니다.

## 2. Machine 소개

`pz7020-sdt-full`은 PZ7020 StarLite의 시스템 장치 트리(SDT)를 기반으로 정의한 머신입니다.
머신 설정 파일은 `conf/machine/pz7020-sdt-full.conf`입니다.

`build/conf/local.conf`에서 `MACHINE`을 다음과 같이 설정합니다.

```bitbake
MACHINE = "pz7020-sdt-full"
```

- **PS** — 부팅에 사용하는 기본 장치 트리에서 UART, USB 호스트, Ethernet PHY를 설정합니다.
- **PL** — 부팅 후 비트스트림으로 FPGA를 구성하고 장치 트리 오버레이를 적용해 Linux에 카메라와 영상 처리 장치를 등록합니다.
- **카메라** — OV5640에 12 MHz 외부 클록을 공급하고 MIPI CSI-2 2레인으로 SBGGR8 영상을 받습니다.

## 3. Image 소개

```sh
bitbake edf-linux-image
```

`edf-linux-image`는 AMD의 `edf-linux-disk-image`를 기반으로 만든 `pz7020-sdt-full` 전용 Linux 이미지입니다.
보드에서 다음 기능을 사용할 수 있습니다.

| 기능 | 주요 패키지 |
| --- | --- |
| PL 구성 및 카메라 제어 | `pl-firmware`, `pcam-capture` |
| 미디어 그래프 확인 및 장치 제어 | `media-ctl`, `v4l-utils`, `i2c-tools`, `libgpiod-tools` |
| 영상 변환, JPEG 인코딩 및 RTP/UDP 전송 | `gstreamer1.0`과 관련 플러그인 |
| 네트워크 관리 및 RTL8822 계열 Wi-Fi 펌웨어 | `networkmanager`, `linux-firmware-rtl8822` |

## 4. 레시피 소개

### recipes-bsp

- [device-tree.bbappend](recipes-bsp/device-tree/device-tree.bbappend)는 기본 장치 트리에
  `pz7020-compatible-fix.dtsi`를 추가합니다. 보드 호환 문자열, 기본 시리얼 포트, USB 호스트와 Ethernet PHY를 설정합니다.
- [pl-firmware_1.0.bb](recipes-bsp/pl-firmware/pl-firmware_1.0.bb)는 `hw/sdt/`의 비트스트림과
  `ov5640.dtsi`를 반영한 PL 오버레이를 `pl-firmware` 패키지로 제공합니다.
  보드에 설치되는 파일은 `pl-firmware.bin`과 `pl-firmware.dtbo`입니다.

### recipes-kernel

[linux-xlnx_%.bbappend](recipes-kernel/linux/linux-xlnx_%25.bbappend)는 Xilinx Linux 커널에
OV5640의 720p 및 1080p RAW8 촬영 타이밍 패치를 적용합니다. 카메라 드라이버,
RTL8822BU USB Wi-Fi용 rtw88 드라이버와 USB 디버깅 기능도 설정합니다.

### recipes-support

[pcam-capture_1.0.bb](recipes-support/pcam-capture/pcam-capture_1.0.bb)는
`pcam-capture` 패키지에 다음 명령을 포함해 `/usr/bin/`에 설치합니다.

| 명령 | 기능 |
| --- | --- |
| `ov5640-setup.sh` | 카메라와 PL 영상 처리 파이프라인 설정 및 출력 포맷 확인 |
| `ov5640-capture.sh` | NV12 한 프레임 저장 |
| `pcam-capture` | `ov5640-capture.sh`를 가리키는 심볼릭 링크 |
| `ov5640-stream.sh` | JPEG 영상을 RTP/UDP로 전송 |
| `ov5640-test.sh` | 커널 패치 적용 전 EDF 이미지용 진단 도구. 일부 모드에서 I2C 레지스터에 강제로 접근하므로 일반 촬영에는 `pcam-capture`를 사용합니다. |

### recipes-core

[edf-linux-image.bb](recipes-core/images/edf-linux-image.bb)는 3절의 패키지를
EDF 기본 디스크 이미지에 추가하는 이미지 레시피입니다.

## 5. PL 로드 방법

보드에서 실행합니다. 부팅 후 해당 오버레이가 이미 적용되어 있다면
`fpgautil` 명령은 건너뛰세요.

```sh
cd /lib/firmware/xilinx/pl-firmware
sudo fpgautil -b pl-firmware.bin -o pl-firmware.dtbo
cd ~
media-ctl -d /dev/media0 -p
```

미디어 그래프에 OV5640 센서와 `vcap_v_proc_ss_scaler`가 표시되는지 확인합니다.
캡처와 스트리밍 스크립트는 `/dev/media0`을 사용합니다. 카메라를 사용하는 작업은 한 번에 하나만 실행하세요.

## 6. 카메라 초기화

보드에서 원하는 해상도에 맞춰 아래 명령 중 하나를 실행합니다.
인자를 생략하면 720p로 설정합니다.

```sh
ov5640-setup.sh 720
ov5640-setup.sh 1080
```

출력에서 해상도가 각각 `1280/720` 또는 `1920/1080`이고 픽셀 포맷이 `NV12`인지 확인합니다.
이 단계에서는 파일을 저장하지 않습니다. 촬영과 스트리밍 명령은 파이프라인을 직접 설정하므로
포맷 확인이 필요 없다면 PL 로드 후 바로 실행해도 됩니다.

## 7. 영상 촬영

보드에서 아래 명령으로 NV12 한 프레임을 저장합니다. 기존 파일은 덮어쓰지 않습니다.

```sh
pcam-capture 720p30 capture720.nv12
pcam-capture 1080p30 capture1080.nv12
pcam-capture bars bars.nv12
```

| 모드 | 해상도 | NV12 파일 크기 | 게인 | 수직 블랭킹 |
| --- | --- | ---: | ---: | ---: |
| 720p30 | 1280 × 720 | 1,382,400 바이트 | 96 | 405 |
| 1080p30 (기본값) | 1920 × 1080 | 3,110,400 바이트 | 64 | 24 |
| bars (센서 컬러바) | 1280 × 720 | 1,382,400 바이트 | 96 | 405 |

노출값은 800입니다. 처음 120프레임을 건너뛴 뒤 한 프레임을 저장하고 파일 크기를 검사합니다.
모드명의 30은 목표 프레임률입니다. 실제 프레임률은 보드에서 측정하세요.

## 8. 영상 스트리밍

먼저 GStreamer가 설치된 수신 PC에서 UDP 5000번 포트를 열고 다음 명령을 실행합니다.

```sh
gst-launch-1.0 -v udpsrc port=5000 \
    caps="application/x-rtp,media=video,encoding-name=JPEG,clock-rate=90000,payload=26" ! \
    rtpjpegdepay ! jpegdec ! videoconvert ! autovideosink sync=false
```

보드에서 아래 IP를 수신 PC의 주소로 바꾸고 두 명령 중 하나를 실행합니다.
첫 번째는 기본값인 720p30과 JPEG 품질 50을 사용합니다. 품질 범위는 0~100입니다.

```sh
ov5640-stream.sh 192.168.1.100
ov5640-stream.sh 192.168.1.100 1080p30 75
```

전송을 종료하려면 보드에서 Ctrl+C를 누릅니다.
