# Linux - Tools, Tips, & Tricks

Personal Linux toolbox.

## [ISO](/iso/)

### Tool: [`debian-iso-ia32.sh`](/iso/debian-iso-ia32.sh)

Utility script to perform ISO surgery to add an additional 32-bit boot entrypoint for the installation of a 64-bit Debian (or Debian-based) distribution of GNU/Linux for [mixed-mode systems](https://wiki.debian.org/UEFI#Support_for_mixed-mode_systems:_64-bit_system_with_32-bit_UEFI) and to complete the installation thereof.

According to Debian documentation, there is [support for these mixed-mode systems](https://wiki.debian.org/UEFI#Support_for_mixed-mode_systems:_64-bit_system_with_32-bit_UEFI). However, this support appears to have been removed from the [Debian Live ISOs](https://www.debian.org/CD/live/) sometime during [Debian 13's release, which reduced support for i386](https://www.debian.org/releases/trixie/release-notes/issues.en.html#reduced-support-for-i386). Luckily, Debian still has [EFI-IA32 Debian packages for the amd64 architecture](https://packages.debian.org/trixie/grub-efi-ia32-bin) and, seemingly, [still plans to for the foreseeable future (Debian 14)](https://packages.debian.org/forky/grub-efi-ia32-bin).

> For more information, see [Debian forums](https://forums.debian.net/viewtopic.php?t=166098), the [Debian Live ISO contents](https://cdimage.debian.org/debian-cd/current-live/amd64/iso-hybrid/) (which no longer contain `/EFI/boot/bootia32.efi`), or check yourself that USBs (with Debian 13 Live ISOs) are unusable to mixed-mode systems.

<!-- Secure Boot (viable but not advisable) -->
> [!NOTE]
> Installations using the resulting ISO should be done on systems with the secure boot option, if any, disabled. While there does appear to be a viable option to enable secure boot on mixed-mode systems, it does not appear to be advisable, see [revert commit in Debian release notes repository](https://salsa.debian.org/ddp-team/release-notes/-/commit/8aec04ef6e07a1b7c3cb43042d86d950f6d2b89c) and [Debian documentation regarding multi-arch](https://wiki.debian.org/Multiarch) for more information. This tool does not attempt this.

<!-- CUBIC (optional) -->
> [!NOTE]
> [CUBIC](https://github.com/PJ-Singh-001/Cubic/wiki) is a GUI tool for ISO surgery that is used due to previous knowledge thereof, but may likely be replaced by manually extracting the ISO filesystem into a directory, running a chroot terminal in said directory, and then rebuilding the ISO file accordingly.

#### Step 1 - Get EFI-IA32 Packages and Binary

In the [CUBIC virtual environment](https://github.com/PJ-Singh-001/Cubic/wiki/Terminal-Page), install GRUB packages for EFI-IA32 and build an intermediate EFI-IA32 binary with a simple GRUB configuration which will likely be updated during installation (automatically, if using a graphical installer in ISO) and [installation completion](#step-5---complete-installation) (system package tidy).

> [!TIP]
> Copy script into virtual environment using clipboard and `nano`:
>
> ```bash
> nano ./debian-iso-ia32.sh
> # Copy and paste script contents, Save file
> chmod +x ./debian-iso-ia32.sh
> ```

```bash
sudo ./debian-iso-ia32.sh -1
```

#### Step 2 - Extract EFI-IA32 Binary

Outside of the CUBIC virtual environment, extract the built EFI-IA32 binary.

```bash
sudo ./debian-iso-ia32.sh -2 -c /path/to/tmp-cubic-dir/custom-root
```

Continue with and finish CUBIC process.

> [!TIP]
> Since the extracted files from the original ISO are no longer needed after CUBIC generates the updated ISO, check the "Delete all project files..." checkbox in the [CUBIC Finish Page](https://github.com/PJ-Singh-001/Cubic/wiki/Finish-Page). Alternatively, delete it manually at your convenience.

#### Step 3 - Build Final ISO

After the CUBIC process, complete the ISO surgery by updating its EFI System Partition with the extracted EFI-IA32 binary.

```bash
sudo ./debian-iso-ia32.sh -3 -i /path/to/debian-cubic-updated.iso
```

#### Step 4 - Verify Final ISO

> [!NOTE]
> [Step 3](#step-3---build-final-iso) will always automatically run [Step 4](#step-4---verify-final-iso) on the final ISO it builds.

Manually verify ISO contains the extracted EFI-IA32 binary based on the output produced.

```bash
sudo ./debian-iso-ia32.sh -4 -i /path/to/debian-mixed-uefi.iso
```

#### Step 5 - Complete Installation

Update EFI packages and remove the uneeded ones.

```bash
sudo ./debian-iso-ia32.sh -5
```

#### Further Steps

- Update system packages
  - I.e, `sudo apt update; sudo apt upgrade`
- Install and configure personal tools as desired
  - E.g., `sudo apt install ...`
