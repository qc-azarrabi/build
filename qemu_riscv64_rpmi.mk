# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) Qualcomm Technologies, Inc. and/or its subsidiaries.
# Functional testing only: normal RAM is statically shared between domains.
override ARCH := riscv
override COMPILE_NS_USER := 64
override COMPILE_NS_KERNEL := 64
override COMPILE_S_USER := 64
override COMPILE_S_KERNEL := 64
.DEFAULT_GOAL := all

DEBUG ?= 0
OPTEE_OS_PLATFORM := virt
# R_RISCV_TLS_DTPMOD64 is not supported by the current RISC-V TA loader.
WITH_TLS_TESTS := n
WITH_CXX_TESTS := n
BR2_TARGET_GENERIC_GETTY_PORT := ttyS0
BR2_TARGET_GENERIC_HOSTNAME := rpmi-tee
BR2_PACKAGE_OPTEE_CLIENT_EXT_RPMB_EMU := y
BR2_PACKAGE_MMC_UTILS := n
BR2_PACKAGE_OPENSC := n
BR2_PACKAGE_KEYUTILS := n
BR2_TARGET_ROOTFS_EXT2 := n
BR2_PACKAGE_HOST_DTC := y
BR2_DL_DIR ?= $(ROOT)/dl
BR2_CCACHE_DIR ?= $(ROOT)/out/ccache
BR2_PACKAGE_HOST_QEMU := n
BR2_PACKAGE_HOST_GENIMAGE := n
BR2_SYSTEM_DHCP := eth0

include common.mk
include toolchain.mk

BOARD_PATH := $(BUILD_PATH)/br-ext/board/qemu/riscv64-rpmi
OUT_PATH ?= $(ROOT)/out/riscv64-rpmi
BINARIES_PATH := $(OUT_PATH)/bin
DTS_OUT := $(OUT_PATH)/dts
HOST_TOOLS := $(ROOT)/out-br/host/bin
DTC ?= $(HOST_TOOLS)/dtc
FDTGET ?= $(HOST_TOOLS)/fdtget
FDTPUT ?= $(HOST_TOOLS)/fdtput
QEMU_TARGET_LIST := riscv64-softmmu
QEMU_BIN ?= $(QEMU_BUILD)/qemu-system-riscv64
OPENSBI_PATH ?= $(ROOT)/opensbi
OPENSBI_OUT := $(OUT_PATH)/opensbi
OPENSBI_CONFIG := $(OPENSBI_OUT)/platform/generic/kconfig/.config
OPENSBI_FW := $(OPENSBI_OUT)/platform/generic/firmware/fw_jump.bin
NM := $(RISCV64_CROSS_COMPILE)nm
LINUX_IMAGE := $(LINUX_PATH)/arch/riscv/boot/Image
ROOTFS := $(ROOT)/out-br/images/rootfs.cpio.gz

# These values also determine the generated DT and must agree with its policy.
QEMU_CPU := rv64,h=off,v=off,sstc=off,smstateen=off,smcdeleg=off,ssccfg=off
QEMU_CPU := $(QEMU_CPU),smctr=off,ssctr=off,smepmp=off,zkr=on,pmp=on
QEMU_CPU := $(QEMU_CPU),smaia=on,ssaia=on,f=on,d=on,mmu=on
QEMU_BOARD_ARGS := -machine virt,aia=aplic-imsic -accel tcg
QEMU_BOARD_ARGS += -cpu $(QEMU_CPU) -smp 1 -m 256M

.PHONY: all clean optee-os optee-os-clean linux linux-defconfig
.PHONY: linux-defconfig-clean linux-clean opensbi opensbi-clean
.PHONY: qemu qemu-clean device-trees images run run-only check check-only
all: images
clean: optee-os-clean linux-clean opensbi-clean qemu-clean

define check-size
	test -s $(1) && test $$(stat -c %s $(1)) -le $$(($(2)))
endef

$(BINARIES_PATH) $(DTS_OUT):
	mkdir -p $@

OPTEE_OS_COMMON_FLAGS += ARCH=riscv
OPTEE_OS_COMMON_FLAGS += CFG_OPTEE_CONFIG=$(BOARD_PATH)/optee.conf.mk
optee-os: optee-os-common
optee-os-clean: optee-os-clean-common

