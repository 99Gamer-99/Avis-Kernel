GOOSE ?= ../goose/build/goose
CC = gcc
LD = ld
QEMU ?= $(or $(wildcard ../avis-tools/qemu-system-x86_64),qemu-system-x86_64)
ARCH := arch/x86_64
SOURCES := kernel.goose $(wildcard src/*.goose src/format/*.goose)
ARCH_OBJECTS := build/boot.o build/serial.o build/context.o
OBJECTS := $(ARCH_OBJECTS) build/interrupts.o build/preempt.o build/spaces.o build/ata.o build/virtio.o build/application.o build/entry.o build/kernel.o
LDFLAGS := -m elf_x86_64 -nostdlib --gc-sections --build-id=none -T $(ARCH)/kernel.ld
CFLAGS := -m64 -std=gnu11 -Os -ffreestanding -fstack-protector-all -mstack-protector-guard=global \
          -fstack-clash-protection -fno-strict-overflow -fno-pie \
          -mno-red-zone -mgeneral-regs-only -fno-asynchronous-unwind-tables \
          -ffunction-sections -fdata-sections -Wall -Wextra -Werror
.DELETE_ON_ERROR:

.PHONY: all clean check boot-test abi-test fault-test memory-test security-test app-test test
all: avis-kernel build/avis-aslr

build:
	mkdir -p $@

build/kernel.c build/kernel.h &: $(SOURCES) $(GOOSE) Makefile | build
	$(GOOSE) -DGS_MAX_STACKS=0 --include avis_runtime.h \
	    --header build/kernel.h -o build/kernel.c kernel.goose

# Goose strings are length-delimited byte arrays, without a trailing NUL.
build/kernel.o: build/kernel.c $(ARCH)/avis_runtime.h Makefile
	$(CC) $(CFLAGS) -I$(ARCH) -Wno-unused-function -Wno-unused-const-variable \
	    -Wno-unterminated-string-initialization -c $< -o $@

build/entry.o: $(ARCH)/entry.c build/kernel.h Makefile
	$(CC) $(CFLAGS) -Ibuild -c $< -o $@

build/%.o: $(ARCH)/%.S Makefile | build
	$(CC) -m64 -c $< -o $@

avis-kernel: $(OBJECTS) $(ARCH)/kernel.ld
	$(LD) $(LDFLAGS) $(OBJECTS) -o $@

.PHONY: aslr
aslr: build/avis-aslr
build/avis-aslr: build/relocate.o $(OBJECTS) $(ARCH)/kernel.ld $(ARCH)/relocate.py
	$(LD) $(LDFLAGS) --emit-relocs build/relocate.o $(OBJECTS) -o build/slide.elf
	python3 -B $(ARCH)/relocate.py build/slide.elf $@

build/abi-test: $(ARCH_OBJECTS) build/abi_test.o $(ARCH)/kernel.ld
	$(LD) $(LDFLAGS) $(ARCH_OBJECTS) build/abi_test.o -o $@

check: avis-kernel
	$(GOOSE) run -g tests.goose
	python3 tests/check_elf.py avis-kernel
	python3 tests/test_check_elf.py avis-kernel

boot-test: avis-kernel
	python3 tests/boot.py $(QEMU) avis-kernel

abi-test: build/abi-test
	python3 tests/boot.py $(QEMU) build/abi-test --abi

fault-test:
	python3 tests/test_boot.py $(abspath $(GOOSE)) $(QEMU)

memory-test: avis-kernel
	for ram in 128 512 1024 4096 8192; do python3 tests/boot.py $(QEMU) avis-kernel --ram $$ram || exit 1; done
	python3 -B tests/ram.py $(abspath $(GOOSE)) $(QEMU)
	python3 tests/boot.py $(QEMU) avis-kernel --module

security-test: avis-kernel
	python3 -B tests/security.py $(abspath $(GOOSE)) $(QEMU)

FAULT_PROGS := $(addprefix build/,READ WRITE SPIN BRK_HIGH BRK_SHRINK HEAP_NX MP_RO MP_NX STACK_LOW STACK_HIGH)
app-test: build/hello-libc build/libc-contract build/brk-limit build/fp $(FAULT_PROGS) avis-kernel build/hello-static build/hello-exit170 build/contract
	python3 -B tests/apps.py $(QEMU) avis-kernel
	python3 -B tests/libc.py $(QEMU) avis-kernel
	python3 -B tests/size_limits.py $(abspath $(GOOSE)) $(QEMU)
	python3 -B tests/test_apps.py $(abspath $(GOOSE)) $(QEMU)

test: check boot-test abi-test memory-test fault-test security-test app-test read-test mmap-test process-test disk-test net-test dynamic-probe hardware-test appimage-test disk-tools-test quota-test entropy-test rights-test identity-test permissions-test paths-test media-test aslr-test protection-test library-test resources-test

.PHONY: resources-test
resources-test: avis-kernel build/resources build/hello-static
	python3 -B tests/resources.py $(abspath $(GOOSE)) $(QEMU)

.PHONY: library-test
library-test: avis-kernel build/avis-aslr build/dyn-map build/hello-static
	python3 -B tests/library.py $(abspath $(GOOSE)) $(QEMU)

.PHONY: protection-test
protection-test: avis-kernel build/hello-static
	python3 -B tests/protection.py $(abspath $(GOOSE)) $(QEMU)

.PHONY: aslr-test
aslr-test: build/avis-aslr build/slides build/hello-static build/hello-dyn
	python3 tests/check_elf.py build/avis-aslr
	python3 tests/test_check_elf.py build/avis-aslr
	python3 -B tests/slides.py $(abspath $(GOOSE)) $(QEMU)

.PHONY: read-test mmap-test
.NOTPARALLEL: test
.PHONY: hardware-test iso
hardware-test: avis-kernel build/hw-input build/hello-static build/hw-scroll iso
	python3 -B tests/hardware.py $(abspath $(GOOSE)) $(QEMU)

build/cdboot.o: $(ARCH)/cdboot.S Makefile | build
	$(CC) -m64 -Wa,-mx86-used-note=no -c $< -o $@

build/cdboot.bin: build/cdboot.o
	$(LD) -m elf_x86_64 -Ttext 0x7c00 --oformat binary -o $@ $<

iso: build/avis.iso
build/avis.iso: tests/iso.py build/cdboot.bin avis-kernel build/hello-static
	python3 -B tests/iso.py

.PHONY: dynamic-probe
dynamic-probe: build/dyn-fork avis-kernel build/hello-static build/hello-dyn build/hello-math
	python3 -B tests/dynamic.py $(abspath $(GOOSE)) $(QEMU)

build/hello-dyn build/dyn-fork: build/%: tests/progs/%.c Makefile | build
	$(CC) -O1 $< -o $@

build/dyn-map build/hello-math: build/%: tests/progs/%.c Makefile | build
	$(CC) -O1 $< -lm -o $@

.PHONY: net-test
net-test: build/net-double avis-kernel build/net-echo build/net-contract build/net-http build/net-udp build/net-pair
	python3 -B tests/network.py $(abspath $(GOOSE)) $(QEMU)

.PHONY: disk-test disk-tools-test
disk-tools-test: avis-kernel build/disk-wide build/tiny build/file-write
	python3 -B tests/disk_tools.py $(QEMU)

build/tiny: tests/progs/hello-static.S Makefile | build
	$(CC) $(PROGFLAGS) -Wl,-z,noseparate-code $< -o $@

disk-test: build/large-elf build/disk-large build/hello-libc build/disk-wide build/tiny avis-kernel build/file-write build/disk-contract build/fork-map build/hello-static
	python3 -B tests/wide.py $(abspath $(GOOSE)) $(QEMU)
	python3 -B tests/disk.py $(abspath $(GOOSE)) $(QEMU)
	python3 -B tests/large.py $(abspath $(GOOSE)) $(QEMU)

.PHONY: media-test
media-test: avis-kernel build/media build/hello-static build/hello-dyn
	python3 -B tests/media.py $(abspath $(GOOSE)) $(QEMU)

.PHONY: paths-test
paths-test: avis-kernel build/paths build/hello-static
	python3 -B tests/paths.py $(abspath $(GOOSE)) $(QEMU)

.PHONY: permissions-test
permissions-test: avis-kernel build/permissions build/hello-static
	python3 -B tests/permissions.py $(abspath $(GOOSE)) $(QEMU)

.PHONY: identity-test
identity-test: avis-kernel build/identity build/hello-static
	python3 -B tests/identity.py $(abspath $(GOOSE)) $(QEMU)

.PHONY: rights-test
rights-test: avis-kernel build/rights build/hello-static
	python3 -B tests/rights.py $(abspath $(GOOSE)) $(QEMU)

.PHONY: entropy-test
entropy-test: avis-kernel build/entropy build/hello-static build/hello-dyn build/libc-contract
	python3 -B tests/entropy.py $(abspath $(GOOSE)) $(QEMU)

.PHONY: quota-test
quota-test: build/quota build/hello-static build/SPIN avis-kernel
	python3 -B tests/quotas.py $(abspath $(GOOSE)) $(QEMU)

.PHONY: process-test
process-test: build/adopt avis-kernel build/hello-static build/hello-libc build/exec-test build/fork-tree build/fork-fault build/proc-contract build/clone-contract build/fork-map build/rotation
	python3 -B tests/processes.py $(abspath $(GOOSE)) $(QEMU)
	python3 -B tests/rotation.py $(abspath $(GOOSE)) $(QEMU)

mmap-test: avis-kernel build/hello-static build/mmap-test build/mmap-file build/mmap-contract build/mmap-fault
	python3 -B tests/vm.py $(abspath $(GOOSE)) $(QEMU)
read-test: avis-kernel build/hello-static build/hello-read build/read-contract
	python3 -B tests/fileio.py $(QEMU) avis-kernel
	python3 -B tests/test_files.py $(abspath $(GOOSE)) $(QEMU)

# Two copies plus the full hello-libc volume must fit below 4 MiB.
# Strip only this caller. Its code and the exec target stay unchanged.
build/exec-test: tests/progs/exec-test.c Makefile | build
	$(CC) -static -s -O1 -no-pie -fno-pie -Wl,--build-id=none $< -o $@

build/%: tests/progs/%.c Makefile | build
	$(CC) -static -O1 -no-pie -fno-pie -Wl,--build-id=none $< -o $@

build/%: tests/progs/%.S Makefile | build
	$(CC) $(PROGFLAGS) $< -o $@

clean:
	$(RM) -r build avis-kernel

PROGFLAGS := -nostdlib -static -s -no-pie -Wl,--build-id=none,-z,noexecstack
build/hello-static build/contract build/libc-contract: build/%: tests/progs/%.S Makefile | build
	$(CC) $(PROGFLAGS) $< -o $@

build/hello-exit170: tests/progs/hello-static.S Makefile | build
	$(CC) $(PROGFLAGS) -DEXIT170 $< -o $@

$(FAULT_PROGS): tests/progs/fault.S Makefile | build
	$(CC) $(PROGFLAGS) -D$(@F) $< -o $@

build/hello-libc: tests/progs/hello-libc.c Makefile | build
	gcc -static -O1 -no-pie -fno-pie -Wl,--build-id=none $< -o $@
	test $$(stat -c %s $@) -le 1048576

# Three LOAD pages (headers, code, high BSS). Omit the optional ISA note page.
build/brk-limit: tests/progs/brk-limit.S Makefile | build
	$(CC) $(PROGFLAGS) -Wa,-mx86-used-note=no -Wl,-Tbss=0x3fdff000 $< -o $@

build/fp: tests/progs/fp.S Makefile | build
	$(CC) $(filter-out -s,$(PROGFLAGS)) $< -o $@

.PHONY: appimage-test
appimage-test: build/hello-libc avis-kernel build/tmp-limit build/avis-appimage build/app-code build/hello-static
	python3 -B tests/appimage/make_fixture.py
	python3 -B tests/tmp_limits.py $(abspath $(GOOSE)) $(QEMU)
	python3 -B tests/test_package.py $(CC) $(QEMU)

build/avis-appimage: tests/appimage/avis-appimage.c $(wildcard tests/appimage/*.h) Makefile | build
	$(CC) -Werror -Wall -Wextra -static -O1 -no-pie -fno-pie -Wl,--build-id=none $< -o $@

build/app-code: tests/appimage/AppRun.S Makefile | build
	$(CC) -c $< -o build/AppRun.o
	objcopy -j .text -O binary build/AppRun.o $@
