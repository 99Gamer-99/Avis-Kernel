# Each VM has its own serial channel and monitor. Wait for the actual
# guest prompt, never for a fixed boot delay. Keep failed transcripts.
.PHONY: console-test win-test duo-test
define vm_helpers
set -eu; \
d=$$(mktemp -d build/$@.XXXXXXXX); log=$$d/log; \
mkdir "$$d/build"; mkfifo "$$d/in" "$$d/q.in" "$$d/q.out"; \
exec 3<>"$$d/in" 4<>"$$d/q.in" 5<>"$$d/q.out"; \
trap 'echo "Failed log: $$log"; cat "$$log"; echo quit >&4' EXIT; \
vm_start() { \
    : >"$$log"; prompt=0; \
    timeout 35 $(QEMU) -machine pc-i440fx-11.1,accel=tcg -cpu qemu64,+rdrand,+smep,+smap \
        -nodefaults -display none -no-reboot -nic none -vga std -serial stdio \
        -monitor pipe:$$d/q "$$@" <&3 >"$$log" & pid=$$!; \
}; \
until_match() { \
    for i in $$(seq 1 250); do \
        if test "$$(grep -Ec -- "$$1" "$$log" || :)" -ge "$$2"; then return 0; fi; \
        kill -0 "$$pid" || return 1; sleep .03; \
    done; echo "Missing $$1 x$$2"; return 1; \
}; \
prompt() { prompt=$$((prompt + 1)); until_match '^avis> ' $$prompt; }; \
line() { printf '%s\n' "$$1" >&3; prompt; }; \
end_vm() { \
    until_match "$$1" 1; echo quit >&4; wait "$$pid"; \
    if grep -Eq 'APP FAULT|APP LIMIT|SMP .*FAILED|PANIC' "$$log"; then return 1; fi; \
    sed -n '/^SMP /p; /^PAGES /p; /^PE REJECT /p; /^APP BEGIN/,$$p' "$$log"; \
}; \
logout() { echo exit >&3; end_vm '^APP EXIT 0 REAP [1-9][0-9]* OK$$'; }; \
check_line() { grep -Fxq -- "$$1" "$$log" || { echo "Missing: $$1"; return 1; }; }; \
check_result() { \
    test "$$(grep -Fx -A2 -- "avis> $$1" "$$log")" = "$$(printf 'avis> %s\n%s\nCikis %s' "$$1" "$$2" "$$3")" \
        || { echo "Wrong program output or status: $$1"; return 1; }; \
}; \
clean_vm() { trap - EXIT; $(RM) "$$log" "$$d/q.in" "$$d/q.out" "$$d/in" "$$d/build/ad03.img"; rmdir "$$d/build" "$$d"; }
endef