LINUX_DEFCONFIG_COMMON_ARCH := riscv
LINUX_DEFCONFIG_COMMON_FILES := $(LINUX_PATH)/arch/riscv/configs/defconfig \
	$(BUILD_PATH)/kconfigs/qemu_riscv64_rpmi.conf
LINUX_COMMON_FLAGS += ARCH=riscv
LINUX_COMMON_TARGETS := Image
LINUX_CLEAN_COMMON_FLAGS += ARCH=riscv
linux: linux-common
linux-defconfig: $(LINUX_PATH)/.config
linux-defconfig-clean: linux-defconfig-clean-common
linux-clean: linux-clean-common

# Use Buildroot's host tools, without building a second QEMU or kernel there.
$(DTC) $(FDTGET) $(FDTPUT): | buildroot
	@test -x $@

OPENSBI_FLAGS := PLATFORM=generic O=$(OPENSBI_OUT)
# OpenSBI enables its debug build for any nonempty DEBUG value.
OPENSBI_FLAGS += DEBUG=$(filter 1,$(DEBUG))
OPENSBI_FLAGS += CROSS_COMPILE=$(CROSS_COMPILE_NS_KERNEL)
OPENSBI_FLAGS += DTC=$(DTC) PLATFORM_RISCV_XLEN=64
OPENSBI_FLAGS += PLATFORM_RISCV_ISA=rv64imafdc_zicsr_zifencei
OPENSBI_FLAGS += FW_TEXT_START=0x80000000 FW_DYNAMIC=n FW_PAYLOAD=n FW_JUMP=y
OPENSBI_FLAGS += FW_JUMP_ADDR=0x8e000000 FW_JUMP_FDT_ADDR=0x8f000000
$(OPENSBI_CONFIG): $(BOARD_PATH)/opensbi.conf \
		$(OPENSBI_PATH)/platform/generic/configs/defconfig
	mkdir -p $(@D)
	cd $(OPENSBI_PATH) && \
		OPENSBI_SRC_DIR=$(OPENSBI_PATH) OPENSBI_PLATFORM=generic \
		OPENSBI_PLATFORM_SRC_DIR=$(OPENSBI_PATH)/platform/generic \
		KCONFIG_CONFIG=$@ $(PYTHON3) scripts/Kconfiglib/defconfig.py \
		--kconfig Kconfig $<
opensbi: $(OPENSBI_CONFIG) $(DTC)
	$(MAKE) -C $(OPENSBI_PATH) $(OPENSBI_FLAGS)
opensbi-clean:
	rm -rf $(OPENSBI_OUT)

$(QEMU_BIN): | qemu
	@test -x $@

# Derive the three policy DTs from the same hart and board used at runtime.
$(DTS_OUT)/.stamp: $(BOARD_PATH)/prepare-dts.py \
		$(BUILD_PATH)/qemu_riscv64_rpmi.mk $(QEMU_BIN) | $(DTC) $(DTS_OUT)
	$(QEMU_BIN) $(QEMU_BOARD_ARGS) \
		-machine dumpdtb=$(DTS_OUT)/qemu-virt.dtb -bios none \
		-nodefaults -display none -serial none -monitor none -S
	$(PYTHON3) $< --dtc $(DTC) --fdtget $(FDTGET) --fdtput $(FDTPUT) \
		$(DTS_OUT)/qemu-virt.dtb $(DTS_OUT)
	touch $@
$(DTS_OUT)/firmware.dtb $(DTS_OUT)/linux.dtb: $(DTS_OUT)/%.dtb: \
		$(BOARD_PATH)/%.dts $(DTS_OUT)/.stamp
	$(DTC) -I dts -O dtb -i $(DTS_OUT) -p 65536 -o $@ $<
$(DTS_OUT)/optee.dtb: $(BOARD_PATH)/optee.dts $(DTS_OUT)/.stamp
	$(DTC) -I dts -O dtb -i $(DTS_OUT) -S 65536 -o $@ $<
device-trees: $(DTS_OUT)/firmware.dtb $(DTS_OUT)/linux.dtb $(DTS_OUT)/optee.dtb

