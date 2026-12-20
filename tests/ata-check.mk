# Optional, independent check. Use with the original Makefile. No changes
# to the production source tree, the original driver or any test runner.
AVIS_BUSY_ASM := $(dir $(lastword $(MAKEFILE_LIST)))ata-busy.S
.PHONY: ata-check
ata-check: avis-kernel build/rights build/hello-static $(AVIS_BUSY_ASM)
	@set -eu; \
	src=$(ARCH)/ata.S; d=$$(mktemp -d build/ata-check.XXXXXXXX); \
	test "$$(grep -Fxc '    je .Lready\@' "$$src")" = 1; \
	test "$$(grep -Fxc '    mov $$8388608,%ecx' "$$src")" = 1; \
	sed -e '/^    je \.Lready/r $(AVIS_BUSY_ASM)' -e '/^    je \.Lready/d' "$$src" > "$$d/long.S"; \
	sed 's/mov \$$8388608,%ecx/mov $$500000,%ecx/' "$$d/long.S" > "$$d/short.S"; \
	test "$$(grep -Fxc '    mov $$500000,%ecx' "$$d/short.S")" = 1; \
	probe() { python3 -B tests/rights.py probe "$(QEMU)" "$$1" ata-short; }; \
	probe avis-kernel > "$$d/normal"; grep -Fxq OK "$$d/normal"; \
	echo 'Original AD01 data, delayed write and cleanup OK'; \
	for v in short long; do \
	    $(CC) -m64 -c "$$d/$$v.S" -o "$$d/ata.o"; \
	    $(LD) $(LDFLAGS) $(subst build/ata.o,$$d/ata.o,$(OBJECTS)) -o "$$d/$$v.elf"; \
	done; \
	rc=0; probe "$$d/short.elf" > "$$d/short" || rc=$$?; \
	test "$$rc" = 1; grep -Fxq 'exit 91' "$$d/short"; \
	probe "$$d/long.elf" > "$$d/long"; grep -Fxq OK "$$d/long"; \
	echo 'AD01 fixed hold: 500000 -> exit 91, 8388608 -> OK, restored image bytes and cleanup OK'; \
	$(RM) "$$d/long.S" "$$d/short.S" "$$d/ata.o" "$$d/short.elf" "$$d/long.elf" \
	    "$$d/normal" "$$d/short" "$$d/long"; rmdir "$$d"
