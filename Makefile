GOOSE ?= ../goose/build/goose
CC = gcc
LD = ld
QEMU ?= $(or $(wildcard ../avis-tools/qemu-system-x86_64),qemu-system-x86_64)
ARCH := arch/x86_64
SOURCES := kernel.goose $(wildcard src/*.goose src/format/*.goose)
ARCH_OBJECTS := build/boot.o build/serial.o build/context.o
OBJECTS := $(subst build/boot.o,build/boot-duo.o,$(ARCH_OBJECTS)) build/interrupts.o build/preempt.o build/spaces.o build/ata.o build/virtio.o build/application.o build/entry.o build/kernel.o
LDFLAGS := -m elf_x86_64 -nostdlib --gc-sections --build-id=none -T $(ARCH)/kernel.ld
CFLAGS := -m64 -std=gnu11 -Os -ffreestanding -fstack-protector-all -mstack-protector-guard=global \
          -fstack-clash-protection -fno-strict-overflow \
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
# Use RIP-relative references for Goose data to keep the one-page ASLR table bounded.
build/kernel.o: build/kernel.c $(ARCH)/avis_runtime.h Makefile
	$(CC) $(CFLAGS) -fPIE -I$(ARCH) -Wno-unused-function -Wno-unused-const-variable \
	    -Wno-unterminated-string-initialization -c $< -o $@

build/entry.o: $(ARCH)/entry.c build/kernel.h Makefile
	$(CC) $(CFLAGS) -fno-pie -Ibuild -c $< -o $@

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
	$(MAKE) -f Makefile -f tests/pending-wakeup.mk pending-wakeup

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

test: check boot-test abi-test memory-test fault-test security-test app-test read-test mmap-test process-test disk-test net-test dynamic-probe hardware-test appimage-test disk-tools-test quota-test entropy-test rights-test identity-test permissions-test paths-test media-test aslr-test protection-test library-test resources-test console-test win-test duo-test tools-test system-test mask-fork-test linux-startup-test linux-tools-test thread-group-test login-reader-test tcp-listen-test

.PHONY: mask-fork-test
mask-fork-test: avis-kernel build/mask-fork
	python3 -B tests/mask_fork.py $(abspath $(GOOSE)) $(QEMU)

.PHONY: linux-tools-test
linux-tools-test: avis-kernel
	python3 -B tests/linux_tools.py $(QEMU) avis-kernel

.PHONY: linux-startup-test
linux-startup-test: avis-kernel build/linux-startup
	python3 -B tests/linux_startup.py $(QEMU) avis-kernel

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

.PHONY: rights-test ata-window-test
build/ata-window: tests/ata-window.S $(ARCH)/ata.S | build
	$(CC) -nostdlib -static -no-pie -Wl,--build-id=none,-z,noexecstack $< -o $@
ata-window-test: build/ata-window
	timeout 6 $<
	@echo 'ATA: 24 frozen PIT read/write cases, single and multiple sectors OK'
rights-test: avis-kernel build/rights build/hello-static ata-window-test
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

# A separate ring-3 text console. Keep the diagnostic CD and boot defaults.
.PHONY: console console-iso
build/sh.c: user/shell.goose $(GOOSE) Makefile | build
	$(GOOSE) -DGS_MAX_STACKS=0 --header build/sh.h -o $@ $<

build/avis-sh: build/sh.c user/start.S build/hello-static Makefile
	$(CC) $(PROGFLAGS) -Os -ffreestanding -mgeneral-regs-only -fno-stack-protector \
	    -fno-pie -ffunction-sections -fdata-sections -fno-asynchronous-unwind-tables \
	    -Wl,--gc-sections build/sh.c user/start.S -o $@

build/console-boot.o: $(ARCH)/cdboot.S Makefile | build
	$(CC) -m64 -Wa,-mx86-used-note=no -DAVIS_CONSOLE -c $< -o $@

build/avis-console.iso: tests/iso.py build/console-boot.o avis-kernel build/avis-sh
	mkdir -p build/console-cd/build
	$(LD) -m elf_x86_64 -Ttext 0x7c00 --oformat binary -o build/console-cd/build/cdboot.bin build/console-boot.o
	cp avis-kernel build/console-cd/
	cp build/avis-sh build/console-cd/build/hello-static
	cd build/console-cd && python3 -B ../../tests/iso.py
	mv build/console-cd/build/avis.iso $@

# Only select the virtual hardware here. CPU placement is checked separately.
AVIS_CPUS ?= 2
ifneq ($(AVIS_CPUS),1)
ifneq ($(AVIS_CPUS),2)
$(error AVIS_CPUS must be 1 or 2)
endif
endif
CONSOLE_MACHINE := -machine pc-i440fx-11.1,accel=tcg -cpu qemu64,+rdrand,+smep,+smap \
    -m 128M -smp $(AVIS_CPUS) -nodefaults -display none -no-reboot -nic none -vga std
WIRED_NIC := -netdev user,id=avis \
    -device virtio-net-pci,disable-modern=on,addr=0x5,mac=52:54:00:12:34:56,romfile=,netdev=avis,rx_queue_size=256,tx_queue_size=256
WIRED_MACHINE := $(subst -nic none,,$(CONSOLE_MACHINE)) $(WIRED_NIC)
console-iso: build/avis-console.iso
console: build/avis-console.iso
	$(QEMU) $(CONSOLE_MACHINE) -serial mon:stdio -boot d -cdrom $<

build/boot-duo.o: $(ARCH)/boot.S $(ARCH)/duo.S Makefile | build
	$(CC) -m64 -DAVIS_DUO -c $< -o $@

DUO_OBJECTS := $(subst build/boot.o,build/boot-duo.o,$(OBJECTS))
build/avis-duo: $(DUO_OBJECTS) $(ARCH)/kernel.ld
	$(LD) $(LDFLAGS) $(DUO_OBJECTS) -o $@

.PHONY: console-linux console-mixed console-disk
build/console.avfs: tests/progs/console-volume.S build/hello-static build/console-child build/SPIN \
        /usr/bin/printf /usr/bin/basename /usr/bin/dirname /usr/bin/true /usr/bin/false /usr/bin/id /usr/bin/cat \
        /lib64/ld-linux-x86-64.so.2 /usr/lib/libc.so.6 /usr/bin/echo /usr/bin/uname /usr/bin/pwd
	$(CC) -m64 -c $< -o build/volume.o
	objcopy -j .rodata -O binary build/volume.o $@

console-linux: avis-kernel build/avis-sh build/console.avfs
	$(QEMU) $(WIRED_MACHINE) -serial mon:stdio -kernel avis-kernel \
	    -initrd build/console.avfs,build/avis-sh -append 'avis-run console fs .'

build/mixed.avfs: tests/progs/console-volume.S build/console.avfs build/merhaba.exe build/win-library.exe
	$(CC) -m64 -DAVIS_MIXED -c $< -o build/mixed.o
	objcopy -j .rodata -O binary build/mixed.o $@

console-mixed: avis-kernel build/avis-sh build/mixed.avfs
	$(QEMU) $(CONSOLE_MACHINE) -serial mon:stdio -kernel avis-kernel \
	    -initrd build/mixed.avfs,build/avis-sh -append 'avis-run console fs .'

# Do not attach real devices or replace an existing volume.
build/console-disk/build/ad03.img: | build
	mkdir -p build/console-disk/build
	cd build/console-disk && python3 -B ../../tests/ad03.py
console-disk: avis-kernel build/avis-sh build/console-disk/build/ad03.img
	test -f build/console-disk/build/ad03.img && test ! -L build/console-disk/build/ad03.img
	$(QEMU) $(WIRED_MACHINE) -serial mon:stdio -kernel avis-kernel \
	    -initrd build/avis-sh -append 'avis-run console disk' \
	    -drive if=ide,index=0,format=raw,file=build/console-disk/build/ad03.img

WINLINK := lld-link /timestamp:0 /entry:mainCRTStartup /subsystem:console /fixed /nodefaultlib
build/console-win.obj: tests/progs/console-win.S | build
	llvm-mc --triple=x86_64-pc-windows-msvc -filetype=obj $< -o $@
build/%.lib: Makefile | build
	printf '%s\n' 'LIBRARY $*.dll' EXPORTS GetStdHandle WriteFile ExitProcess >build/$*.def
	llvm-dlltool -m i386:x86-64 -d build/$*.def -l $@
build/merhaba.exe: build/console-win.obj build/KERNEL32.lib
	$(WINLINK) /base:0x400000 /out:$@ $^
build/win-base.exe: build/console-win.obj build/KERNEL32.lib
	$(WINLINK) /base:0x600000 /out:$@ $^
build/win-flags.exe: build/console-win.obj build/KERNEL32.lib
	$(WINLINK) /base:0x400000 /section:.text,ERW /out:$@ $^
build/win-library.exe: build/console-win.obj build/UNKNOWN.lib
	$(WINLINK) /base:0x400000 /out:$@ $^

# A mutation build carries only the kernel sources. The integration cases
# are required for make test and for every standalone console test target.
ifneq ($(filter stream-test stream-probe console-stream test console-test win-test duo-test tools-test tools-positive tools-negative console-tools system-test system-transfer-test,$(MAKECMDGOALS)),)
include tests/console.mk
endif

# Build an immutable template. Each session receives a separate copy.
.PHONY: system-image console-system
system-image: build/avis-system.img

build/system-boot.bin: $(ARCH)/cdboot.S Makefile | build
	$(CC) -m64 -Wa,-mx86-used-note=no -DAVIS_SYSTEM -c $< -o build/system-boot.o
	$(LD) -m elf_x86_64 -Ttext 0x7c00 --oformat binary -o $@ build/system-boot.o

build/hd.o: $(ARCH)/ata.S
build/avis-hd: $(subst build/ata.o,build/hd.o,$(OBJECTS)) $(ARCH)/kernel.ld
	$(LD) $(LDFLAGS) $(subst build/ata.o,build/hd.o,$(OBJECTS)) -o $@

build/avis-system.img: tools/system.goose build/system-boot.bin build/avis-hd build/avis-sh build/hello-static build/merhaba.exe
	@set -eu; d=$$(mktemp -d build/image.XXXXXXXX); \
	$(GOOSE) run -g tools/system.goose -- "$$d/seed"; \
	test "$$(stat -c %s "$$d/seed")" = 16777216; \
	mv -fT "$$d/seed" $@; rmdir "$$d"

console-system: build/avis-system.img
	$(QEMU) $(WIRED_MACHINE) -serial mon:stdio -boot c \
	    -drive if=ide,index=0,format=raw,file=$<,snapshot=on

# Publish a new regular file on the output filesystem. Never truncate,
# rename over, or open an existing destination for writing.
.PHONY: system-recover system-get system-put login-recover login-put
system-recover system-put: tools/system.goose build/system-boot.bin build/avis-hd build/avis-sh build/hello-static build/merhaba.exe
login-recover login-put: build/avis-login.img
system-recover system-put system-get login-recover login-put: tools/rescue.goose
	@set -eu; umask 077; \
	: "$${AVIS_FROM:?set AVIS_FROM to an offline 16 MiB image}" "$${AVIS_TO:?set AVIS_TO to a new file}"; \
	test -f "$$AVIS_FROM" && test ! -L "$$AVIS_FROM" && test "$$(stat -c %s -- "$$AVIS_FROM")" = 16777216 || { echo "Invalid input image" >&2; exit 1; }; \
	if test -e "$$AVIS_TO" || test -L "$$AVIS_TO"; then echo "Destination exists" >&2; exit 1; fi; \
	d=$$(mktemp -d -- "$$(dirname -- "$$AVIS_TO")/.avis.XXXXXXXX"); \
	trap 'rm -f -- "$$d/seed" "$$d/out"; rmdir -- "$$d"' EXIT; \
	set --; \
	if test "$@" != system-recover && test "$@" != login-recover; then set -- "$${AVIS_PATH:?set AVIS_PATH to an absolute guest file name}"; fi; \
	if test "$@" = system-put || test "$@" = login-put; then \
	    : "$${AVIS_FILE:?set AVIS_FILE to a regular input file}"; \
	    test -f "$$AVIS_FILE" && test ! -L "$$AVIS_FILE" || { echo "Invalid input file" >&2; exit 1; }; \
	    set -- "$$@" "$$AVIS_FILE"; \
	fi; \
	if test "$@" = login-recover || test "$@" = login-put; then cp build/avis-login.img "$$d/seed"; \
	elif test "$@" != system-get; then $(GOOSE) run -g tools/system.goose -- "$$d/seed"; fi; \
	$(GOOSE) run -g tools/rescue.goose -- "$$AVIS_FROM" "$$d/seed" "$$d/out" "$$@"; \
	test -f "$$d/out" || exit 1; \
	if test "$@" != system-get; then test "$$(stat -c %s -- "$$d/out")" = 16777216; fi; \
	ln -T -- "$$d/out" "$$AVIS_TO"

# Keep kernel-only mutation builds independent of the login dependencies.
ifneq ($(filter build/net/curl internet-test wired-test tcp-delay-test console-login% login-% build/avis-login% .avis-login%,$(MAKECMDGOALS)),)
include user/login.mk
endif

ifneq ($(filter test stream-mutations stream-test stream-probe console-stream build/avis-paket build/avis-elf,$(MAKECMDGOALS)),)
include tests/stream.mk
endif

.PHONY: thread-group-test
thread-group-test: avis-kernel build/thread-group build/thread-abi
	python3 -B tests/thread_group.py $(QEMU) avis-kernel $(abspath $(GOOSE))

.PHONY: tcp-listen-test
tcp-listen-test: avis-kernel build/tcp-listen
	python3 -B tests/tcp_listen.py $(QEMU) avis-kernel

.PHONY: login-reader-test login-load-test
login-reader-test:
	python3 -B tests/login_reader.py

# Disposable login fixtures need the optional user-space packages.
login-load-test: login-reader-test build/avis-login.img
	python3 -B -u tests/login_load.py "$(QEMU)" $(AVIS_CPUS) $(WIRED_NIC)

.PHONY: cpu-work-test
cpu-work-test: avis-kernel build/cpu-work
	python3 -B tests/cpu_work.py "$(QEMU)" avis-kernel

.PHONY: linux-calls-test
linux-calls-test: avis-kernel build/rseq-abi build/signal-handler
	python3 -B tests/linux_calls.py "$(QEMU)" avis-kernel

.PHONY: cpu-parallel-test
cpu-parallel-test: avis-kernel build/cpu-work
	python3 -B tests/cpu_work.py "$(QEMU)" avis-kernel parallel

.PHONY: multi-lane-test
multi-lane-test: avis-kernel build/multi-lane
	python3 -B tests/multi_lane.py "$(QEMU)" avis-kernel

.PHONY: thread-time-test
thread-time-test: avis-kernel build/avis-aslr build/thread-time
	python3 -B tests/thread_time.py "$(QEMU)" avis-kernel $(abspath $(GOOSE))

.PHONY: parallel-guards-test
parallel-guards-test: avis-kernel build/linux-startup build/cpu-work
	python3 -B tests/parallel_guards.py "$(QEMU)" avis-kernel $(abspath $(GOOSE))

test: linux-calls-test cpu-work-test cpu-parallel-test multi-lane-test thread-time-test parallel-guards-test

.PHONY: tcp-delay-test
tcp-delay-test: build/avis-login.img
	python3 -B -u tests/syn_delay.py "$(QEMU)" $(AVIS_CPUS)
wired-test: tcp-delay-test
