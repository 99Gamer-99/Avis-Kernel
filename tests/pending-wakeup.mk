AVIS_LATCH := $(dir $(lastword $(MAKEFILE_LIST)))pending-wakeup.S
.PHONY: pending-wakeup
pending-wakeup: avis-kernel $(AVIS_LATCH)
	@set -eu; \
	src=$(ARCH)/interrupts.S; work=$$(mktemp -d build/pending-wakeup.XXXXXXXX); \
	test "$$(grep -Fxc '    movb $$1, irq_pending(%rip)' "$$src")" = 1; \
	sed '/^    movb \$$1, irq_pending(%rip)$$/r $(AVIS_LATCH)' "$$src" > "$$work/interrupts.S"; \
	grep -Fq '.Lwait_pending_probe:' "$$work/interrupts.S"; \
	$(CC) -m64 -I$(ARCH) -c "$$work/interrupts.S" -o "$$work/interrupts.o"; \
	$(LD) $(LDFLAGS) $(subst build/interrupts.o,$$work/interrupts.o,$(OBJECTS)) -o "$$work/paused.elf"; \
	python3 -B tests/boot.py "$(QEMU)" "$$work/paused.elf" --pending-irq; \
	$(RM) "$$work/interrupts.S" "$$work/interrupts.o" "$$work/paused.elf"; rmdir "$$work"