console-test: avis-kernel build/avis-console.iso build/console.avfs build/mixed.avfs build/console-abi build/console-policy
	@$(vm_helpers); \
	vm_start -m 128M -smp 1 -kernel avis-kernel -initrd build/console-abi -append 'avis-run console'; \
	end_vm '^APP EXIT 0 REAP [1-9][0-9]* OK$$'; \
	vm_start -m 128M -smp 1 -kernel avis-kernel -initrd build/console-policy -append avis-run; \
	end_vm '^APP EXIT 0 REAP [1-9][0-9]* OK$$'; \
	vm_start -m 128M -smp 1 -kernel avis-kernel -initrd build/avis-sh -append 'avis-run console'; prompt; \
	line 'run /hello'; line 'audit'; logout; check_line 'Hata 1 izin yok'; \
	check_line 'Ret sayisi 1'; check_line 'pid=1 cagri=57 hata=1'; \
	vm_start -m 128M -smp 1 -kernel avis-kernel -initrd build/avis-sh -append 'avis-run console'; prompt; \
	line 'write /tmp/ad ilk'; \
	printf 'append /tmp/ad\304\261 ikinci\n' >&3; prompt; \
	printf 'append /tmp/a\td tab\n' >&3; prompt; \
	printf 'append /tmp/a\000d nul\n' >&3; prompt; \
	printf 'append /tmp/a\033d esc\n' >&3; prompt; \
	printf 'append /tmp/a\004d eof\r\n' >&3; prompt; \
	line 'append /tmp/ad son'; line 'cat /tmp/ad'; logout; \
	check_line ilk; check_line son; \
	test "$$(grep -c '^Hata 84 ' "$$log")" = 5; \
	if grep -Eq '^(ikinci|tab|nul|esc|eof)$$' "$$log"; then exit 1; fi; \
	vm_start -m 128M -smp 1 -boot d -cdrom build/avis-console.iso; prompt; \
	line help; \
	echo "pmemsave 0xb8000 4000 \"$$d/help.vga\"" >&4; \
	for i in $$(seq 1 250); do \
	    if test -f "$$d/help.vga" && test "$$(stat -c %s "$$d/help.vga")" = 4000; then break; fi; sleep .03; \
	done; test -s "$$d/help.vga"; \
	for cmd in help id uname uptime mem audit pwd ls cat echo mkdir write append mv rm rmdir chmod demo run win exit; do \
	    line "help $$cmd"; \
	done; \
	line 'help rm extra'; line 'help wr'; line 'qwerty'; line 'write /tmp/a'; line 'cat /tmp/a'; \
	line 'write /tmp/a ilk'; line 'write /tmp/a degisti'; line 'mv /tmp/a /tmp/b  '; \
	line 'chmod 600 /tmp/b  '; line 'cat /tmp/b'; \
	line 'mkdir /tmp/1234567890123456789012345678901234567890123456789'; \
	line 'run /tmp/b 1 2 3 4 5 6 7 8 9 0 a b c d e f'; line 'echo son'; \
	line 'mkdir /tmp/d'; line 'mkdir /tmp/d/alt'; line 'write /tmp/d/alt/not veri'; \
	line 'mv /tmp/d /tmp/d/alt/yeni'; line 'cat /tmp/b'; line 'cat /tmp/d/alt/not'; \
	line 'mv /tmp/d /tmp/d2'; line 'cat /tmp/d2/alt/not'; logout; \
	$(GOOSE) run -g tests/console_text.goose -- "$$log" "$$d/help.vga"; \
	$(RM) "$$d/help.vga"; \
	vm_start -m 128M -smp 1 -boot d -cdrom build/avis-console.iso; prompt; \
	check_line 'RAM oturumu. Dosyalar cikista silinir.'; \
	sleep 1.2; for k in i d ret; do echo "sendkey $$k 40" >&4; sleep .1; done; prompt; \
	check_line 'uid=1000 gid=1000 pid=1'; \
	line 'mkdir /tmp/d'; line 'write /tmp/d/n bir'; line 'write /tmp/d/n iki'; \
	line 'append /tmp/d/n uc'; line 'ls /tmp/d'; line 'cat /tmp/d/n'; \
	line 'rmdir /tmp/d'; line 'rm /tmp/d/n'; line 'rmdir /tmp/d'; line 'cat /tmp/d/n'; \
	line 'demo /tmp/h'; line 'mv /tmp/h /tmp/selam'; line 'chmod 600 /tmp/selam'; line 'run /tmp/selam'; \
	line 'chmod 888 /tmp/selam'; line 'chmod 700 /tmp/selam'; line 'run /tmp/selam 42'; \
	line 'uname'; line 'uptime'; line 'mem'; line 'audit'; \
	check_result 'run /tmp/selam 42' Merhaba 42; check_line 'Cikis 126'; check_line 'pid=2 cagri=59 hata=13'; \
	printf 'echox\177 duzelt\r\n' >&3; prompt; \
	printf 'rm /tmp\003' >&3; prompt; \
	printf 'write /tmp/asla ' >&3; for i in $$(seq 1 16); do printf 0123456789abcdef >&3; sleep .02; done; \
	printf '\n' >&3; prompt; line 'cat /tmp/asla'; logout; \
	check_line 'Hata 17 zaten var'; check_line 'Hata 39 dizin dolu'; check_line '- n'; \
	check_line 'bir'; check_line 'uc'; check_line 'duzelt'; check_line 'Hata 13 izin yok'; \
	check_line 'Hata 22 kullanim icin help'; \
	check_line 'Hata 90 satir fazla uzun'; check_line 'Avis avis 0.1 Goose x86_64'; \
	test "$$(grep -c '^Hata 2 dosya bulunamadi$$' "$$log")" = 2; \
	test "$$(grep -c '^Hata ' "$$log")" = 7; \
	vm_start -m 128M -smp 1 -kernel avis-kernel -initrd build/console.avfs,build/avis-sh -append 'avis-run console fs .'; prompt; \
	line 'ls /'; line 'run /hello 42'; line 'run /echo Merhaba'; line 'run /uname -a'; \
	line 'run /pwd'; line 'run /policy'; line 'run /missing'; line 'write /no data'; line 'audit'; logout; \
	check_line 'pid=2 cagri=41 hata=1'; check_line 'pid=1 cagri=257 hata=30'; \
	check_result 'run /hello 42' Merhaba 42; test "$$(grep -Fxc Merhaba "$$log")" = 2; check_line '/'; check_line '- policy'; \
	check_line 'Avis avis 0.1 Goose x86_64 GNU/Linux'; check_line 'Cikis 43'; check_line 'Cikis 126'; \
	test "$$(grep -Fxc 'text: ?????? ~' "$$log")" = 2; \
	check_line 'Hata 2 dosya bulunamadi'; check_line 'Hata 30 salt okunur'; \
	test "$$(grep -c '^Cikis 0$$' "$$log")" = 3; \
	vm_start -m 128M -smp 1 -kernel avis-kernel -initrd build/console.avfs,build/avis-sh -append 'avis-run console fs .'; prompt; \
	line 'run /printf 82'; line 'run /basename /root/avis'; line 'run /dirname /ornek/kar'; \
	line 'run /true'; line 'run /false'; line 'run /id'; line 'run /cat /ornek.txt'; line 'run /cat /olmayan'; \
	line 'run /spin'; line 'run /spin'; line 'run /echo devam'; logout; \
	check_result 'run /printf 82' 82 0; check_line avis; check_line /ornek; \
	check_line 'uid=1000 gid=1000 groups=1000'; check_line 'Avis ilk dosya'; \
	check_line 'cat: /olmayan: No such file or directory'; check_line devam; \
	test "$$(grep -c '^Cikis 0$$' "$$log")" = 7; \
	test "$$(grep -c '^Cikis 1$$' "$$log")" = 2; \
	test "$$(grep -c '^Sinyal 24$$' "$$log")" = 2; \
	vm_start -m 128M -smp 1 -kernel avis-kernel -initrd build/mixed.avfs,build/avis-sh -append 'avis-run console fs .'; prompt; \
	line 'run /echo ilk'; line 'win /merhaba.exe'; line 'run /merhaba.exe'; \
	line 'win /echo'; line 'win /unknown.exe'; line 'win /merhaba.exe fazla'; \
	line 'win /merhaba.exe'; line 'run /echo son'; logout; \
	check_line ilk; check_line son; check_line 'Hata 22 kullanim icin help'; \
	test "$$(grep -Fxc 'Merhaba PE32+' "$$log")" = 2; \
	test "$$(grep -Fxc 'Cikis 42' "$$log")" = 2; test "$$(grep -Fxc 'Cikis 0' "$$log")" = 2; \
	test "$$(grep -Fxc 'Cikis 126' "$$log")" = 3; \
	test "$$(grep -Fxc 'Hata 8 calistirilabilir dosya degil' "$$log")" = 3; \
	if grep -q 'BAD' "$$log"; then exit 1; fi; \
	(cd "$$d" && python3 -B "$(CURDIR)/tests/ad03.py"); \
	disk() { vm_start -m 128M -smp 1 -kernel avis-kernel -initrd build/avis-sh \
	    -append 'avis-run console disk' -drive if=ide,index=0,format=raw,file=$$d/build/ad03.img; prompt; }; \
	disk; line 'write /dosya kayit'; line 'append /dosya son'; line 'demo /merhaba'; \
	line 'mkdir /d'; line 'mkdir /d/alt'; line 'write /d/alt/not veri'; logout; \
	cp "$$d/build/ad03.img" "$$d/before.img"; \
	disk; line 'mv /d /d/yeni'; line 'mv /d /d/alt/yeni'; line 'mv /d /d/alt/../alt/yeni'; \
	line 'cat /d/alt/not'; line 'cat /dosya'; logout; \
	test "$$(grep -Fxc 'Hata 22 kullanim icin help' "$$log")" = 3; \
	test "$$(grep -c '^Hata ' "$$log")" = 3; check_line veri; check_line kayit; check_line son; \
	cmp "$$d/before.img" "$$d/build/ad03.img"; $(RM) "$$d/before.img"; \
	disk; line 'ls /'; line 'cat /dosya'; line 'run /merhaba 42'; line 'rm /dosya'; \
	line 'mkdir /dis'; line 'mv /d /dis/tasindi'; line 'cat /dis/tasindi/alt/not'; logout; \
	check_line veri; \
	check_result 'run /merhaba 42' Merhaba 42; \
	check_line '- dosya'; check_line 'kayit'; check_line 'son'; \
	disk; line 'cat /dosya'; line 'cat /dis/tasindi/alt/not'; logout; \
	check_line 'Hata 2 dosya bulunamadi'; check_line veri; \
	clean_vm; echo 'Console: ABI, PS/2, serial, limits, AVFS, isolation, AD03 reboot OK'

