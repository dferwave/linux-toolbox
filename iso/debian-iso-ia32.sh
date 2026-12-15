#!/usr/bin/env bash
set -euo pipefail

# Constants
EFI_CUBIC='/root/bootia32.efi'

# Parameter defaults
CUBIC_ROOT=''
EFI="${PWD}/bootia32.efi"
ISO=''
ISO_OUT=''
declare -i STEP=0
declare -i DEBUG=0

# Parse arguments
declare -i OPTIND=1
while getopts 'c:e:i:o:1234x' opt; do
  case "$opt" in
  c) CUBIC_ROOT="$OPTARG" ;;
  e) EFI="$OPTARG" ;;
  i) ISO="$OPTARG" ;;
  o) ISO_OUT="$OPTARG" ;;
  1) STEP=1 ;;
  2) STEP=2 ;;
  3) STEP=3 ;;
  4) STEP=4 ;;
  x) DEBUG=1 ;;
  *) exit 1 ;;
  esac
done

# Verify parameters
case "$STEP" in
1)
  if [[ "$(id -u)" != '0' ]]; then
    echo 'Error: Must be run as root' >&2
    exit 1
  fi
  ;;
2)
  if [ ! -d "$CUBIC_ROOT" ]; then
    echo "Error: CUBIC root directory ${CUBIC_ROOT} not found" >&2
    exit 1
  fi
  ;;
3)
  if [ ! -f "$EFI" ]; then
    echo "Error: EFI binary ${EFI} not found" >&2
    exit 1
  fi
  if [ ! -f "$ISO" ]; then
    echo "Error: ISO file ${ISO} not found" >&2
    exit 1
  fi
  if [ -z "$ISO_OUT" ]; then
    ISO_OUT="${ISO%.iso}-mixed-uefi.iso"
  fi
  ;;
4)
  if [ ! -f "$ISO" ]; then
    echo "Error: ISO file ${ISO} not found" >&2
    exit 1
  fi
  ;;
*)
  echo "Invalid step: ${STEP}" >&2
  exit 1
  ;;
esac

function get_ia32_pkgs() {
  local apt_sources='/etc/apt/sources.list'
  local apt_sources_bak="${HOME}/$(basename "$apt_sources")"
  local tmp_apt_sources="${apt_sources}.d/debian.sources"

  cp -v /usr/share/doc/apt/examples/debian.sources "$tmp_apt_sources"
  if [ -f "$apt_sources" ]; then
    mv -v "$apt_sources" "$apt_sources_bak"
  fi

  apt-get update
  apt-get install -y --no-install-recommends \
    grub-common \
    grub2-common \
    grub-efi-ia32-bin

  if [ -f "$apt_sources_bak" ]; then
    mv -v "$apt_sources_bak" "$apt_sources"
  fi
  rm -v "$tmp_apt_sources"

  cat >'/tmp/grub.cfg' <<'EOF'
terminal_input console
terminal_output console

insmod all_video
set gfxpayload=auto
set default=0
set timeout=5

menuentry "LINUX_PRETTY_NAME" {
  search --no-floppy --file --set=root /live/filesystem.squashfs
  linux /live/vmlinuz boot=live components quiet
  initrd /live/initrd.xz
}
EOF
  #configfile /boot/grub/grub.cfg
  source /etc/os-release
  sed -i "s|LINUX_PRETTY_NAME|${PRETTY_NAME}|" /tmp/grub.cfg

  grub-mkstandalone -O 'i386-efi' \
    --locales='' --fonts='' --themes='' \
    -o "$EFI_CUBIC" \
    'boot/grub/grub.cfg=/tmp/grub.cfg'

  echo 'Created EFI binary:'
  ls -lh "$EFI_CUBIC"
  file "$EFI_CUBIC"
}

