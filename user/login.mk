# Optional, pinned third-party user-space libraries. No hosted C runtime.
TTY_DIR = build/tty
TTY_MONO = 40904ada5c7ee4f7741733e38b69a30a4b0561cbffba5ffe7c2dce16136d540251ec0d9056ff606510d3b5b708fb8a40db7e0870d4a0b2dc17ba2bfb880f8965
TTY_QR = 0cdf0873e71aed124fc7357da86fb26f23fd26432f94c9752fa5a044085b26e5aece2115134d0e50213ff24be7c55818e7dec31205a68751065bc82ab0c2c6ac
TTY_FLAGS = -ffreestanding -mgeneral-regs-only -fno-stack-protector -fno-pie -ffunction-sections -fdata-sections -fno-asynchronous-unwind-tables
$(TTY_DIR): | build
	mkdir -p $@

$(TTY_DIR)/monocypher-4.0.3.tar.gz: | $(TTY_DIR)
	curl -fsS --max-time 60 -o $@ https://monocypher.org/download/monocypher-4.0.3.tar.gz
$(TTY_DIR)/qrcode.tar.gz: | $(TTY_DIR)
	curl -fsS --max-time 60 -o $@ https://codeload.github.com/nayuki/QR-Code-generator/tar.gz/refs/tags/v1.8.0
$(TTY_DIR)/monocypher.o: $(TTY_DIR)/monocypher-4.0.3.tar.gz user/login.mk
	echo '$(TTY_MONO)  $<' | sha512sum -c -
	tar -xzf $< -C $(TTY_DIR) --strip-components=2 monocypher-4.0.3/src/monocypher.c monocypher-4.0.3/src/monocypher.h
	$(CC) $(TTY_FLAGS) -O3 -c $(TTY_DIR)/monocypher.c -o $@
$(TTY_DIR)/qrcodegen.o: $(TTY_DIR)/qrcode.tar.gz user/login.mk
	echo '$(TTY_QR)  $<' | sha512sum -c -
	tar -xzf $< -C $(TTY_DIR) --strip-components=2 QR-Code-generator-1.8.0/c/qrcodegen.c QR-Code-generator-1.8.0/c/qrcodegen.h
	$(CC) $(TTY_FLAGS) -DNDEBUG -Os -c $(TTY_DIR)/qrcodegen.c -o $@
$(TTY_DIR)/login.c: user/login.goose user/shell.goose user/wifi.goose user/login.mk $(GOOSE) | $(TTY_DIR)
	$(GOOSE) -DGS_MAX_STACKS=0 --header $(TTY_DIR)/login.h -o $@ $<
build/avis-login: $(TTY_DIR)/login.c user/start.S user/login.S $(TTY_DIR)/monocypher.o $(TTY_DIR)/qrcodegen.o build/hello-static
	$(CC) $(PROGFLAGS) $(TTY_FLAGS) -DAVIS_LOGIN -Os -Wl,--gc-sections $(filter-out build/hello-static,$^) -o $@

.PHONY: login-image console-login login-test
login-image: build/avis-login.img
build/avis-login.img: build/net/curl tools/system.goose build/system-boot.bin build/avis-hd build/avis-login build/hello-static build/merhaba.exe
	@set -eu; d=$$(mktemp -d build/login.XXXXXXXX); \
	$(GOOSE) run -g tools/system.goose -- "$$d/seed" --login; \
	test "$$(stat -c %s "$$d/seed")" = 16777216; \
	mv -fT "$$d/seed" $@; rmdir "$$d"
# An optional unmodified, externally packaged CLI. No BusyBox in the base seed.
TTY_DEB = busybox-static_1.35.0-4+deb12u1+b1_amd64.deb
TTY_BUSYBOX = 3d3fdbe91d4660c873e14b092c213fe81c1da6362daa236eb25d0171eb108744
$(TTY_DIR)/busybox.deb: | $(TTY_DIR)
	curl -fsS --max-time 60 -o $@ https://deb.debian.org/debian/pool/main/b/busybox/$(TTY_DEB)
$(TTY_DIR)/busybox: $(TTY_DIR)/busybox.deb user/login.mk
	echo '$(TTY_BUSYBOX)  $<' | sha256sum -c -
	ar p $< data.tar.xz | tar -xJOf - ./bin/busybox > $@.tmp
	mv -fT $@.tmp $@
build/avis-login-busybox.img: tools/rescue.goose build/avis-login.img $(TTY_DIR)/busybox
	@set -eu; d=$$(mktemp -d build/cli.XXXXXXXX); \
	$(GOOSE) run -g tools/rescue.goose -- build/avis-login.img build/avis-login.img "$$d/seed" /busybox $(TTY_DIR)/busybox; \
	test "$$(stat -c %s "$$d/seed")" = 16777216; \
	mv -fT "$$d/seed" $@; rmdir "$$d"

# Create once, never overwrite the user's enrolled image on rebuild or clean.
.PHONY: console-login-busybox login-busybox
login-busybox: build/avis-login-busybox.img
.avis-login.img: SEED = build/avis-login.img
.avis-login-busybox.img: SEED = build/avis-login-busybox.img
.avis-login.img: | build/avis-login.img
.avis-login-busybox.img: | build/avis-login-busybox.img
.avis-login.img .avis-login-busybox.img:
	@set -eu; umask 077; d=$$(mktemp -d .avis-new.XXXXXXXX); \
	trap 'rm -f -- "$$d/new"; rmdir "$$d"' EXIT; \
	cp -- "$(SEED)" "$$d/new"; ln -T -- "$$d/new" "$@"
console-login: .avis-login.img
console-login-busybox: .avis-login-busybox.img
console-login console-login-busybox:
	@test -f "$<" && test ! -L "$<" && test "$$(stat -c %s -- "$<")" = 16777216 && \
	    test "$$(dd if="$<" bs=1 skip=528 count=8 status=none)" = AVLGN001 || { echo "Invalid login image" >&2; exit 1; }
	$(QEMU) $(WIRED_MACHINE) -serial mon:stdio -boot c \
	    -drive if=ide,index=0,format=raw,file=$<

login-test: build/avis-system.img build/avis-login.img build/avis-login-busybox.img tests/login.py
	python3 -B -u tests/login.py "$(QEMU)" "$(GOOSE)"

.PHONY: login-negative
login-negative: build/avis-login.img tests/login_mutations.py tests/login.py
	python3 -B -u tests/login_mutations.py "$(QEMU)" "$(GOOSE)"

build/net/curl: tools/build-curl.sh | build
	@mkdir -p build/net
	@bash $< >build/net/build.log 2>&1 || { tail -40 build/net/build.log >&2; exit 1; }
	@head -4 build/net/build.log

.PHONY: wired-test internet-test
build/net-wired-pie: tests/progs/net-wired.c user/login.mk | build
	$(CC) -O1 -fPIE -pie $< -o $@

wired-test: build/avis-login.img build/net-wired build/net-wired-pie avis-kernel build/avis-sh tests/internet.py
	python3 -B -u tests/internet.py "$(QEMU)" "$(GOOSE)" local $(WIRED_NIC)
internet-test: build/avis-login.img tests/internet.py
	python3 -B -u tests/internet.py "$(QEMU)" "$(GOOSE)" external $(WIRED_NIC)