win-test: avis-kernel build/merhaba.exe build/win-base.exe build/win-flags.exe build/win-library.exe build/hello-static
	@$(vm_helpers); \
	win() { vm_start -m 128M -smp 1 -kernel avis-kernel -initrd build/$$1 -append 'avis-run win'; }; \
	win merhaba.exe; end_vm '^APP EXIT 42 REAP [1-9][0-9]* OK$$'; check_line 'Merhaba PE32+'; \
	if grep -q 'BAD' "$$log"; then exit 1; fi; \
	reject() { win "$$1"; end_vm "^PE REJECT $$2$$"; if grep -q '^APP BEGIN' "$$log"; then return 1; fi; }; \
	reject hello-static 60; reject win-base.exe 61; reject win-flags.exe 65; reject win-library.exe 67; \
	$(GOOSE) run -g tests/pe_format.goose -- "$$d" > "$$d/manifest"; \
	test "$$(wc -l < "$$d/manifest")" = 40; \
	while read -r label code; do \
	    echo "PE32+ $$label expected $$code"; \
	    reject "$${d#build/}/$$label" "$$code"; $(RM) "$$d/$$label"; \
	done < "$$d/manifest"; $(RM) "$$d/manifest"; \
	win merhaba.exe; end_vm '^APP EXIT 42 REAP [1-9][0-9]* OK$$'; check_line 'Merhaba PE32+'; \
	if grep -q 'BAD' "$$log"; then exit 1; fi; \
	clean_vm; echo 'PE32+ console: valid imports, format, base, flags, library OK'

