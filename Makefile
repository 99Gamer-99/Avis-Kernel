GOOSE ?= ../goose/build/goose
CC = gcc
LD = ld
QEMU ?= $(or $(wildcard ../avis-tools/qemu-system-x86_64),qemu-system-x86_64)
ARCH := arch/x86_64
SOURCES := kernel.goose $(wildcard src/*.goose src/format/*.goose)
OBJECTS := build/boot.o build/entry.o build/kernel.o
CFLAGS := -m64 -std=gnu11 -Os -ffreestanding -fno-stack-protector -fno-pie \
          -mno-red-zone -mgeneral-regs-only -fno-asynchronous-unwind-tables \
          -ffunction-sections -fdata-sections -Wall -Wextra -Werror
.DELETE_ON_ERROR:

.PHONY: all clean check boot-test
all: avis-kernel

build:
	mkdir -p $@

build/kernel.c build/kernel.h &: $(SOURCES) $(GOOSE) Makefile | build
	$(GOOSE) -DGS_MAX_STACKS=0 --include avis_runtime.h \
	    --header build/kernel.h -o build/kernel.c kernel.goose

build/kernel.o: build/kernel.c $(ARCH)/avis_runtime.h Makefile
	$(CC) $(CFLAGS) -I$(ARCH) -Wno-unused-function -Wno-unused-const-variable -c $< -o $@

build/entry.o: $(ARCH)/entry.c build/kernel.h Makefile
	$(CC) $(CFLAGS) -Ibuild -c $< -o $@

build/boot.o: $(ARCH)/boot.S Makefile | build
	$(CC) -m64 -c $< -o $@

avis-kernel: $(OBJECTS) $(ARCH)/kernel.ld
	$(LD) -m elf_x86_64 -nostdlib --gc-sections --build-id=none -T $(ARCH)/kernel.ld $(OBJECTS) -o $@

check: avis-kernel
	$(GOOSE) run -g tests.goose
	python3 tests/check_elf.py avis-kernel

boot-test: avis-kernel
	python3 tests/boot.py $(QEMU) avis-kernel

clean:
	$(RM) -r build avis-kernel
