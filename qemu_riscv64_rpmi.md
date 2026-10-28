# RISC-V RPMI TEE QEMU test profile

This experimental profile boots OP-TEE OS and Linux as separate OpenSBI domains
on QEMU virt/RV64 with APLIC/IMSIC. It uses the RPMI TEE transport and OP-TEE
backend. The existing `qemu_riscv64.mk` profile is independent and unchanged.

## Requirements and sources

Use the matching `qemu_riscv64_rpmi.xml` manifest.

Install the usual OP-TEE build prerequisites, including Expect, Python 3,
OpenSSL development headers and the dependencies needed to build QEMU and
Buildroot. Buildroot supplies the host device-tree compiler and utilities.

Use a new workspace outside any existing Repo checkout, with the published
integration branch:

```
repo init -u https://github.com/qc-azarrabi/manifest.git \
    -b qemu-riscv64-rpmi -m qemu_riscv64_rpmi.xml
repo sync -j4
make -C build toolchains
make -C build -j4
make -C build check TIMEOUT=3600
```

For interactive use, run `make -C build run`. The check target selects both
regression and lifecycle tests by default. More specific selections are:

```
make -C build check CHECK_TESTS=xtest XTEST_ARGS='-t regression'
make -C build check CHECK_TESTS=lifecycle
make -C build check XTEST_ARGS='1003 1005 1006 1011 1013 1017 1018 1032'
```

`DEBUG=0` is the default, matching the optimized build used for routine
regression testing. Core debug checks remain enabled by the OP-TEE
configuration.
Use `make -C build DEBUG=1` when an unoptimized debug build is needed, then
rebuild before testing that configuration.

After building, `run-only` and `check-only` reuse staged images without
rebuilding.
Do not edit source or configuration and then use these targets to claim a new
validation result; rebuild with `make` first.

## Boot and DT layout

No U-Boot or disk image is needed. QEMU loads these images without changing the
CPU PC through a generic loader:

| Address | Content |
| --- | --- |
| `0x80000000` | OpenSBI FW_JUMP, with a 2 MiB firmware/runtime reservation |
| `0x80200000` | Linux Image |
| `0x84000000` | Buildroot gzip-compressed cpio initramfs |
| `0x8d000000` | Linux consumer DT |
| `0x8e000000` | OP-TEE OS, in 15 MiB of private RAM |
| `0x8ef00000` | OP-TEE consumer DT, bounded to 64 KiB |
| `0x8f000000` | Trusted firmware DT after FW_JUMP relocation |

OpenSBI starts OP-TEE first. Its REQFWD retrieval hands execution to Linux.
QEMU initially places the trusted DT near the top of the 256 MiB RAM region;
FW_JUMP moves it to the address above. Linux sees only the first 224 MiB.

The DT files under `br-ext/board/qemu/riscv64-rpmi/` are provisional platform
integration examples, not stable firmware bindings. The firmware DT defines
domain access policy and endpoint/channel topology; it is not passed to Linux.
The other two DTs describe only their respective consumers. A small helper
extracts the emulated board and hart ISA from QEMU's DT so all three describe
the same one-hart machine. Changes to the board, CPU or RAM require revisiting
the DT policy and fixed load regions together.

## Coverage and limits

`make check` verifies OP-TEE service discovery, runs upstream `xtest`, checks a
nonempty successful summary and exit status, and performs clean shutdown.
The lifecycle selection also stops the supplicant, unbinds the RPMI platform
transport, checks TEE device removal, rebinds it, restarts the supplicant and
runs `optee_example_hello_world` again. Failure, panic, timeout and abnormal
QEMU exit make the runner fail. The console log is saved as
`out/riscv64-rpmi/bin/serial0.log`.

Important limitations:

- This is a functional test with `CONFIG_FDT_MPXY_RPMI_TEE_TEST_SHARED_RAM=y`.
  Normal RAM is accessible to both domains before sharing. Successful parcel
  operations do not demonstrate dynamic isolation or access revocation.
- The OP-TEE backend uses SHARE and reclaim. LEND is not covered by this
  profile.
- One hart and one REE/TEE pair are used. SMP and hotplug are not tested.
- Notification configuration and stop operations are exercised during backend
  startup/removal, but notification delivery is not asserted. There is no
  startup producer, secure timer test or REE-to-TEE interrupt support here.
- Normal unbind/rebind is not proof of freedom from concurrent callback teardown
  races or of recovery from uncertain transport failures.
- TLS relocation tests and legacy C++ tests are disabled. Report the enabled
  suite's counts, not coverage of all optional OP-TEE features.
- RPMB uses the upstream supplicant emulator, not physical RPMB hardware.

Preserve `repo manifest -r`, the generated configurations, the build output and
`serial0.log` with each published result. Report counts from the matching
source and configuration set.

## Firmware channel layout

The trusted firmware DT configures Linux's TEE channel 0x3000 as the sole
bridge source and OP-TEE's REQFWD channel 0x3002 as its destination. OP-TEE's
local TEE-service channel 0x3001 is a separate `opensbi,rpmi-tee-channel` node.
These IDs are example platform configuration; the supervisor mailbox
references must match. The OpenSBI bindings remain provisional.

Recorded tests identify exact sources and DTs. A previous passing result does
not validate later firmware review edits or a newly selected source revision.