duo-test: build/avis-duo build/hello-static
	@$(vm_helpers); \
	for ram in 128M 512M 4G; do \
	    for cpus in 1 2 2; do \
	        vm_start -m $$ram -smp $$cpus,cores=$$cpus -kernel build/avis-duo -initrd build/hello-static -append avis-run; \
	        end_vm '^APP EXIT 0 REAP [1-9][0-9]* OK$$'; check_line Merhaba; \
	        pages=$$(grep -E '^PAGES [1-9][0-9]* EXHAUST REUSE OK$$' "$$log"); \
	        if test $$cpus = 1; then \
	            if grep -q '^SMP ' "$$log"; then exit 1; fi; baseline=$$pages; \
	        else check_line 'SMP 0+1 FREE MAP OK'; test "$$pages" = "$$baseline"; fi; \
	    done; \
	done; clean_vm; echo 'QEMU xAPIC: UP fallback, CPU 0+1 frame count and reclamation OK'

.PHONY: tools-test
build/tools.avfs: tests/progs/tools-volume.S /lib64/ld-linux-x86-64.so.2 /usr/lib/libc.so.6 \
        $(addprefix /usr/bin/,wc cat head tail od stat test sort readlink realpath du cut nproc sleep whoami id echo uname) | build
	$(CC) -m64 -x assembler -c $< -o build/tools-volume.o
	objcopy -j .rodata -O binary build/tools-volume.o $@
	test $$(stat -c %s $@) -le 4194304

.PHONY: tools-positive tools-negative console-tools
tools-test: tools-positive tools-negative

console-tools: avis-kernel build/avis-sh build/tools.avfs
	$(QEMU) $(CONSOLE_MACHINE) -serial mon:stdio -kernel avis-kernel \
	    -initrd build/tools.avfs,build/avis-sh -append 'avis-run console fs .'

tools-positive: build/bss.avfs avis-kernel build/avis-aslr build/avis-sh build/hello-static build/tools-abi build/tools.avfs
	@$(vm_helpers); \
	for kernel in avis-kernel build/avis-aslr; do \
	    vm_start -m 128M -smp 1 -kernel "$$kernel" -initrd build/bss.avfs,build/avis-sh -append 'avis-run console fs .'; prompt; \
	    line 'run /p255'; line 'run /p256'; line 'run /p257'; line 'run /echo devam'; logout; \
	    check_result 'run /p255' "" 0; check_result 'run /p256' "" 0; check_line devam; \
	    test "$$(grep -Fx -A3 'avis> run /p257' "$$log")" = "$$(printf 'avis> run /p257\nHata 8 calistirilabilir dosya degil\n\nCikis 126')"; \
	    vm_start -m 128M -smp 1 -icount shift=1 -kernel "$$kernel" \
	        -initrd build/tools.avfs,build/tools-abi,build/hello-static -append 'avis-run dyn'; \
	    until_match '^APP EXIT ' 2; end_vm '^APP EXIT 0 REAP [1-9][0-9]* OK$$'; \
	    test "$$(grep -Ec '^APP EXIT 0 REAP [1-9][0-9]* OK$$' "$$log")" = 2; check_line Merhaba; \
	    vm_start -m 128M -smp 1 -kernel "$$kernel" -initrd build/tools.avfs,build/avis-sh -append 'avis-run console fs .'; prompt; \
	    line 'run /whoami'; line 'run /id'; line 'run /uname -a'; line 'run /wc /etc/passwd'; \
	    line 'run /cat /etc/passwd'; line 'run /head /etc/passwd'; line 'run /tail /etc/passwd'; \
	    line 'run /od -Ax -tx1 /etc/group'; line 'run /stat /etc/group'; \
	    line 'run /test -f /etc/group'; line 'run /test -f /missing'; line 'run /sort /etc/passwd'; \
	    line 'run /readlink /lib'; line 'run /realpath /etc/group'; line 'run /du /etc'; \
	    line 'run /cut -d: -f1 /etc/passwd'; line 'run /nproc'; line 'run /sleep 0.01'; \
	    line 'run /wc -c /etc/passwd'; line 'run /wc -l /etc/passwd'; line 'run /echo tamam'; logout; \
	    $(GOOSE) run -g tests/tools_text.goose -- "$$log"; \
	done; clean_vm