# Stage only after checking the fixed-address loader slots.
images: optee-os linux opensbi buildroot device-trees | $(BINARIES_PATH)
	$(call check-size,$(OPENSBI_FW),0x200000)
	$(call check-size,$(LINUX_IMAGE),0x3e00000)
	$(call check-size,$(ROOTFS),0x4000000)
	$(call check-size,$(OPTEE_OS_BIN),0xf00000)
	$(call check-size,$(DTS_OUT)/linux.dtb,0x100000)
	$(call check-size,$(DTS_OUT)/optee.dtb,0x10000)
	$(call check-size,$(DTS_OUT)/firmware.dtb,0x100000)
	@fw_end=$$($(NM) $(OPENSBI_FW:.bin=.elf) | \
		awk '$$3 == "_fw_end" { print "0x" $$1 }'); \
		stack=$$(sed -n 's/CONFIG_DEFAULT_HART_STACK_SIZE=//p' \
		$(OPENSBI_CONFIG)); \
		test -n "$$fw_end" && test -n "$$stack" && \
		test $$((fw_end + stack + 0x40000)) -le $$((0x80200000))
	@tee_end=$$($(NM) $(OPTEE_OS_BIN:.bin=.elf) | \
		awk '$$3 == "__end" { print "0x" $$1 }'); \
		test -n "$$tee_end" && test $$((tee_end)) -le $$((0x8ef00000))
	@linux_start=$$($(NM) $(LINUX_PATH)/vmlinux | \
		awk '$$3 == "_text" { print "0x" $$1 }'); \
		linux_end=$$($(NM) $(LINUX_PATH)/vmlinux | \
		awk '$$3 == "_end" { print "0x" $$1 }'); \
		test -n "$$linux_start" && test -n "$$linux_end" && \
		test $$((linux_end - linux_start)) -le $$((0x3e00000))
	cp $(DTS_OUT)/linux.dtb $(BINARIES_PATH)/linux.dtb
	$(FDTPUT) -t x $(BINARIES_PATH)/linux.dtb /chosen linux,initrd-start \
		0 84000000
	$(FDTPUT) -t x $(BINARIES_PATH)/linux.dtb /chosen linux,initrd-end \
		0 $$(printf '%x' $$((0x84000000 + $$(stat -c %s $(ROOTFS)))))
	ln -sf $(LINUX_IMAGE) $(BINARIES_PATH)/Image
	ln -sf $(ROOTFS) $(BINARIES_PATH)/rootfs.cpio.gz
	ln -sf $(OPENSBI_FW) $(BINARIES_PATH)/fw_jump.bin
	ln -sf $(OPTEE_OS_BIN) $(BINARIES_PATH)/tee.bin
	ln -sf $(DTS_OUT)/firmware.dtb $(BINARIES_PATH)/firmware.dtb
	ln -sf $(DTS_OUT)/optee.dtb $(BINARIES_PATH)/optee.dtb

QEMU_RUN_ARGS := $(QEMU_BOARD_ARGS) -display none -monitor none -serial stdio
QEMU_RUN_ARGS += -nic none -no-reboot -netdev user,id=net0,restrict=on
QEMU_RUN_ARGS += -device virtio-net-device,netdev=net0
QEMU_RUN_ARGS += -bios fw_jump.bin -dtb firmware.dtb
QEMU_RUN_ARGS += -device loader,file=Image,addr=0x80200000,force-raw=on
QEMU_RUN_ARGS += -device loader,file=rootfs.cpio.gz,addr=0x84000000,force-raw=on
QEMU_RUN_ARGS += -device loader,file=linux.dtb,addr=0x8d000000,force-raw=on
QEMU_RUN_ARGS += -device loader,file=tee.bin,addr=0x8e000000,force-raw=on
QEMU_RUN_ARGS += -device loader,file=optee.dtb,addr=0x8ef00000,force-raw=on
run: images
	$(MAKE) -f $(firstword $(MAKEFILE_LIST)) run-only
run-only:
	cd $(BINARIES_PATH) && $(QEMU_BIN) $(QEMU_RUN_ARGS)

TIMEOUT ?= 3600
CHECK_TESTS ?= all
check: images
	$(MAKE) -f $(firstword $(MAKEFILE_LIST)) check-only
check-only:
	cd $(BINARIES_PATH) && QEMU=$(QEMU_BIN) \
		QEMU_CHECK_ARGS='$(QEMU_RUN_ARGS)' \
		expect $(BUILD_PATH)/qemu-riscv64-rpmi-check.exp \
		--tests $(CHECK_TESTS) --timeout $(TIMEOUT) \
		--xtest-args '$(XTEST_ARGS)'
