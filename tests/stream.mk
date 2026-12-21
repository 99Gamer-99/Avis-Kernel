build/package.c: user/package.goose user/squash.goose user/elfstream.goose $(GOOSE) tests/stream.mk | build
	$(GOOSE) -DGS_MAX_STACKS=0 --header build/package.h -o $@ $<

build/avis-paket: build/package.c user/package.S tests/stream.mk
	$(CC) -fPIE -pie -Os -fno-strict-overflow -ffunction-sections -fdata-sections -s \
	    -Wno-unterminated-string-initialization -Wl,--gc-sections,--build-id=none,-z,noexecstack \
	    build/package.c user/package.S -lzstd -lz -llzma -o $@

build/program.c: user/program.goose user/elfstream.goose $(GOOSE) tests/stream.mk | build
	$(GOOSE) -DGS_MAX_STACKS=0 --header build/program.h -o $@ $<

build/avis-elf: build/program.c user/package.S tests/stream.mk
	$(CC) -fPIE -pie -Os -fno-strict-overflow -ffunction-sections -fdata-sections -s \
	    -Wno-unterminated-string-initialization -Wl,--gc-sections,--build-id=none,-z,noexecstack \
	    build/program.c user/package.S -o $@

.PHONY: stream-test stream-probe console-stream stream-mutations
export INPUT ARGS
STREAM_DEPS = avis-kernel build/avis-sh build/avis-paket build/avis-elf
define stream_helpers
$(vm_helpers); \
trap '$(RM) "$$d/root.avfs" "$$d/data.img"; echo "Failed log: $$log"; if test -f "$$log"; then cat "$$log"; fi; echo quit >&4' EXIT; \
run_stream() { \
    python3 -B tests/stream.py "$$1" "$$d"; \
    vm_start -m 128M -smp 1 -kernel avis-kernel -initrd "$$d/root.avfs" \
      -append 'avis-run console stream fs .' -drive if=ide,index=0,format=raw,snapshot=on,file="$$d/data.img"; prompt; \
    line 'run /stty size'; line 'run /stty speed'; line 'run /wc -c /input'; \
    if test "$$1" = "$$d/sparse"; then line 'run /tail -c 14 /input'; fi; \
    line "run /paket $$2"; logout; \
    check_line '25 80'; check_line '115200'; check_line "$$(stat -Lc %s -- "$$1") /input"; \
    test "$$(grep -c '^Cikis 0$$' "$$log")" -ge 3; \
    $(RM) "$$d/root.avfs" "$$d/data.img"; \
}
endef

stream-probe: $(STREAM_DEPS)
	@$(stream_helpers); \
	run_stream "$$INPUT" "$$ARGS"; \
	cp "$$log" build/stream-probe.log; clean_vm

console-stream: $(STREAM_DEPS)
	@set -eu; d=$$(mktemp -d build/stream.XXXXXXXX); \
	trap '$(RM) "$$d/root.avfs" "$$d/data.img"; rmdir "$$d"' EXIT; \
	python3 -B tests/stream.py "$$INPUT" "$$d"; \
	$(QEMU) $(CONSOLE_MACHINE) -serial mon:stdio -kernel avis-kernel \
	    -initrd "$$d/root.avfs" -append 'avis-run console stream fs .' \
	    -drive if=ide,index=0,format=raw,snapshot=on,file="$$d/data.img"

build/fixed-hello: tests/progs/hello-libc.c | build
	$(CC) -O1 -fno-pie -no-pie -Wl,--build-id=none $< -o $@

build/pie-hello: tests/progs/hello-libc.c | build
	$(CC) -O1 -static-pie -Wl,--build-id=none $< -o $@

stream-test: $(STREAM_DEPS) build/hello-static build/fixed-hello build/pie-hello
	@$(stream_helpers); \
	python3 -B tests/stream_cases.py "$$d"; \
	expected=$$(/usr/bin/seq -s , 3); \
	for file in /usr/bin/seq "$$d/sparse" "$$d/wide" "$$d/large" "$$d/zlib" "$$d/xz" "$$d/linked"; do \
	    echo "Testing $$file"; run_stream "$$file" '-s , 3'; \
	    check_line "$$expected"; count=4; \
	    if test "$$file" = "$$d/sparse"; then check_line 'AVIS-EOF-TEST'; count=5; fi; \
	    test "$$(grep -c '^Cikis 0$$' "$$log")" = "$$count"; \
	done; \
	for file in build/fixed-hello build/pie-hello; do \
	    echo "Testing $$file"; run_stream "$$file" '42'; check_line Merhaba; check_line 'Cikis 42'; \
	done; \
	run_stream /usr/bin/bash '-c pwd'; check_line '/'; test "$$(grep -c '^Cikis 0$$' "$$log")" = 4; \
	run_stream "$$d/script" '-s , 3'; check_line '/AppRun /input -s 3'; check_line 'Cikis 0'; \
	test "$$(grep -c '^Cikis 0$$' "$$log")" = 4; \
	for pair in 'badscript 126' 'badlink 65' 'empty 8' 'truncated 64' 'noexec 65' 'corrupt 66'; do \
	    set -- $$pair; echo "Testing $$1"; run_stream "$$d/$$1" '-s , 3'; \
	    check_line "Cikis $$2"; if grep -Fxq "$$expected" "$$log"; then exit 1; fi; \
	done; \
	$(RM) "$$d/sparse" "$$d/wide" "$$d/large" "$$d/zlib" "$$d/xz" "$$d/linked" "$$d/script" "$$d/badscript" "$$d/badlink" "$$d/empty" "$$d/truncated" "$$d/noexec" "$$d/corrupt"; \
	clean_vm; echo 'stream: 11 launches, 6 rejections, 17 clean exits'

stream-mutations: build/hello-static build/pie-hello
	python3 -B tests/stream_mutations.py "$(abspath $(GOOSE))" "$(QEMU)"