# Change exactly one condition in a private tree, require the precise
# failing check, restore the source, rebuild and run the same two guests.
tools-negative: build/tools.avfs build/tools-abi build/hello-static build/bss.avfs build/avis-sh
	@$(vm_helpers); \
	work=$$d/work; mkdir "$$work"; cp -R Makefile arch src kernel.goose "$$work/"; \
	probe() { \
	    make -s --no-print-directory -C "$$work" GOOSE="$(abspath $(GOOSE))" avis-kernel; \
	    vm_start -m 128M -smp 1 -icount shift=1 -kernel "$$work/avis-kernel" \
	        -initrd build/tools.avfs,build/tools-abi,build/hello-static -append 'avis-run dyn'; \
	    until_match '^APP EXIT ' 2; end_vm '^APP EXIT 0 REAP [1-9][0-9]* OK$$'; check_line Merhaba; \
	    test "$$(sed -n 's/^APP EXIT \([0-9]*\) REAP [1-9][0-9]* OK$$/\1/p' "$$log" | paste -sd,)" = "$$1,0"; \
	}; \
	change() { \
	    src=src/$$1.goose; sed "$$2" "$$src" > "$$work/$$src"; \
	    test "$$(diff -U0 "$$src" "$$work/$$src" | grep -c '^- ')" = 1; \
	    probe "$$3"; cp "$$src" "$$work/$$src"; probe 0; \
	    echo "tools ABI $$4 | exit $$3 | 1 -> 0"; \
	}; \
	change syscall 's/mask\[0\] = 1;/mask[0] = 3;/' 1 affinity; \
	change syscall '/result = walk_entry/s/(d \& 256) != 0/false/' 15 lstat; \
	change files 's/if handles\[i\].cloexec { 1 }/if false { 1 }/' 28 getfd; \
	change files 's/if value > 1 {/if value > 0 {/' 40 setfd; \
	change files 's/walk_entry(data,dir,length,0,true)/walk_entry(data,dir,length,0,false)/' 7 readlink; \
	change files 's/let flags = requested \& ~0x900;/let flags = requested;/' 27 open; \
	change process 's/\.cloexec = cloexec;/.cloexec = !cloexec;/' 48 dup-cloexec; \
	change process 's/minimum >= fd_ceiling/minimum > fd_ceiling/' 51 dup-limit; \
	change process 's/else { handles\[j\].pos = handles\[fd\].pos; }/else { handles[j].pos = 0; }/' 55 cursor; \
	change process 's/nanos >= 1000000000/nanos > 1000000000/' 72 interval; \
	change process 's/if ticks+sleep_charge >/if ticks >/' 78 sleep-budget; \
	change process 's/wake_tick\[who\] = now+ticks;/wake_tick[who] = now;/' 77 elapsed; \
	bss_probe() { \
	    make -s --no-print-directory -C "$$work" GOOSE="$(abspath $(GOOSE))" avis-kernel; \
	    vm_start -m 128M -smp 1 -kernel "$$work/avis-kernel" -initrd build/bss.avfs,build/avis-sh -append 'avis-run console fs .'; prompt; \
	    line 'run /p257'; line 'run /p256'; logout; check_result 'run /p256' "" 0; \
	    if test "$$1" = allow; then check_result 'run /p257' "" 0; \
	    else test "$$(grep -Fx -A3 'avis> run /p257' "$$log")" = "$$(printf 'avis> run /p257\nHata 8 calistirilabilir dosya degil\n\nCikis 126')"; fi; \
	}; \
	sed 's/if zero_pages > 256 {/if zero_pages > 257 {/' src/loader.goose > "$$work/src/loader.goose"; \
	test "$$(diff -U0 src/loader.goose "$$work/src/loader.goose" | grep -c '^- ')" = 1; \
	bss_probe allow; cp src/loader.goose "$$work/src/loader.goose"; bss_probe reject; \
	echo 'tools ABI bss-limit | accepted 257 pages | 1 -> 0'; \
	$(RM) -r "$$work"; clean_vm