function get_ia32_bin() {
  sudo cp -v "${CUBIC_ROOT}${EFI_CUBIC}" "$EFI"
  sudo find "${CUBIC_ROOT}$(dirname "$EFI_CUBIC")/" -type f -delete

  echo 'Extracted EFI binary:'
  ls -lh "$EFI"
  file "$EFI"
}

function iso_rebuild() {
  sudo apt-get update
  sudo apt-get install -y --no-install-recommends \
    xorriso mtools dosfstools

  local work_dir="$(mktemp -d)"
  trap 'rm -rvf "'"$work_dir"'"' EXIT

  iso_verify

  xorriso -osirrox on -indev "$ISO" \
    -extract /boot/grub/efi.img "${work_dir}/old.img" \
    -extract /md5sum.txt "${work_dir}/md5sum.txt"

  mkdir -vp "${work_dir}/esp"
  mcopy -s -i "${work_dir}/old.img" '::/*' "${work_dir}/esp"
  truncate -s 24M "${work_dir}/efi.img"
  mkfs.vfat -F 16 "${work_dir}/efi.img"
  mcopy -s -i "${work_dir}/efi.img" "${work_dir}/esp/"* '::/'
  mcopy -o -i "${work_dir}/efi.img" "$EFI" '::/EFI/boot/bootia32.efi'

  chmod u+w "${work_dir}/md5sum.txt"
  sed -i -E '/(boot\/grub\/efi\.img|EFI\/boot\/bootia32\.efi)$/Id' "${work_dir}/md5sum.txt"
  {
    echo "$(md5sum <"${work_dir}/efi.img" | cut -d' ' -f1)  ./boot/grub/efi.img"
    echo "$(md5sum <"$EFI" | cut -d' ' -f1)  ./EFI/boot/bootia32.efi"
  } >>"${work_dir}/md5sum.txt"

  dd "if=${ISO}" "of=${work_dir}/mbr.bin" 'bs=432' 'count=1' 'status=none'

  if [ -f "$ISO_OUT" ]; then
    echo "Warning: ISO file ${ISO_OUT} will be overwritten" >&2
    rm "$ISO_OUT"
  fi

  # TODO: Ideally, if xorriso version > 1.5.6 (2026/03/23): "-append_partition all revoke -" is preferred
  xorriso -indev "$ISO" -outdev "$ISO_OUT" \
    -boot_image any discard \
    -append_partition 1 0x00 "" \
    -append_partition 2 0x00 "" \
    -append_partition 3 0x00 "" \
    -append_partition 4 0x00 "" \
    -map "$EFI" /EFI/boot/bootia32.efi \
    -map "${work_dir}/efi.img" /boot/grub/efi.img \
    -map "${work_dir}/md5sum.txt" /md5sum.txt \
    -boot_image isolinux "system_area=${work_dir}/mbr.bin" \
    -boot_image isolinux "dir=/isolinux" \
    -boot_image any next \
    -boot_image any "efi_path=/boot/grub/efi.img" \
    -boot_image any "appended_part_as=mbr" \
    -append_partition 2 0xef "${work_dir}/efi.img" \
    -compliance no_emul_toc \
    -padding included

  echo 'Rebuilt ISO:'
  iso_verify "$ISO_OUT"
}

function iso_verify() {
  local iso="${1:-${ISO}}"

  ls -lh "$iso"
  # sha256sum "$iso"

  xorriso -indev "$iso" \
    -report_el_torito plain \
    -report_system_area plain

  fdisk -l "$iso"
  local -i efi_start_sector="$(LC_ALL=C fdisk -l -o Start,Id "$iso" | awk 'tolower($2)=="ef" {print $1; exit}')"
  mdir -i "${iso}@@$((efi_start_sector * 512))" '::/EFI/boot'
}

function main() {
  if ((DEBUG)); then
    set -x
  fi

  case "$STEP" in
  1) get_ia32_pkgs ;;
  2) get_ia32_bin ;;
  3) iso_rebuild ;;
  4) iso_verify ;;
  *) ;;
  esac
}

main
