#!/usr/bin/env bash
#
# ISO modification script for Debian-based OS's to support 32-bit UEFI
#
set -euo pipefail

function help() {
  echo "Usage: $(basename "${0}") -STEP_NUM [STEP_ARGS]"
  echo '  -x: Enable debug mode'
  echo '  -h: Display this message'
  echo 'Step Numbers:'
  echo '  -1: N/A'
  echo '  -2: -c CUBIC_ROOT [-e EFI]'
  echo '  -3: -i ISO [-o ISO_OUT] [-e EFI]'
  echo '  -4: -i ISO'
  echo '  -5: N/A'
  echo 'Step Arguments:'
  echo '  -c CUBIC_ROOT : Root directory of virtual filesystem used by CUBIC (e.g., /path/to/tmp-cubic-dir/custom-root)'
  echo '  -e EFI        : EFI-IA32 binary filepath (e.g., /path/to/bootia32.efi)'
  echo '  -i ISO        : ISO filepath (e.g., /path/to/debian.iso)'
  echo '  -o ISO_OUT    : ISO filepath (e.g., /path/to/debian-mixed-uefi.iso)'
}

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
while getopts 'c:e:i:o:12345hx' opt; do
  case "$opt" in
  c) CUBIC_ROOT="$OPTARG" ;;
  e) EFI="$OPTARG" ;;
  i) ISO="$OPTARG" ;;
  o) ISO_OUT="$OPTARG" ;;
  1) STEP=1 ;;
  2) STEP=2 ;;
  3) STEP=3 ;;
  4) STEP=4 ;;
  5) STEP=5 ;;
  h)
    help
    exit 0
    ;;
  x) DEBUG=1 ;;
  *)
    help
    exit 1
    ;;
  esac
done

# Verify parameters
case "$STEP" in
1 | 5)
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

# Get EFI-IA32 Debian packages, Build EFI-IA32 binary
function get_ia32_pkgs() {
  local apt_sources='/etc/apt/sources.list'
  local apt_sources_bak
  apt_sources_bak="${HOME}/$(basename "$apt_sources")"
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
  #shellcheck disable=SC1091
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

# Extract EFI-IA32 binary before CUBIC session ends
function get_ia32_bin() {
  sudo cp -v "${CUBIC_ROOT}${EFI_CUBIC}" "$EFI"
  sudo find "${CUBIC_ROOT}$(dirname "$EFI_CUBIC")/" -type f -delete

  echo 'Extracted EFI binary:'
  ls -lh "$EFI"
  file "$EFI"
}

# Rebuild CUBIC-updated ISO
function iso_rebuild() {
  sudo apt-get update
  sudo apt-get install -y --no-install-recommends \
    xorriso mtools dosfstools

  local work_dir
  work_dir="$(mktemp -d)"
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

# Verify ISO
function iso_verify() {
  local iso="${1:-${ISO}}"

  ls -lh "$iso"
  # sha256sum "$iso"

  xorriso -indev "$iso" \
    -report_el_torito plain \
    -report_system_area plain

  fdisk -l "$iso"
  local -i efi_start_sector
  efi_start_sector="$(LC_ALL=C fdisk -l -o Start,Id "$iso" | awk 'tolower($2)=="ef" {print $1; exit}')"
  mdir -i "${iso}@@$((efi_start_sector * 512))" '::/EFI/boot'
}

# Finish installation
function install_finish() {
  if [[ "$(cat /sys/firmware/efi/fw_platform_size)" != '32' ]]; then
    echo 'Error: MUST ONLY be run on the mixed-mode system!' >&2
    return 1
  fi

  apt-get purge grub-efi-amd64 shim-signed
  apt-get purge --allow-remove-essential grub-efi-amd64-signed
  apt-get autoremove -y
  reboot
}

# Main function
function main() {
  if ((DEBUG)); then
    set -x
  fi

  case "$STEP" in
  1) get_ia32_pkgs ;;
  2) get_ia32_bin ;;
  3) iso_rebuild ;;
  4) iso_verify ;;
  5) install_finish ;;
  *) ;;
  esac
}

main