# Boot a full BIOS disk, never -kernel, the host filesystem or a block device.
.PHONY: system-test
system-test: build/avis-system.img system-transfer-test
	@$(vm_helpers); \
	image=$$d/build/ad03.img; template=build/avis-system.img; \
	start_disk() { vm_start -m 128M -smp 1 -boot c \
	    -drive if=ide,index=0,format=raw,file="$$image"; prompt; }; \
	cp "$$template" "$$image"; \
	start_disk; line 'cat /oku'; line 'run /selam 42'; line 'win /merhaba.exe'; \
	line 'mkdir /d'; line 'write /d/not ilk'; line 'append /d/not son'; logout; \
	check_line 'Avis | help'; check_result 'run /selam 42' Merhaba 42; \
	test "$$(grep -Fx -A3 'avis> win /merhaba.exe' "$$log")" = "$$(printf 'avis> win /merhaba.exe\nMerhaba PE32+\n\nCikis 42')"; \
	test "$$(grep -c '^Hata ' "$$log")" = 0; \
	cmp -n 1048576 "$$template" "$$image"; \
	start_disk; line 'cat /d/not'; line 'write /d/not reddet'; line 'chmod 600 /merhaba.exe'; \
	line 'win /merhaba.exe'; line 'chmod 700 /merhaba.exe'; logout; \
	check_line ilk; check_line son; check_line 'Hata 17 zaten var'; check_line 'Hata 13 izin yok'; check_line 'Cikis 126'; \
	start_disk; line 'win /merhaba.exe'; line 'cat /d/not'; logout; \
	test "$$(grep -Fx -A3 'avis> win /merhaba.exe' "$$log")" = "$$(printf 'avis> win /merhaba.exe\nMerhaba PE32+\n\nCikis 42')"; check_line ilk; check_line son; \
	cmp -n 1048576 "$$template" "$$image"; \
	dd if="$$image" of="$$d/volume" bs=1048576 skip=1 status=none; \
	python3 -B tools/avis_disk.py status "$$d/volume" > "$$d/status"; \
	grep -F '"banks": ["ok", "ok"]' "$$d/status"; \
	recover() { AVIS_FROM="$$1" AVIS_TO="$$2" $(MAKE) -s --no-print-directory system-recover; }; \
	cp "$$image" "$$d/broken"; dd if=/dev/zero of="$$d/broken" bs=1048576 count=1 conv=notrunc status=none; \
	cp "$$d/broken" "$$d/original"; recover "$$d/broken" "$$d/fixed"; cmp "$$d/broken" "$$d/original"; \
	cmp -n 1048576 "$$template" "$$d/fixed"; cp "$$d/fixed" "$$image"; \
	start_disk; line 'cat /d/not'; line 'win /merhaba.exe'; logout; \
	check_line ilk; check_line son; check_line 'Merhaba PE32+'; check_line 'Cikis 42'; \
	if recover "$$template" "$$d/fixed" >"$$d/reject" 2>&1; then exit 1; fi; \
	grep -Fx 'Destination exists' "$$d/reject"; cmp "$$image" "$$d/fixed"; \
	for offset in 1065472 8930304; do \
	    cp "$$template" "$$d/broken"; printf X | dd of="$$d/broken" bs=1 seek="$$offset" conv=notrunc status=none; \
	    cp "$$d/broken" "$$d/original"; recover "$$d/broken" "$$d/out"; cmp "$$template" "$$d/out"; \
	    cmp "$$d/original" "$$d/broken"; $(RM) "$$d/out"; \
	done; \
	printf X | dd of="$$d/broken" bs=1 seek=1048576 conv=notrunc status=none; cp "$$d/broken" "$$d/original"; \
	if recover "$$d/broken" "$$d/out" >"$$d/reject" 2>&1; then exit 1; fi; \
	grep -Fx 'No valid AD03 bank' "$$d/reject"; test ! -e "$$d/out"; cmp "$$d/broken" "$$d/original"; \
	$(RM) "$$d/broken" "$$d/original" "$$d/fixed" "$$d/reject"; \
	for offset in 512 520 524 truncated; do \
	    cp "$$template" "$$image"; \
	    if test "$$offset" = truncated; then truncate -s -512 "$$image"; \
	    else printf X | dd of="$$image" bs=1 seek="$$offset" conv=notrunc status=none; fi; \
	    cp "$$image" "$$d/before"; start_disk; line 'write /inval X'; line 'cat /oku'; logout; \
	    test "$$(grep -c '^Hata 5 ' "$$log")" = 2; cmp "$$image" "$$d/before"; \
	done; \
	$(RM) "$$d/volume" "$$d/status" "$$d/before"; clean_vm; \
	echo 'BIOS disk OK, 8 boots, ELF, PE, persistence, recovery, protected prefix, invalid tag and size rejected'

build/p255 build/p256 build/p257: build/p%: tests/progs/bss.S | build
	$(CC) -nostdlib -pie -Wl,--dynamic-linker=/lib64/ld-linux-x86-64.so.2,--build-id=none,-z,noexecstack -Wa,--defsym,PAGES=$* $< -o $@

build/bss.avfs: tests/progs/bss-volume.S build/p255 build/p256 build/p257 /lib64/ld-linux-x86-64.so.2 /usr/lib/libc.so.6 /usr/bin/echo
	$(CC) -m64 -x assembler -c $< -o build/bss-volume.o
	objcopy -j .rodata -O binary build/bss-volume.o $@

# Exercise offline import and export against real guest writes. Keep an
# unused slot before live files so a safe insert has to move their extents.
.PHONY: system-transfer-test
system-transfer-test: build/avis-system.img
	@$(vm_helpers); \
	template=build/avis-system.img; img=$$d/build/ad03.img; \
	start_disk() { vm_start -m 128M -smp 1 -boot c -drive if=ide,index=0,format=raw,file="$$img"; prompt; }; \
	put_file() { AVIS_FROM="$$1" AVIS_FILE="$$2" AVIS_PATH="$$3" AVIS_TO="$$4" $(MAKE) -s --no-print-directory system-put; }; \
	get_file() { AVIS_FROM="$$1" AVIS_PATH="$$2" AVIS_TO="$$3" $(MAKE) -s --no-print-directory system-get; }; \
	reject() { if "$$@" >"$$d/reason" 2>&1; then echo 'Accepted invalid transfer'; exit 1; fi; test ! -e "$$d/bad"; }; \
	cp "$$template" "$$img"; start_disk; \
	line 'write /tmp1 old'; line 'mkdir /d'; line 'write /d/not ilk'; line 'rm /tmp1'; logout; \
	test "$$(grep -c '^Hata ' "$$log")" = 0; cp "$$img" "$$d/before"; \
	put_file "$$img" build/hello-static /d/test "$$d/with"; cmp "$$img" "$$d/before"; \
	get_file "$$d/with" /d/test "$$d/elf"; cmp "$$d/elf" build/hello-static; \
	test "$$(stat -c %a "$$d/elf")" = 600; \
	put_file "$$d/with" build/merhaba.exe /d/test.exe "$$d/both"; \
	get_file "$$d/both" /d/test.exe "$$d/pe"; cmp "$$d/pe" build/merhaba.exe; \
	cp "$$d/both" "$$img"; start_disk; line 'cat /d/not'; line 'run /d/test 42'; \
	line 'chmod 700 /d/test'; line 'run /d/test 42'; line 'chmod 700 /d/test.exe'; line 'win /d/test.exe'; \
	line 'append /d/not son'; logout; check_line ilk; check_line 'Hata 13 izin yok'; check_line 'Cikis 126'; \
	check_line 'Merhaba'; check_line 'Merhaba PE32+'; test "$$(grep -c '^Cikis 42$$' "$$log")" = 2; \
	get_file "$$img" /d/not "$$d/text"; printf 'ilk\nson\n' | cmp - "$$d/text"; \
	: >"$$d/empty"; put_file "$$img" "$$d/empty" /empty "$$d/zero"; \
	get_file "$$d/zero" /empty "$$d/zero-out"; cmp "$$d/empty" "$$d/zero-out"; \
	dd if="$$img" of="$$d/bytes" bs=65537 count=1 status=none; \
	put_file "$$d/zero" "$$d/bytes" /blob "$$d/final"; \
	get_file "$$d/final" /blob "$$d/bytes-out"; cmp "$$d/bytes" "$$d/bytes-out"; \
	cp "$$d/final" "$$img"; start_disk; line 'cat /d/not'; line 'run /d/test 42'; logout; \
	check_line ilk; check_line son; check_result 'run /d/test 42' Merhaba 42; cmp -n 1048576 "$$img" "$$template"; \
	for path in /d/not /d /d/../x /d//x /absent/x /d/./x relative /d/not/child /d/ /0123456789012345678901234567890123456789012345678; do \
	    reject put_file "$$img" "$$d/elf" "$$path" "$$d/bad"; grep -Fxq 'Expected a new file in an existing directory' "$$d/reason"; \
	done; \
	reject get_file "$$img" /d "$$d/bad"; grep -Fxq 'Expected a regular file' "$$d/reason"; \
	reject get_file "$$img" /missing "$$d/bad"; grep -Fxq 'Expected a regular file' "$$d/reason"; \
	reject put_file "$$img" "$$template" /large "$$d/bad"; grep -Fxq 'Import failed or volume full' "$$d/reason"; \
	reject get_file "$$img" /d/not "$$d/elf"; cmp "$$d/elf" build/hello-static; \
	ln -s elf "$$d/link"; reject put_file "$$img" "$$d/link" /sym "$$d/bad"; \
	reject get_file "$$img" /d/not "$$d/link"; cmp "$$d/elf" build/hello-static; \
	put_file "$$d/before" build/merhaba.exe /d/test "$$d/rival"; \
	dd if="$$d/with" of="$$d/rival" bs=512 skip=2048 seek=2048 count=15360 conv=notrunc status=none; \
	reject get_file "$$d/rival" /d/test "$$d/bad"; grep -Fxq 'Conflicting AD03 generations' "$$d/reason"; \
	python3 -B tests/disk_tools.py link-pair "$$template" "$$d/tied-link"; \
	reject get_file "$$d/tied-link" /other "$$d/bad"; grep -Fxq 'Conflicting AD03 generations' "$$d/reason"; \
	$(RM) "$$d/tied-link"; \
	cp "$$d/rival" "$$img"; start_disk; line 'cat /d/not'; line 'write /new value'; logout; \
	test "$$(grep -c '^Hata 5 ' "$$log")" = 2; cmp "$$img" "$$d/rival"; \
	printf X | dd of="$$d/rival" bs=1 seek=1048576 conv=notrunc status=none; \
	get_file "$$d/rival" /d/test "$$d/fallback"; cmp "$$d/fallback" build/merhaba.exe; \
	slots=$$d/slots; cp "$$template" "$$img"; start_disk; \
	for i in $$(seq 1 28); do line "write /f$$i test"; done; logout; \
	test "$$(grep -c '^Hata ' "$$log")" = 0; \
	put_file "$$img" "$$d/text" /last "$$slots"; get_file "$$slots" /last "$$d/last"; cmp "$$d/last" "$$d/text"; \
	reject put_file "$$slots" "$$d/empty" /extra "$$d/bad"; grep -Fxq 'Import failed or volume full' "$$d/reason"; \
	free=$$(( (15360 - 33 - 1 - ($$(stat -c %s build/hello-static)+511)/512 - ($$(stat -c %s build/merhaba.exe)+511)/512) * 512 )); \
	truncate -s $$free "$$d/pad"; printf Z | dd of="$$d/pad" bs=1 seek=$$((free-1)) conv=notrunc status=none; \
	put_file "$$template" "$$d/pad" /full "$$d/capacity"; get_file "$$d/capacity" /full "$$d/pad-out"; cmp "$$d/pad" "$$d/pad-out"; \
	reject put_file "$$d/capacity" "$$d/text" /extra "$$d/bad"; grep -Fxq 'Import failed or volume full' "$$d/reason"; \
	truncate -s $$((free+1)) "$$d/pad"; reject put_file "$$template" "$$d/pad" /overflow "$$d/bad"; grep -Fxq 'Import failed or volume full' "$$d/reason"; \
	$(RM) "$$slots" "$$d/last" "$$d/pad" "$$d/pad-out" "$$d/capacity"; \
	$(RM) "$$d/before" "$$d/with" "$$d/elf" "$$d/both" "$$d/pe" "$$d/text" "$$d/empty" "$$d/zero" "$$d/zero-out" \
	    "$$d/bytes" "$$d/bytes-out" "$$d/final" "$$d/reason" "$$d/link" "$$d/rival" "$$d/fallback"; \
	clean_vm; echo 'Offline transfer OK, 5 boots, ELF, PE, restricted mode, packed slot reuse, binary round trip, 32 slots, byte limit, 21 rejections, conflicting banks unchanged and fallback'
