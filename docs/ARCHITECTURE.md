# Avis x86-64 mimarisi

Avis x86-64 QEMU’da `hello-static` ve statik glibc ile bağlanan
`hello-libc` örneklerini çalıştırır. Aşama 3’e giriş yalnız bu ikinci örneği kapsar.
Windows hedefi seçili programlar, tüm Windows değil.

[Metin konsolunun mimarisi](CONSOLE.md) süreç izinlerini, komut başına
zaman hesabını ve standart tanıtıcıları açıklar. Aynı belgede sabit tabanlı
PE32+ profili ile bir ve iki sanal işlemcili çalışma anlatılır.

[İkinci işlemci](../arch/x86_64/duo.S) kendi kesme yığınını, görev durumu
tablosunu ve kayan nokta durumunu kullanır. İlk işlemci aynı sürecin hazır
bir iş parçacığını seçer. Bağlam tam yazıldıktan sonra adresi atomik
`xchg` ile yayımlar ve işlemciler arası kesme gönderir. İkinci işlemci yalnız
kullanıcı kodu yürütür. Sistem çağrısı, hata veya durdurma kesmesinde
çekirdek sayfa tablosuna geçer, bağlamı kaydeder ve yuvayı bırakır.
İlk işlemci ancak bundan sonra eşlemeleri, tanıtıcıları ve görevleri
değiştirir. Bekleyen çağrı kayıtlı yazmaçlarla bir kez işlenir.
[Ölçüm](../tests/cpu_work.py) her iki işlemcinin de kullanıcı kipinde ilerlemesini gerektirir.
Bu profil QEMU PC üzerinde xAPIC kimlikleri 0 ve 1 ile sınırlıdır.

Aşama 1 tek işlemcide üç ayrı görev çifti kullanır. İki Goose görevi sırayı
gönüllü devreder. İki çekirdek döngüsünü zamanlayıcı keser. Son çift sekiz kez
yeniden kurulur ve ayrı adres alanlarında kullanıcı yetkisiyle (Ring 3) çalışır.
Her deney kendi A ve B adlarını kullanır.

## Dosyalar ve katmanlar

| Katman | Dosya | Dil | Sorumluluk |
| --- | --- | --- | --- |
| Açılış | `arch/x86_64/boot.S` | Assembly | Multiboot v1 girişi, GDT, koruma sayfaları hariç ilk 2 MiB için bire bir eşleme, 64 bit moda geçiş, 56 KiB açılış yığını ve duruş |
| Seri port | `arch/x86_64/serial.S` | Assembly | COM1 kurulumu ve hazır olana kadar bekleyerek yazma |
| Bağlam | `arch/x86_64/context.S` | Assembly | İlk çerçeve, yığın ve yazmaç değişimi, görev adımına giriş |
| Kesme | `arch/x86_64/interrupts.S`, `preempt.S` | Assembly | IDT, PIC/PIT, ortak çerçeve, iki kesilebilir döngü ve `iretq` |
| Adres alanı | `arch/x86_64/spaces.S` | Assembly | Sayfa tabloları, TSS, CR3, sıfırlama ve yerleşik Ring 3 test kodu |
| Kesme kararı | `src/interrupts.goose`, `src/preempt.goose` | Goose | Olay denetimi, bekleyen istek, zaman dilimi ve sıradaki çerçeve |
| Fiziksel bellek | `src/pages.goose` | Goose | Multiboot kayıtlarını doğrulama, rezervasyon, ayırma ve iade |
| Harici süreç | `src/loader.goose`, `src/application.goose`, `src/syscall.goose` | Goose | ELF, yığın, sayfa izinleri, sistem çağrıları ve iade |
| İşlemci durumu | `arch/x86_64/application.S` | Assembly | Geçici pencereler, FS, x87/SSE2, MSR ve kullanıcı dönüşü |
| Görev ömrü | `src/spaces.goose` | Goose | Sayfa sahipliği, kullanıcı görevi seçimi, hata ve çıkış sonrası geri alma |
| Yerleşim | `arch/x86_64/kernel.ld` | GNU ld betiği | ELF yükleme bölgeleri, ilk eşleme sınırı ve BSS |
| Derleyici bağlantısı | `arch/x86_64/entry.c`, `avis_runtime.h` | C | Goose başlatma ve zorunlu çalışma zamanı işlevleri |
| Açılış denetimi | `src/boot.goose`, `src/format/elf.goose`, `src/format/pe.goose` | Goose | İmza, başlık tanıma, iki yığın ayırma ve ilk seçim |
| Bellek ve sıra | `src/memory.goose`, `src/scheduler.goose` | Goose | Hizalı alan ayırma, koruma değerleri ve sıradaki görevi seçme |
| Görevler | `kernel.goose`, `src/serial.goose` | Goose | A ve B örnekleri, sayaçlar, seri metin, `yield` ve son denetim |
| Derleme | `Makefile` | GNU Make | Goose çıktısını derleme, statik bağlama ve test hedefleri |
| Denetim | `tests.goose`, `arch/x86_64/abi_test.S`, `tests/*.py` | Goose, assembly, Python | Birim testleri, ayrı ABI ikilisi, ELF ve QEMU doğrulaması, bozma testleri |

Ring 3 test kapısı yalnızca yerleşik görevlerin durumunu bildirir.
Harici programlar `arch/x86_64/application.S` üzerinden `syscall` kullanır.
Yükleme, sayfa politikası ve çağrı seçimi Goose içinde kalır.

## Dil sınırı

Yerel Goose derleyicisinde (`a8de9df`) `fn main() { asm("nop"); }` denemesi
`unknown function: asm` hatası verdi. Bu sürümün dil tanımında satır içi
assembly için bir yapı bulamadık. Port ve yığın komutları ayrı `.S` dosyalarında
kalır. Goose, `extern fn` bildirimlerini doğrudan C çağrısına çevirir. Bayt
dilimi iki sözcükle, başvuru tek adresle aktarılır.

**C neden gerekli?** Goose’un ürettiği `build/kernel.h` arayüzü, dış çağrılardan
önce `goose_init` çalıştıran bir ana program bekler. `entry.c` yükleme
sınırlarını ve 16 bayt hizalı statik havuzu dilim olarak aktarır. Açılışın
kayıtlı yığın adresi bu çağrı boyunca yaşar. `avis_runtime.h`, işletim sistemi
olmayan ortamda derleyicinin beklediği başlatma, hata, bellek sıfırlama ve tek
128 baytlık tanımlayıcı isteğini karşılar. `gs_abort` geçersiz dilim veya
görev durumunda çalışır. Goose, bitmemiş görevde `result` okunursa
`gs_abort_msg` çağırır. Bu zorunlu C yardımcısı `stop_boot(0xbad7)` ile
çekirdeği durdurur. Dinamik Goose veri yığını sayısı sıfırdır.
Bağlayıcı `-nostdlib` kullanır. C çıktısı ve başlıklar derlemede üretilir.

`entry.c` ayrıca ilk eşlemeyi ve açılışta boyutlandırılan sayfa durum dizisini Goose dilimi
olarak aktarır. Her dış çağrı bitince denetimi geri alır. Kullanıcı yığınını
temizletebilmek için önce açılış yığınına döner. Bu C köprüsü sayfa veya
görev seçmez. Yeni bir C çalışma zamanı bağımlılığı yoktur.

### Goose görevi nasıl durup devam eder?

`kernel.goose` içindeki `coro fn task` iki bağımsız
[Goose görev çerçevesi](https://github.com/aardappel/goose/blob/a8de9df3d36157418a26f452685d1fafa400ff59/docs/goose_spec.md#L3891-L3979)
kullanır. `let restored = yield counter` döngünün içinde görevi askıya alır.
`tasks[slot]` içinde devam noktası, yerel sayaç ve diğer görevin son sayısı
saklanır. Bunlar sabit boyutludur. İşlemcinin yığını ve yazmaçları ayrıca
`context_switch` ile saklanır. Goose’un bu sürümünde `coro fn` deneyseldir.

[Dış çağrı kuralı](https://github.com/aardappel/goose/blob/a8de9df3d36157418a26f452685d1fafa400ff59/docs/goose_spec.md#L3703-L3722)
gereği bir `avis_step` çağrısı bitmeden diğerine girilemez. `make` sonrasında
`build/kernel.c` içindeki `avis_step` girişte `gs_entry_state != 1` ise
`gs_export_refused` çağırır. Gövde çalışırken değer `2`, çıkarken `1` olur.
Bu yüzden görev `yield` ile durduktan sonra `avis_step` döner ve assembly
yığını değiştirir. Geri gelince `resume` görevi aynı `yield` noktasından sürdürür.
Bu yol yalnız açıkça belirtilen duraklama noktalarında çalışır.

Üretilen C’de `task_g` işlevi `counter_g` ve `before_g` değerlerini kaydedip
`coro__g.tag__g = 3` yazar. Sonraki çağrıda `case 3` değerleri geri yükleyen
koda gider. `tag__g = 1` tamamlanmayı belirtir. Bunlar yerel derleyicinin
çıktısındaki gözlemlerdir. Çekirdek bu alanlara doğrudan erişmez.

## System V AMD64 çağrı sözleşmeleri

Tabloda **kalıcı** küme `RBX, RBP, R12, R13, R14, R15` ile geri dönülen
bağlamın `RSP` değeridir. **Normal** hizada `call` öncesi `RSP % 16 = 0`,
işlev girişinde `RSP % 16 = 8` olur. Derleyici yığının altındaki ayrılmamış
alanı kullanmaz (`-mno-red-zone`). `_start` yükleyicinin giriş noktasıdır.
`long_mode`, `idle` ve `.Lstep` iç etiketlerdir.

| Giriş | Girdi | Dönüş | Korunan | Yığın | Yan etki ve denetim |
| --- | --- | --- | --- | --- | --- |
| `_start` | EAX imza, EBX fiziksel Multiboot bilgi adresi | Dönmez | Yok | Gelen yığına güvenmez, çağrıdan önce 16’ya hizalar | GDT, WP, NX ve uzun mod. NX yoksa EAX 0xe401 ile durur. IF ve DF sıfır. EBX sıfırla genişletilip `boot_info` içine kaydedilir |
| `stop_boot` | EDI kod | Dönmez, EAX kodu taşır | Yok | Normal, yığına dokunmaz | Kesmeleri kapatır ve bekler. ABI testi kodu okur |
| `__stack_chk_fail` | Yok | Dönmez | Yok | Normal, yığını kullanmaz | GCC yığın denetimi başarısız olursa `stop_boot` üzerinden EAX 0xe501 ile durur |
| `serial_init` | Yok | Yok | Kalıcı | Normal | COM1, 115200 8N1, kesmesiz FIFO. ABI testi böleni, biçimi, kesme ayarını ve IIR üzerinden FIFO durumunu okur |
| `serial_write` | DIL bayt | Yok | Kalıcı | Normal | COM1 hazır olunca bir bayt yazar. QEMU, `serial_write_str` içinden gelenler dahil her girişin RSP değerini denetler |
| `serial_write_str` | RDI adres, RSI negatif olmayan uzunluk | Yok | Kalıcı | Normal | Tam uzunluk kadar yazar. Sıfır uzunlukta veya bitiş adresi taştığında bellek okumaz. ABI testi gömülü sıfırı da sınar |
| `context_init` | RDI taban, RSI boy, RDX yuva, RCX görev RSP’sinin kayıt adresi, R8 açılış RSP’sinin kayıt adresi | RAX ilk RSP | Kalıcı | Normal, hedef yığın **en az 80 bayt**, tepesi 16 bayta hizalı | Yığın ve her iki kayıt adresi (RCX, R8) tüm geçişler boyunca geçerli ve yazılabilir kalmalıdır. İlk çerçeveyi kurar, sayacı sıfırlar |
| `context_switch` | RDI eski RSP’nin yazılacağı adres, RSI yeni RSP | Hedefte `ret`, sonuç yok | Her bağlamın kalıcı kümesi | Normal, kayıtlı RSP’nin 16’ya bölümünden kalan 8 | Altı yazmacı saklar, RSP’yi değiştirir. ABI testi açılış, A ve B için farklı 64 bit değerleri her dönüşte denetler |
| `kernel_entry` (yalnız ABI ikilisi) | EDI imza | Dönmez | Yok | Normal | Yazmaçları ve çağrıları sınar. FIFO etkin değilse `0xbad8`, başarıda `0x414249` ile durur |
| `avis_step` (yalnız ABI ikilisi) | RDI yuva, RSI sayaç adresi, RDX açılış RSP’si, RCX taban, R8 boy | Dönmez | Çağırana dönüş yok | Normal | İlk çerçeveyi sınar, ardından A’dan B’ye ve B’den açılışa geçer. Hatalı ilk çerçevede `0xbad6`, dönüş hatasında `0xbad5` ile durur |

Asıl çekirdekte `kernel_entry` C işlevi EDI ile gelen imzayı iletir ve EAX
ile sonucu döndürür. Goose’un `avis_step` işlevi testtekiyle aynı girdileri
alır ve RAX üzerinden seçilen bağlamın RSP’sini verir. Test girişleri yalnız
`build/abi-test` içine bağlanır.

### Kesme ve kullanıcı modu sözleşmeleri

| Giriş | Girdi | Dönüş | Korunan | Yığın | Yan etki ve denetim |
| --- | --- | --- | --- | --- | --- |
| `idt_init` | Yok | Yok | Kalıcı | Normal | IF kapalıyken 256 kapıyı kurar. Vektör 8 için IST1, yalnız 128 için DPL3 seçer ve IDT’yi yükler |
| `irq_probe` | Yok | EAX 0 veya hata | Kalıcı | Normal | IF kapalı girer ve çıkar. PIC ve PIT kurulur, dönüşler ve maske sınanır |
| `timer_gate` | EDI 0 kapat, diğer değerler aç | Yok | Kalıcı ve IF | Normal | Ana PIC üzerindeki IRQ0 maskesini değiştirir |
| `.Lvec0…255`, `.Lcommon`, `irq_resume` | İşlemci çerçevesi, varsa hata kodu | Seçilen bağlamda `iretq` | Hedefin 15 genel yazmacı ve işlemci çerçevesi | Donanım 16’ya hizalar, ortak girişte toplam 176 bayt | DF temizlenir, IRQ0 sayılır ve PIC’e bildirilir. Beklenmeyen çekirdek hatası durdurur |
| `avis_irq` (Goose) | RDI çerçeve, RSI 22, RDX çerçeve adresi, RCX sayaç, R8 CR2 | RAX hedef adresi, 0 ölümcül hata | Kalıcı | Normal | Olayı işler ve hangi yığından dönüleceğini seçer |
| `preempt_probe` | Yok | EAX 0, hatada durur | Kalıcı | Normal | IF kapalı, bekleyen isteği tüketir, INT 48 ile geçişi başlatır |
| `hold_ticks` | Yok | RAX toplam kesme sayısı | Kalıcı ve RCX | Normal | Etkin Goose çağrısında iki IRQ bekler ve IF kapalı döner |
| `seed_irq` | RDI yuva 0 veya 1 | RAX ilk çerçeve | Kalıcı | Normal | BSS’de sıfırla başlayan 8 KiB yığını, korumayı ve ilk dönüşü hazırlar |
| `record_frame` | RDI 0…5, RSI adres, RDX 22 | Yok | Kalıcı | Normal | Kesme kaydını `irq_history` içine kopyalar |
| `irq_thread` | R15 görev etiketi, R12 ve R13 sıfır | Çağrıya dönmez | Durumunu kesme yolu saklar | İlk RSP 16’ya hizalı | İki sayacı artırır, tutarsızlıkta veya sınırda durur |
| `vm_init` | Yok | EAX 0 | Kalıcı | Normal | TSS ve acil yığın adresini kurar. `idt_init` çağırır |
| `vm_pages` | RDI yuva, RSI sahipli 7 fiziksel adresin dizisi, RDX 0 kur, 1 kaldır, 2 desenle doldur. RCX deney numarası | EAX 0 veya `0xe402` | Kalıcı | Normal | Çekirdek CR3’ünde geçici eşleme, silme, tablo kurma veya inceleme kopyası |
| `vm_enter` | RDI yuva, RSI fiziksel kök | RAX dönüş çerçevesi | Kalıcı | Normal | TSS.RSP0 ve CR3 değişir |
| `vm_leave` | RDI yuva, RSI kök, RDX çerçeve | RAX özel sayaç veya −1 | Kalıcı | Normal | Kökü, yığını ve korumayı doğrular, çekirdek köküne döner |
| `user_dispatch` | Yok | Yok | Tüm genel yazmaçlar ve RSP | Normal | INT 49 ile açılış dönüşünü saklar, kullanıcı olayı sonrası geri döner |
| `user_code` | RDI yuva, R13 deney numarası | Çağrıya dönmez | Yok | Özel RSP 16’ya hizalı | Veri ve yığın sıfırlarını sınar, INT 128 ile ara değer veya çıkış bildirir |
| `module_window` | RDI ilk fiziksel bayt, RSI hariç son veya kapatmak için 0 | Yok | Kalıcı | Normal | IF=0, çekirdek PD[144–152] altında doğrulanmış RAM sayfalarını RO/NX eşler veya kaldırır, CR3 yeniler |
| `app_seed` | Yok | RAX geçerli RDRAND sözcüğü veya 0 | Kalıcı | Normal | Açılışta CPUID denetimi gerekir. Her okumada taşıma bayrağı denetlenir. En çok 10 tekrar yapılır |
| `app_get_fs` | Yok | RAX mevcut FS tabanı | Kalıcı | Normal | IA32_FS_BASE okur |
| `app_set_fs` | RDI denetlenmiş kullanıcı tabanı, ilk girişte 0 veya dönüşte saklı çekirdek tabanı | Yok | Kalıcı | Normal | IA32_FS_BASE yazar |
| `_start` (harici assembly deneyleri) | Yazmaç argümanı yok | Dönmez | Yok | RSP mod 16 = 0 | Yalnız süreç durumunu değiştirir, çağrı yapar, çıkar veya beklenen hatayı üretir |
| `app_window` | RDI, RDX, RCX, R8, R9 beş fiziksel sayfa numarası dizisi, RSI adet, kapatırken 0 | Yok | Kalıcı | Normal | Çekirdek kökündeki RW/NX tabloyu değiştirir, CR3 yeniler. `brk` içinde gelen kesme ertelenir |
| `app_run` | RDI ile kök, giriş, kullanıcı RSP, çekirdek tablosu ve yuva | Süreç sonlanınca sonuçsuz döner | Kalıcı | Normal, görev başına 8 KiB korumalı çekirdek yığını | MSR, CR0/3/4, TSS.RSP0, FP ve zamanlayıcıyı kurar. Dönüşte FS ve FP’yi geri alır, yığını siler |
| `app_syscall` | RAX numara, RDI/RSI/RDX/R10/R8/R9 argümanlar, RCX ve R11 donanım dönüş bilgisi | RAX sonuç veya ölüm | RAX hariç girişteki genel yazmaçlar | İlk itmeden önce RSP0 seçilir, 176 baytlık çerçeve 16’ya hizalı | LSTAR girişi, iç vektör 256, `app_trap` yoluna düşer |
| `app_trap` | RSP, kaydedilmiş 22 sözcüğün başı | Devam veya `app_run` çağıranına dönüş | Kayıtlı çerçeve veya çağıranın kalıcı kümesi | RSP mod 16 = 0 | Uygulama FP durumunu kaydeder, çekirdek köküne döner, Goose çağrısını ve bekleyen kesmeyi işler |
| `app_resume`, `irq_restore` | RSP, hedef çerçeve | `iretq` | Çerçevedeki genel yazmaçlar ve işlemci durumu | RSP mod 16 = 0 | İlki FP durumunu ve kullanıcı CR3’ünü yükler, ikincisi ortak dönüşü yürütür |

`vm_*` ve `user_dispatch` IF kapalı çalışır. `irq_thread` ve `user_code`
doğrudan `iretq` ile başlar. Bunlar ile donanım girişleri C işlevi değildir.

## Gönüllü geçiş nasıl çalışır?

1. `avis_boot` COM1’i açar. `prepare_boot` imza ve ELF denetiminden sonra
   24 KiB aralıkta iki ayrı 8 KiB yığın ayırır. A’nın en düşük sekiz baytına
   `0xa5`, B’ninkilere `0xa6` yazar. Yığınlar düşük adreslere doğru büyür.
2. `context_init` her yığın için ilk dönüşü hazırlar. `T` yığının hemen
   sonrasındaki adres, `S = T - 72` kayıtlı RSP’dir. İlk çerçeve için
   gereken 72 bayta alttaki 8 baytlık koruma eklenir. 80 bayt yalnızca
   başlangıç düzeninin alt sınırıdır. Çalışan görevler 8 KiB kullanır.

   | Adres | İçerik |
   | --- | --- |
   | `S + 0, 8, 16` | R15 taban, R14 açılış RSP’sinin adresi, R13 görevin kayıt adresi |
   | `S + 24, 32, 40` | R12 yuva, RBP başlangıçta sıfır, RBX yığın boyu |
   | `S + 48` | İlk çalışmada `.Lstep`, sonrasında `call context_switch` sonrasındaki komut |
   | `T - 16` | O görevin 64 bit sayacı |
   | `T - 8` | Hizalama boşluğu |

3. `avis_boot` döndüğünde `kernel_entry` açılış yığınından A’ya geçer.
   `context_switch` sırasıyla RBX, RBP ve R12–R15’i iter. RSP’yi RDI’nin
   gösterdiği yere yazar, RSI’yi RSP’ye yükler, yazmaçları ters sırada alır
   ve `ret` ile hedefte devam eder.
4. `.Lstep` içinde RSP artık `T - 16` değerindedir. `avis_step` görev kimliğini,
   korumayı ve yığındaki sayacı denetleyip `resume(tasks[slot], counter)`
   çağırır. Görev sayacı artırıp COM1’e yazar. İlk dört turda `yield` ile
   sayıyı verir. Beşinci turda sonucu döndürerek biter.
5. `avis_step` sayının bir arttığını ve son turda görevin bittiğini denetler,
   sayıyı yığına ve `counts` içine yazar. `select_next` sırayı belirler.
   `context_switch` hedef yığına geçer. Görev yeniden çalıştığında `yield`
   ifadesinin değeri kendi yığınındaki sayaçtır. Görev bunu yerel sayacıyla
   karşılaştırır ve arada diğer görevin tam bir kez ilerlediğini doğrular.
6. Beşer tur bitince B açılış yığınına döner. `avis_finish` iki korumayı
   ve sayaç kayıtlarını denetler. Bozuk korumada `6`, eksik sayımda `7`,
   başarıda `0x41564953` döner. C köprüsü bu değeri saklar ve sonraki
   deneyleri başlatır. Başarı değeri ancak tümü geçerse `idle` noktasına ulaşır.

[QEMU testi](TESTING.md) seri günlüğe ek olarak iki korumayı, kayıtlı
RSP’leri ve yığınlardaki sayaçları fiziksel bellekten okur. Beşinci turda
saklanan A ve B çerçeveleri yeniden yüklenmez. Test her birindeki altı kalıcı
yazmacı o görevin son `context_switch` girişindeki değerlerle karşılaştırır.
Dönüş adresi aynı yığının önceki dönüş noktasıyla eşleşmelidir. Koruma değeri
bozulmayı saptayabilir ama taşmayı önlemez.

## Kesme çerçevesi ve ertelenmiş geçiş

Tek işlemcili `pc-i440fx-11.1` profilinde iki 8259 PIC ve PIT zaten var.
Tek periyodik kaynak için ACPI tablolarını ayrıştırmak veya APIC kurmak
gerekmiyor. `vm_init` Goose başlamadan TSS ve IDT’yi kurar.
`irq_probe` INT3 ile dönüşü sınar,
PIC tabanlarını 32 ve 40’a taşır. PIT kanal 0, kip 2 ve 11932 böleniyle
yaklaşık 100 Hz üretir. Yalnız IRQ0 açılır. Kapatmak, PIC’te bu hattı
maskelemektir. PIT saymaya devam eder.

| Çerçeve tabanından bayt | Alanlar, her biri 64 bit |
| --- | --- |
| 0…56 | R15, R14, R13, R12, R11, R10, R9, R8 |
| 64…112 | RBP, RDI, RSI, RDX, RCX, RBX, RAX |
| 120, 128 | Vektör, hata kodu |
| 136…168 | RIP, CS, RFLAGS, RSP, SS |

1. İşlemci dönüş bilgilerini yığına koyar. 8, 10–14, 17, 21, 29 ve 30
   numaralı hata girişleri işlemcinin hata kodunu kullanır. Diğerlerinde
   assembly sıfır ekler. Böylece `avis_irq` her seferinde 22 sözcük görür.
2. Kapı IF’yi kapatır. Ortak yol DF’yi temizler ve genel yazmaçları saklar.
   IRQ0 sayacı üst sınırdaysa durur. Aksi halde sayacı artırıp PIC’e
   kesmenin bittiğini bildirir. Yalnız çekirdek kodundaki `hold_wake`
   dönüşünde, `hold_ticks` bu bildirimi `cli` sonrasına bırakır. Böylece
   `iretq` ile `cli` arasında ikinci bir IRQ0 aynı bekleyişi kesemez.
   Kesme kabul eden Goose çağrıları
   `goose_active` bayrağını çağrı boyunca tutar.
   Etkin çağrıda IRQ0 yalnızca bekleme bitini de kurup aynı bağlama döner.
   Eşzamanlı bir çekirdek hatasında iç içe çağrı yapılmadan durulur.
3. Dört kesmeden sonra iki PIT yenilenmesi boyunca IF açık ve IRQ0 maskelidir.
   Sayaç 4’te kalır. Sonra `avis_busy` içindeki `hold_ticks` iki gerçek kesme
   alır. Sayaç 6 olur. Dış çağrı döndükten sonra `preempt_probe` tek bekleme
   bitini tüketir ve INT 48 ile açılış çerçevesini saklatır.
4. Goose iki ayrı korumalı yığın hazırlatır ve A’yı seçer. İki döngü gönüllü
   devir yapmaz. Her birinin R12 ve R13 sayaçları ilerler. `iretq` kesme gölgesi
   oluşturmadığından, IF kapalıyken biriken bir IRQ0 ilk komut çalışmadan hemen
   teslim edilebilir; Goose bu donanım kesmesini sayıp aynı çerçeveye bir kez
   ilerleme hakkı tanır, üst üste iki ilerlemesiz kesmede `0xe120` ile durur.
   Altı verimli dilimde Goose
   kesilen yığının adresini kaydeder, önceki ilerlemeyi denetler ve sırayla
   diğer yığını, en son açılış yığınını seçer. Assembly seçilen RSP’yi yükler,
   15 yazmacı alır, vektör ve hata kodunu atar. `iretq` aynı bağlamın RIP,
   RFLAGS ve yığınını geri yükler.

Çekirdek `-mgeneral-regs-only` ile derlenir. Yerleşik görevler FP kullanmaz.
Harici uygulamanın x87 ve SSE2 durumunu aşağıdaki giriş ve dönüş yolu saklar.

## Fiziksel çerçeveler

İlk 2 MiB’de koruma sayfaları dışında sanal ve fiziksel adres aynıdır. `boot_info` ve başvurulan her
tablo okunmadan önce adres ve uzunluk `[0x500, 0x9fc00)` veya
`[bss_end, 0x200000)` içine sığmalıdır. Metinler en çok 4096 bayt taranır.
Harita bayrağı yoksa, alan eşlenmemişse, ek tablo türü desteklenmiyorsa,
kayıt kısaysa veya aralık taşıyorsa `INVALID MAP` ile durulur. Modül
içeriği okunmaz. Tanımlayıcıdan fiziksel sınırları alınır.

[Yerleşim hesabı](../src/pages.goose) herhangi bir yüksek adrese yazmadan
önce bütün kayıtları gezer. Uzunluk, 64 bit taşma, kayıt sonu ve modül
tablosu doğrulanır. Kullanılabilir tür 1 aralığının hariç sonu hem
CPUID fiziksel adres genişliğine hem 1 TiB’a sığmalıdır. Bu sınır
RAM toplamına değil, delikler dahil fiziksel adres kapsamına uygulanır.
Sığmayan haritada açılış durur.

`N` en yüksek tür 1 sonunun 4096’ya aşağı yuvarlanmış bölümüdür.
`page_state` her çerçeve için bir bayt tutar (0 ayrılmış, 1 boş,
2 kullanımda). `P = ceil(N / 4096)` veri sayfası ve `ceil(P / 512)`
sayfa tablosu, tek bir tür 1 kaydında sığan en yüksek hizalı aralığa
yerleştirilir. İlk 2 MiB, bütün geçerli modül aralıkları ve diğer kayıt
türleriyle kesişim yasaktır. Yer bulunamazsa eşleme yapılmaz.
[vm_metadata](../arch/x86_64/spaces.S) geçici pencereyi kullanarak
tabloları kurar. Çekirdek PD[16..143] altında 32 MiB sanal adresten
başlayan en çok 256 MiB’lık pencere 4 KiB sayfalarla RW/NX ve yalnız
çekirdeğe açık eşlenir. Bu alan `.bss`’de yer tutmaz. Yüksek fiziksel
çerçeveler 64 bit tablo girdileri ile gerektiğinde doğrudan eşlenir.
RAM’in tümüne yazılabilir ikinci bir eşleme kurulmaz.

Yalnız bütünüyle tür 1 içinde kalan sayfalar boşa çıkarılır. İkinci
geçişte başka kayıtların tek bayt bile değdiği sayfalar geri alınır.
İlk 2 MiB, durum dizisi, tablolar ve modüller ayrılmış kalır. Uygulama
yüklenmeyen açılışta kullanılmayan modüller de korunur. Yükleyici normal
uygulamalarda 36 MiB, fs, dyn ve tmp profillerinde 40 MiB üstüne taşan
modülleri kullanmaz. PCI ve MMIO delikleri çerçeve havuzuna katılmaz.

`take_page` tükenince 0 verir. `give_page` hizasız, aralık dışı, ayrılmış
veya zaten boş adresleri reddeder, arama konumunu gerekirse geri taşır.
`src/memory.goose` küçük nesne ve yığınlar için 16 bayt hizalı alan verir.
İki 8 KiB yığın ve aralarındaki eşlenmeyen 8 KiB, 24 KiB yer kaplar.
İkinci yığının başlangıcı için ayırıcı bu boşluğu atlar.

## Kullanıcı görevleri ve hata sınırı

1. `_start` sayfalama başlarken CR0.WP ve EFER.NXE’yi etkinleştirir.
   İlk 2 MiB için tek bir 512 girişli tablo kurar. `.text` RX, `.rodata`
   R/NX, yazılabilir veri ve yığınlar RW/NX olur. WP çekirdek yazmalarında
   da salt okunur izinleri uygular. NX yürütmeyi engeller. NX yoksa açılış durur.
2. Her yuvaya dört tablo, kod, veri ve yığın için yedi çerçeve ayrılır.
   Yerleşik deneyde önce ayrı bir sahip yedisini de `0xa55aa55aa55aa55a`
   deseniyle doldurur. Goose iade eder, yeniden alır ve fiziksel adresleri
   karşılaştırır. `vm_pages` eski deseni doğrular, siler ve 3.584 sözcüğün
   tümünün sıfır olduğunu denetler. Tablolar ve kod bundan sonra kurulur.
   Kullanıcıya geçmeden önce `0x200000` konumundaki geçici RW/NX penceresi
   kaldırılır, CR3 yenilenir. İki kökün çekirdek dalı ayrıcalıklıdır.
3. Her kullanıcı kökünde `0x40000000` kod (RX), `0x40001000` veri (RW/NX),
   `0x40003000` yığındır (RW/NX). Alt ve üst komşular `0x40002000` ve
   `0x40004000` eşlenmez. INT 49 ile Goose görevi seçer. Assembly CR3 ve
   TSS.RSP0’ı kurar. İlk `iretq` için CS `0x23`, SS `0x1b`, IOPL 0’dır.
   İlk genel yazmaçlar yuva ve deney numarası dışında sıfırdır. Zamanlayıcı
   maskelidir. Kullanıcıya açık tek yazılım kapısı INT 128’dir.
4. A ve B veri ile yığının sıfır olduğunu denetler, aynı sanal adrese
   sırasıyla 42 ve 1 yazar. INT 128 üzerinden çekirdeğe dönüp devam
   ettiklerinde CF, DF ve özel sayaçlarını sınarlar. A her deneyde farklı
   bir ihlal yapar. Goose sayfa hatasında hata kodunu ve CR2’yi, ayrıcalık
   hatasında vektör ve hata kodunu denetler. A’ya dönülmez. B kendi sayacını
   2’ye yükseltip çıkar. Beklenmeyen sonuç test hatasıdır.
5. `vm_leave` çekirdek köküne, ortak dönüş açılış yığınına geçer.
   `avis_reap` biten görevin dört tablosunu yalnız testçinin okuyacağı
   çekirdek alanına kopyalatır. Yedi çerçeveyi ve sabit çekirdek dönüş
   yığınını siler. Çerçeveleri iade eder, her biri için ikinci iadenin
   reddedildiğini doğrular. Sabit yığınlar fiziksel ayırıcıya girmez.

## Yığınlar, hatalar ve derleme

Açılış, iki gönüllü görev, iki zamanlayıcı görevi, iki kullanıcı dönüşü ve
acil durum için sekiz çekirdek yığını vardır. Açılış yığını 56 KiB, diğerleri 8 KiB. Her yığının
yuvasında ilk ve son 4 KiB sayfaları eşlenmez. Böylece bir yuvanın
taşması komşu yığına doğrudan yazamaz. Yığın hasarında ikinci bir hata
oluşursa işlemci vektör 8 için TSS.IST1 üzerinden ayrı acil yığına geçer.
Sınırın ötesine tek sıçramayla yapılan her yazmayı engelleme iddiası yoktur.

Beklenen INT3 yalnız açılış denemesinin kendi dönüş adresinde kabul edilir.
Beklenmeyen çekirdek istisnası tekrar Goose’a girmez. `stop_boot` IF ve
DF’yi temizleyip `0xe100 | vektör` ile durur. Günlüğe adres, yazmaç ya da
kullanıcı belleği basılmaz. QMP ve GDB yalnız güvenilen test makinesindedir.

GCC hem Goose çıktısını hem C köprüsünü `-fstack-protector-all`,
`-mstack-protector-guard=global`, `-fstack-clash-protection`,
`-fno-strict-overflow`, `-mno-red-zone` ve `-mgeneral-regs-only` ile derler.
İlk C çağrısından önce [açılış kodu](../arch/x86_64/boot.S) CPUID.01H:ECX[30]
bitini ve RDRAND çıktısını denetler. İki ayrı örnekten ikincisinin alt baytı
sıfırlanarak yığın koruma değeri kurulur. Sonuç sıfırsa açılış durur.
[Üretici](../src/application.goose) sıfır, tüm bitleri bir veya bir çift
içinde yinelenen 64 bitlik sözcükleri reddeder. Bu denetim arızalı bazı
kaynakları yakalar. Kaynağın kalitesini bağımsız olarak ölçmez.
Açılışta hata `0xe402` ile durdurur. PIE tabanları ve `AT_RANDOM` için
ayrı çiftler ayrılır. Hata ilk yüklemede `ELF REJECT 51 EAGAIN` verir.
`execve` hatasında eski görüntü korunur ve çağrı `-11` döner.
Assembly’ye derleyici koruması eklenmez. Bu sınırda 16 bayt çağrı hizası,
kalıcı yazmaçlar, yığın sayfaları ve gerçek dönüş çerçevesi
[ayrıca sınanır](TESTING.md).

## Aşama 3’e giriş · Harici statik ELF64

`-append avis-run` ile açılış denetimlerinden sonra bir veya iki Multiboot v1
modülü sırayla çalışır. Aynı anda tek süreç yaşar. `entry.c` üretilen Goose
ABI’sinin istediği sınırlı `sl_u8` pencere dilimini iletir ve `avis_load`,
`app_run`, `avis_release` adımlarını iç içe geçmeden çağırır.
[Referans program](../tests/progs/hello-libc.c) gerçek GCC ve statik glibc
başlangıcını çalıştırmak için C ile yazıldı. Çekirdeğe libc bağlanmaz.

Multiboot üst verileri ilk 2 MiB içindedir. Statik kipte her dosya çekirdek sonundan
itibaren, sonu en fazla `0x2400000` olacak şekilde boş ve kullanılabilir RAM
sayfalarına sığmalıdır. Harita denetimi modül sayfalarını ayırmadan önce
yapılır. İmge en çok 16 MiB’dir. Doğrulanmış dosyayı örten sayfalar yalnız
çekirdek kökünde `0x12000000` tabanlı RO/NX pencerede açılır. Goose ilk sayfa
içi konumu ve tam uzunluğu kullanır. Pencere ret veya başarıda kapatılır.
Bu sanal adresin kullanıcı kökündeki anlamı bağımsızdır.

### Doğrulama ve adres alanı

1. [Yükleyici](../src/loader.goose) dosyayı bayt diliminden küçük endian
   okur. 64 baytlık başlık, iki sürüm alanı, sınıf, mimari ve tür doğrulanır.
   Yalnız x86-64 `ET_EXEC` kabul edilir. En fazla 32 adet 56 baytlık program
   başlığı vardır. Dosya ve bellek toplamları taşmaya karşı toplanmadan
   önce sınanır. `PT_INTERP`, `PT_DYNAMIC` ve yürütülebilir
   `PT_GNU_STACK` reddedilir.
2. [ELF program başlıkları](https://refspecs.linuxfoundation.org/elf/gabi4+/ch5.pheader.html)
   içindeki her yükün dosya boyu bellek boyunu aşamaz. Bu profil pozitif
   ikinin kuvveti hizalama, eşit adres ve konum kalanları, okunabilir
   segmentler ve sayfa düzeyinde ayrıklık ister. x86 sayfa izinleriyle
   yalnız yazma veya yalnız çalıştırma sunulmaz. W+X ve bilinmeyen yük bayrakları reddedilir. Giriş,
   yürütülebilir bir segmentin yuvarlanmamış bellek aralığında olmalıdır.
3. Tek, boş olmayan `PT_TLS` için dosya boyu bellek boyunu aşamaz.
   Dosya ve kullanıcı aralıkları taşamaz. Hizalama 1..4096 içinde ikinin
   kuvvetidir ve adres ile dosya kalanı aynıdır. Bellek alanı tek bir
   yükün içindedir, başlangıç verileri aynı dosya baytlarına karşılık gelir.
   glibc TLS örneğini kurar ve FS tabanını bildirir. `.tbss` sıfırları bu
   örnekte denetlenir. Şablondan sonraki adresler `.init_array` ile
   paylaşılabildiğinden oraya sıfır yazılmaz. Tek `GNU_RELRO` alanı boş
   olamaz, taşmadan yazılabilir bir yüke sığmalıdır. Başlangıçtan sonra
   glibc `mprotect` ile sayfaları gerçekten salt okunur yapar.
   `GNU_PROPERTY`, `NOTE` ve `SFRAME` eşleme oluşturmaz.
4. [Kuruluş](../src/application.goose) gereken tabloları sayar.
   Eski 1 MiB sınırı, 193 sayfalık libc örneği için ayrılan 256 yük
   sayfası ve tek sayfalık adres tablosuyla bağlantılıydı. Artık dosya
   baytları ve BSS dahil sayfaya yuvarlanmış PT_LOAD toplamı ayrı ayrı
   16 MiB ile sınırlıdır. Başlangıç bütçesi 3 üst tablo + 10 alt tablo
   + gerekirse 1 başlık kopyası + 16 yığın + 4096 yük = 4126 çerçeve.
   Seyrek yüklerde fazladan tablolar da bu bütçeye sığmalıdır. Olası
   heap dizin geçişi baştan sayılır. 64 heap sayfasıyla üst sınır
   4190’dır. Beş dizide 32 bit sayfa numaraları tutulur. 64 bit adresler
   eşlemede yeniden oluşturulur. Kısmi ayırma geri
   alınır. Çerçeveler sayfa başına sıfırlanır. Ana görüntüden yalnız
   doğrulanmış dosya aralığındaki tam 4096 baytlık parçalar toplu
   kopyalanır. Kalan baytlar ayrı işlenir. İade sırasında sıfırlanan
   her sayfanın tamamı ikinci bir geçişte denetlenir.

| Sanal aralık, son hariç | Uygulama kökündeki izin |
| --- | --- |
| `0 .. 0x200000` | Çekirdek dalı, yalnız ayrıcalıklı erişim. Önceki korumalar geçerli |
| `0x200000 .. 0x400000` | Kapalı. Yalnız çekirdek kökünde bu süreç için ayrılan fiziksel sayfalara RW/NX pencere |
| `0x400000 .. 0x3fe00000` | `PT_LOAD` sayfaları RX, R/NX veya RW/NX. Heap ilk eşlemede RW/NX |
| `0x3fe00000 .. 0x3fe01000` | Başlık tablosu bir yükte bütünüyle yoksa özel R/NX kopyası |
| `0x3ffef000 .. 0x3ffff000` | Tanı imajında 16 sayfa RW/NX kullanıcı yığını. Hemen alt ve üst sayfalar kapalı |

Diğer kullanıcı adresleri eşlenmez. RSP yığın sonundan 400 bayt aşağıda,
16’ya hizalıdır. `argc` ardından modülün en çok 63 baytlık dosya adı
(örneğin `hello-libc`), isteğe bağlı `42` için işaretçiler, `argv` sonu
ve boş `envp` için iki sıfır gelir. Yardımcı çiftler sırayla `AT_PAGESZ`,
`AT_ENTRY`, `AT_PHDR`, `AT_PHNUM`, `AT_PHENT`, `AT_RANDOM` (16 bayt,
iki app_seed örneği), `AT_HWCAP=0x07000001`, `AT_UID`,
`AT_EUID`, `AT_GID`, `AT_EGID` (varsayılan dört değer de 1000), `AT_SECURE=0`,
`AT_CLKTCK=100`, `AT_EXECFN` (dosya adı) ve `AT_NULL` değerleridir.
İlk `iretq` için CS=0x23, SS=0x1b ve RFLAGS=0x202 olur.

### FP ve TLS

[Açılış](../arch/x86_64/boot.S) CPUID ile NX, SMEP ve SMAP desteğini
sınar. Bir özellik yoksa işlemci sayfalama başlamadan durur. CR4
bit 20 ve 21 açıktır. [İşlemci kılavuzu](https://cdrdv2-public.intel.com/843856/253668-sdm-vol-3a-dec-24.pdf#page=75)
bu iki korumayı açıklar. Kesme girişinde CLAC, SYSCALL girişinde FMASK
kullanıcıdan gelen AC bitini temizler. Yalnız gömülü yalıtım deneyinin
sabit sayacı, kök ve yığın denetiminden sonra STAC ile CLAC arasındaki
tek okuma komutuyla alınır. Uygulama çağrıları ayrıcalıklı pencereden
kopyalar.

`app_run` çekirdeğin CR0 ve CR4 değerlerini saklar. EM ve TS temizlenir,
OSFXSR ile OSXMMEXCPT açılır, OSXSAVE kapatılır. Çekirdek ile tek etkin
uygulamanın ayrı, 16 bayta hizalı 512 baytlık `FXSAVE64` alanları vardır.
Başlangıçta FS tabanı ve XMM0..15 sıfır, x87 boş, CW=0x037f ve MXCSR=0x1f80
olur. Kullanıcıdan gelen kesme veya çağrıda `app_trap` durumu saklayıp
temiz FP durumunu yükler. `avis_app_event` son iki dilimini yığından alır.
İç kesme Goose’a yeniden girmez. `app_resume` her dönüşte `FXRSTOR64`
uygular. Çıkışta çekirdek FS ve FP durumu geri gelir, iki kayıt alanı
silinir ve CR4 ile CR0 eski değerlerine döner. AVX ve XSAVE kullanılmaz.

### Sistem çağrısı ve yaşam döngüsü

Tek CPU’lu QEMU profilinde her yuva kendi 8 KiB çekirdek yığınını kullanır.
`app_run` EFER.SCE, STAR=0x0010000800000000, LSTAR=`app_syscall` ve
FMASK=0x47700 kurar. [SYSCALL](https://www.felixcloutier.com/x86/syscall)
dönüş adresini RCX’e, bayrakları R11’e koyar. Bu ikisinin komuttan önceki
değerleri korunmaz. Assembly girişindeki değerler RAX dışında aynen
geri yüklenir. Kullanıcı RSP’sine yazmadan önce TSS.RSP0 seçilir.
Çekirdek kökünde çalışan Goose’a 22 sözcüklük kesme biçimi iletilir.
Dönüş `sysret` yerine ortak `iretq` yolunu kullanır. INT 128 bu programlar
için bir sistem çağrısı değildir.

[Goose dağıtıcısı](../src/syscall.goose) bilinmeyen numaralara −38
(ENOSYS) döndürür. `write` sırasıyla 1/2 dışındaki
tanıtıcıyı −9 (EBADF), sıfır boyu 0, işaretli 64 bitin pozitif sınırını
aşan boyu −22 (EINVAL) ile yanıtlar. Aralık dışı, taşan veya okunamayan
tampon −14 (EFAULT) verir. Önce aralığın dokunduğu **her** sayfanın
tablo zinciri, kullanıcı izni ve çerçeve sahipliği doğrulanır. İkinci
geçişte çeviri yeniden yapılır. Kullanıcı adresi doğrudan okunmaz.
Ayrıcalıklı pencereden en çok 256 bayt ve sayfa sonuna kadar kopyalanır.
COM1’e yazılan ara tampon temizlenir. Sonuç yazılan bayt sayısıdır.

Yazılacak kullanıcı belleği de kopya öncesi tüm sayfalarıyla ve yazma
izniyle denetlenir. Aşağıdaki davranışlar bu tek süreç profiliyle sınırlıdır.

| Numara ve ad | İşlem |
| --- | --- |
| 5 `fstat` | 1 ve 2 için sıfırlanmış 144 baytta nlink=1, S_IFCHR ve 0620, blok=4096. AVFS dosyaları aşağıda, geçersiz fd için EBADF |
| 10 `mprotect` | Hizalı başlangıç, pozitif boy, tam aralık ön denetimi. Okuma kalır, yalnız W veya X kaldırılabilir. W+X, çekirdek alanı ve yetki artışı EPERM. CR3 dönüşte yenilenir |
| 12 `brk` | Son yükün bitiminden sonraki ilk hizalı adres tabandır. Sıfır, sınır dışı veya ayırma hatasında eski son döner. En çok 64 sayfa (gözlenen 34’ün üst ikinin kuvveti), başlık alanına girmez. Yeni sayfalar sıfır ve NX. Küçülmede tam sayfalar kaldırılıp silinir ve ikinci iade reddedilir. Koruma ilk eşlenmemiş sayfada başlar |
| 158 `arch_prctl` | SET_FS için kullanıcı aralığı ve eşleme şarttır. GET_FS sekiz bayt yazar. Diğer kodlar EINVAL |
| 218 `set_tid_address` | Yazılabilir dört bayt, çağıran iş parçacığının kimliği |
| 35 `nanosleep`, 230 `clock_nanosleep` | Göreli bekleme ve `clock_nanosleep` ile mutlak son tarih. Saat kimliği 0 veya 1, bayrak 0 veya 1. En küçük adım 10 ms. Aile bütçesi tükenirse EAGAIN |
| 72 `fcntl` | AVFS'de F_GETFD, F_SETFD, F_GETFL, F_DUPFD ve F_DUPFD_CLOEXEC. Standart akışlarda yalnız iki sorgu desteklenir |
| 89 `readlink`, 267 `readlinkat` | AVFS'de son bağlantının içeriğini sonlandırıcı eklemeden verir. `/proc/self/exe` adlandırılmış modülün dosya adını kök altında, execve sonrasında çözülen konuk yolunu verir. Sınır 128 bayttır. Adsız tampon için ENOENT |
| 204 `sched_getaffinity` | Çağıranın grubunda sekiz baytlık maske döner. Tek işlemcide 1, iki işlemcide 3 |
| 273 `set_robust_list` | 24 bayt okunabilir başlık kaydı. TID ve liste adresleri çıkışta unutulur. Sahipsiz kilit listesini dolaşmaz |
| 302 `prlimit64` | PID 0 veya 1, değişiklik yok. STACK dinamik konsol uygulamasında 327680, diğerlerinde 65536. NOFILE değeri dosya sistemi varsa veya tavan düşürülmüşse `fd_ceiling`, aksi halde 3. İki sınır aynı, yazılabilir 16 bayt gerekir |
| 318 `getrandom` | 0..16 bayt, bayrak 0 veya 1. RDRAND hatasında kullanıcı tamponuna yazmadan EAGAIN, geçersiz uzunluk veya bayrakta EINVAL, yazılamayan alanda EFAULT |
| 334 `rseq`, 309 `getcpu` | İş parçacığına özel 32 baytlık kayıt ve silme. Kesinti veya taşıma sırasında geçerli imzalı iptal adresine dönüş. Sistem çağrıları CPU 0 üzerinde işlenir |
| 16 `ioctl` | Konsolda TCGETS, TCGETS2 ve TIOCGWINSZ. Ham seri hatta terminal sorguları ENOTTY verir |
| 202 `futex` | Süreç içi WAIT, WAKE ve bit maskeli çeşitleri. Süre dolarsa yalnız bekleyenin dönüş değeri ETIMEDOUT olur |

Çağrı sırasında kesmeler ancak tam çerçeve ve `goose_active` hazır olunca
açılır. IRQ0 sayacı artırır, PIC’e bildirim gönderir ve tek bekleme bitini
kurar. Çağrı bitince IF kapanır. Çağrı sonucunu taşıyan çerçeve hazır
olduğunda bekleyen bit bir kez tüketilir. Hem doğrudan kullanıcı kesmesi
hem ertelenen kesme `avis_deadline` içinde ailenin 100 kesmelik ortak
bütçesini denetler. Süre kaldıysa ve çağrıyı başlatan görev hâlâ seçiliyse
sıra bir sonraki çalışabilir göreve geçer. Bekleme ve engellenen G/Ç için devir
sayaç güncellemesine kadar ertelenir. Çıkışta zaten görev değiştiyse
önceki çağrının kesmeleri yeni göreve yazılmaz. Üst süreç
`wait4` ile beklemeye girdiğinde henüz çalışmamış çocukları ilk turda
önceliklidir. Uzun bir çağrı yarıda kesilmez. Gerçek zaman garantisi yoktur.

`exit` (60) ve `exit_group` (231) düşük sekiz biti saklar ve görevi ölü işaretler. Kullanıcı hatası
yalnız o görevi sonlandırır. İki yol da ana köke ve açılış yığınına döner.
Zamanlayıcı maskelenir, SCE kapatılır ve çekirdek dönüş yığını silinir.
Goose tüm çerçeveleri temizleyip sıfır olduklarını denetler, pencereyi
kapatır ve her iadenin ardından ikincisinin reddini sınar. Sürece ait açık
dosya tanıtıcıları temizlenir. Sonuç COM1’de raporlanır. Bekleyen modül varsa baştan yüklenir.

## AVFS sürüm 1

`-append "avis-run fs line" -initrd build/root.avfs,build/hello-read,build/hello-read`
ilk modülü veri olarak ayırır. Ardından bir veya iki ELF çalışır. Fiziksel
üst sınır 40 MiB olur. İlk modül RAM ve uzunluk denetiminden sonra
yalnız ana kökte 306 MiB adresine RO/NX eşlenir. Bağlanamayan imaj için
AVFS REJECT yazılır ve bu kuyruk kapatılır. Büyük ve geçersiz fs modülünde ELF REJECT 33 üretilir. Host yolu açılmaz.

Küçük uçlu başlık AVFS, u32 sürüm ve u32 kayıt sayısı içerir.
[Okuyucu](../src/files.goose) kök dışındaki her kayıt için sırayla
u32 ebeveyn, tür (1 dosya, 2 dizin, 3 bağlantı, 5 çalıştırılabilir dosya), ad boyu, veri boyu
ve 64 bayt ad alır. Kayıtların ardından aynı sırada bitişik veriler
gelir. Klasik AVFS için 1 MiB ve yedi kayıt, daha büyük veya dyn
imajları için 4 MiB ve 32 kayıt üst sınırdır. Modülün ikinci kopyası
oluşturulmaz. Kök 0'dır. Ebeveyn daha önce tanımlanmış bir dizindir.
Yol son NUL hariç en çok 1024 bayt, bileşen en çok 255 bayttır.
Kullanıcıdan bir sayfalık geçici tampona alınır. Bağlantı izleme
40 adımda durur. Her süreç varsayılan olarak 32 tanıtıcıya sahiptir. 0–2 konsola
ayrılır. Kalan 29 yuva kapanışta veya süreç bitişinde temizlenir. O_RDONLY,
O_DIRECTORY, O_NOFOLLOW ve O_CLOEXEC kabul edilir. Yalnız okuma profilinde dosya
modu 0644, dizin modu 0555, bildirim bloğu 4 KiB olur. SEEK_SET,
CUR ve END sonucunun üst sınırı 2^63−2'dir. Çalışma dizini köktür.
İzin değişimi ve yazma yoktur. Eski modülsüz profil NOFILE=3 kalır.

| Assembly | Girdi | Dönüş | Korunan | Hizalama | Etki |
| --- | --- | --- | --- | --- | --- |
| fs_window | RDI 1 açar, 0 kapatır | yok | RBX, RBP, R12–15, RSP | girişte RSP mod 16 = 8 | Modül tablosunu kopyalar veya siler, PD[4–5] ve CR3 güncellenir |

## Dizin sınırıyla dosya açma

[openat2](../src/disk.goose) çağrısı 437, 24 baytlık `open_how` yapısını
bir kez kopyalar. Sırayla flags, mode ve resolve alanları 64 bittir.
Kısa yapı EINVAL, uzun yapı E2BIG, erişilemeyen herhangi bir bayt EFAULT
verir. O_CREAT yokken kip sıfır olmalıdır. Yalnız 0000–0777 kabul edilir.
[Ortak çözümleyici](../src/files.goose) dizinin numarasını saklar ve
dosya oluştururken üst dizini aynı kuralla yeniden çözer. Bu işlem boyunca
ikinci işlemci kullanıcı kodu yürütmez ve ilk işlemci süreç değiştirmez.

| resolve alanı | Davranış |
| --- | --- |
| 0 | Normal openat yolu |
| 4 RESOLVE_NO_SYMLINKS | Ara veya son bağlantı ELOOP |
| 8 RESOLVE_BENEATH | Mutlak ad veya bağlantı hedefi, başlangıç dizininin üstüne geçiş EXDEV |
| 16 RESOLVE_IN_ROOT | Mutlak yol ve bağlantılar başlangıç dizininden çözülür. Üst dizine çıkış orada durur |

8 ve 16 birlikte, ayrıca listelenmeyen bitler EINVAL verir. 4 her iki
sınırla da kullanılabilir. O_NOFOLLOW yalnız son bağlantıyı reddeder.
O_CREAT ve O_EXCL ile zaten var olan son bağlantı EEXIST verir.
Bu ayarlar tek bir çağrı içindir. Diğer işlemlerin kökünü değiştirmez.

## Süreç kimlikleri

Güvenilen önyükleyici, `avis-run` ve varsa `quota` ve `pool` seçeneklerinden sonra
`user UID GID` verebilir. [Ayrıştırıcı](../src/application.goose) sıfırı,
65534 üzerini, ondalık olmayan değerleri, eksik alanı ve fazladan
kimliği reddeder. Hatalı seçimde program başlamaz. Seçim yapılmazsa
UID ve GID 1000 olur. Tek çift bütün programlar içindir. İki çift için
iki çalıştırılabilir modül gerekir. Dosya sistemi ve paket modülleri bu
sayıya katılmaz. Örneğin `avis-run user 2001 3002 user 2002 3002 disk`
aynı birincil gruptaki iki ayrı kullanıcıyı sırayla başlatır.

Gerçek ve etkin kullanıcı kimliği aynıdır, grup için de aynı kural geçerlidir.
[Çağrılar](../src/syscall.goose) 102/107 ile kullanıcı, 104/108 ile grup
kimliğini verir. 105 ve 106 yalnız var olan değeri kabul eder. Değişiklik
isteği EPERM verir. Ek grup, yönetici istisnası veya set-ID yürütmesi yoktur.
[Süreç kaydında](../src/process.goose) 98 ve 100 ofsetlerinde iki 16 bit
kimlik saklanır. Çocuk bunları ve dosya oluşturma maskesini devralır.
`execve` yeni yığındaki kimlikleri bu değerlerden kurar.

[Diskte](../src/disk.goose) kök yine 1000/1000 ve 0755'tir. Yeni dosya,
bağlantı ve dizinler oluşturanın kullanıcı ve grup kimliğini taşır.
Özel RAM diskinde `/tmp` sahibi çalıştırılan kullanıcıdır. AVFS salt
okunurdur ve kimlik değiştirecek üstveri içermez.

## Açık dosya hakları

[Avis çağrısı](../src/files.goose) `0x4157(fd, keep)` yalnız çağıran sürecin
açık dosya veya dizin tanıtıcısındaki hakları azaltır. Başarıda 0 döner.
`keep` alanında olmayan haklar, bu tanıtıcı kapanana kadar geri alınamaz.
Sıfır maske bütün hakları bırakır. `close` her zaman serbesttir.

| Bit değeri | Denetlenen işlem |
| ---: | --- |
| 1 | Okuma |
| 2 | Yazma |
| 4 | Açık dosyayı `ftruncate` ile boyutlandırma |
| 8 | `fstat` |
| 16 | Konum değiştirme |
| 32 | `fsync` ve `fdatasync` |
| 64 | Dizin tanıtıcısına göre yol çözme |
| 128 | Dosyadan özel eşleme. Okuma hakkı da gerekir |

Açılış hakları nesne ve açma kipinden türetilir. Geçersiz veya kapalı
tanıtıcı, soket ve konsol EBADF, 255 üzeri maske EINVAL, hak ekleme EPERM
verir. Önceden bırakılmış bir hak gerektiren işlem EACCES verir.
Açma kipine aykırı okuma ve yazma EBADF vermeyi sürdürür.
[Disk](../src/disk.goose) ve AVFS çağrıları veri kopyalama, konum veya
boyut değişimi öncesinde denetlenir. Dizin çözümünde her iki yeniden
adlandırma yolu ayrıca denetlenir.

[Süreç tablosu](../src/process.goose) her 24 baytlık tanıtıcı kaydının 20.
ofsetinde hakları saklar. `fork` ile konum paylaşılır, haklar kopyalanır.
`execve` açık kalan tanıtıcıların haklarını korur. Tanıtıcı kısıtı önceden
alınmış eşlemeleri değiştirmez. Yeni açılışlar normal yol ve kimlik
kontrollerinden geçer.

## Özel bellek eşlemeleri

[Goose uygulaması](../src/vma.goose) 9, 10 ve 11 numaralı çağrılar için
statik tanı profilinde 0x20000000 tabanından başlayarak 4096 özel sayfa (16 MiB) yönetir.
İlk uygun boş aralık seçilir. Her 512 sayfa için bir donanım tablosu ve
bir kayıt çerçevesi ihtiyaç oldukça ayrılır. Her kayıt fiziksel çerçeve
ve koruma bitlerini tutar. En çok sekiz grup kullanılır. Son eşlemenin
iadesinde tablolar da bırakılır. Ayrılamayan çerçeveler için yeni tahsisler
geri alınır. ELF ile aynı dizin girişini kullanan gruba izin verilmez.
Dosyanın son sayfası sıfırla doldurulur, sonrasını isteyen
eşleme reddedilir. MAP_SHARED ve bilinmeyen bayraklar EINVAL alır.
FIXED yalnız bu alan içinde değiştirir. NOREPLACE çakışırsa EEXIST
döner. PROT_NONE yaprağı sıfırdır. W+X reddedilir. Kullanıcıya dönüşte
CR3 yeniden yüklenir. [Köprü](../arch/x86_64/entry.c) 2–346 MiB sanal aralığını
çekirdek dilimi olarak sunar. 2–20 MiB kurulum, 32–288 MiB fiziksel
sayfa durumları, 288–306 MiB modül, 306–310 MiB AVFS, 310–328 MiB özel
eşlemeler, 328–344 MiB geçici dosyalar veya diskten okunan ELF ve
344–346 MiB süreç deposu içindir. Yalnız gerekli sayfalar eşlenir. Bu alanlar kullanıcı köküne
çekirdek eşlemesi olarak eklenmez.

| İşlev | Girdi | Dönüş | Korunan | RSP mod 16 | Etki |
| --- | --- | --- | --- | --- | --- |
| vm_alias | RDI sıra, RSI fiziksel sayfa veya 0 | yok | RBX, RBP, R12–15, RSP | 8 | Ana PD[155–163], tablo ve CR3 değişir |
| tmp_alias | RDI sıra, RSI fiziksel sayfa veya 0 | RAX eski fiziksel adres | aynı | 8 | Ana PD[164–172], tablo ve CR3 değişir |
| vm_zero | RDI çekirdek eşlemesi | yok | aynı | 8 | 4096 bayt siler |
| vm_clean | RDI çekirdek eşlemesi | RAX temizse 1 | aynı | 8 | 512 sözcük okur |

## Süreç ve çağrı kapısı

[Goose süreç yönetimi](../src/process.goose) her modülü PID 1 olarak başlatır.
Aynı işlemci üzerindeki süreçler ayrı kullanıcı kökleri kullanır. Bir ailede en
çok 16 PID vardır. Kaydedilen bir PID 36.864 bayttır. Durum, ebeveyn, bekleme
sonucu, kullanıcı FS tabanı, maske ve sayaçlar ilk 128 bayttadır. 128'de
22 sözcüklük kesme çerçevesi, 304'te 512 bayt FP, 816'da 32 tanıtıcı,
1584'te sayfa tablosu indisleri ve 2096'da 4190 çerçeve adresi başlar.
35.840'tan sonra özel eşlemelerin grup bilgileri tutulur. Yuvanın son 64
baytındaki anahtarlar `fork` ve `fcntl` ile çoğaltılan tanıtıcılarda ortak
dosya konumunu izler. Haklar ve çalıştırmada kapanma bayrağı ayrı kalır.
Yeniden açılan dosya yeni bir konumla başlar. Ek üç yuva
ve bir AD02 kopyasının sığdığı süreç deposu 19 × 36.864 + 289 × 512
yani 848.384 bayttır. Alan açılışta BSS içinde tutulmaz. Her uygulama
ailesi için RAM’den 208 sayfa ayrılır, son çıkışta silinir ve iade edilir. Bu düzen sayfa
sahipliğini ilk işlemcide ve dinamik çekirdek yığını olmadan takip eder.

| Çağrı | Uygulanan alt küme |
| --- | --- |
| 13 rt_sigaction, 14 rt_sigprocmask, 15 rt_sigreturn | 8 bayt maske, gruba ortak işleyiciler. İş parçacığı başına tek etkin işleyici. Dönüş durumu çekirdekte saklanır |
| 39 getpid, 110 getppid | Yuva + 1 ve ebeveyn PID |
| 56 clone, 57 fork | SIGCHLD veya 0x1200011, ayrı sayfaların tam kopyası, çocukta RAX 0. CLONE_VM, FS, FILES, SIGHAND ve THREAD birlikte verilirse ayrı yığınlı iş parçacığı açılır. fork çocuğunda yalnız çağıran kalır |
| 59 execve | AVFS tür 5 veya diskte ya da RAM'de yürütme izinli dosya. Her vektör en çok 16 girdi, dizgiler toplam 2048 bayt |
| 61 wait4 | Kendi çocuğu veya −1, 0 veya WNOHANG, rusage boş. Normal kod üst baytta, UD alt baytta 4, diğer kullanıcı hatası 11 |
| 60 exit, 231 exit_group | Çocukta sonuç bırakılır. Kök önce çıkarsa kalan çocukları çekirdek devralır |

PIT kesmesinde sıradaki çalışabilir PID seçilir. Bekleyen süreç çalışmaz.
Uyanışta durum sözcüğü ebeveynin kendi adres alanına kopyalanır.
Çocuk çıkınca sayfaları iade edilir. Sonucu beklenene kadar PID yuvası
tutulur. Yetimleri PID 1, o da çıktıysa çekirdek (PPID 0) devralır.
PID 1 yuvası aile tamamlanana kadar yeniden kullanılmaz. Çekirdeğin
devraldığı süreç çıkınca bekleme kaydı da temizlenir. En son süreç
çıkınca ilk ebeveynin sonucu raporlanır. 100 zamanlayıcı kesmesi bütün modül için ortaktır.
Kesme Goose çağrısını ortasından keserek başka bir göreve geçmez.

`execve` dizgileri ve vektörleri eski kökten geçici yuvaya alır. Yük
denetimi ve yeni sayfa tahsisi başarılı olana kadar eski görüntü korunur.
Başarıda statik auxv yeni programın PHDR, ENTRY ve EXECFN bilgilerini taşır.
CLOEXEC tanıtıcıları silinir, FS ve FP sıfırlanır, eski sayfalar bırakılır.
Statik ve dinamik programlarda fork özel eşlemeleri, boşlukları ve PROT_NONE durumunu
ayrı tablolara kopyalar. Geçici 4605–4607 yuvaları kopyalamada kullanılır.
Tanıtıcı kaydındaki 16 bit üyelik maskesi aynı açık dosyanın konumunu
paylaşan süreçleri gösterir. close, CLOEXEC ve çıkış üyeliği bitirir.
Yeniden açma yeni konum alır. dup yoktur. Kalıcı AD01 kipinde fork
vardır. Açık nesneyi kaldırma veya üzerine yazacak biçimde yeniden
adlandırma EBUSY verir. Diskteki çalıştırılabilir dosya da aynı ELF denetiminden geçer.

[Çevrimdışı disk aracı](DISK_TOOLS.md) AD01 ve AD02 içeriklerini yeni bir
AD03 imajına aktarır. Çekirdek kendiliğinden dönüşüm yapmaz.

### Süreç kotaları

`avis-run quota 600 80 fs line` örneği AVFS kipinde her kök sürece 600
özel 4 KiB sayfa ve 80 PIT kesmesi verir. `quota` bölümü seçimliktir ve
varsa `avis-run` sözcüğünün hemen ardından gelir. Sayfa aralığı 1–8302,
kesme aralığı 1–100, varsayılanlar üst sınırlardır. Geçersiz seçenek
`0xe605` ile reddedilir. Modül başına 100 kesmelik ortak emniyet sınırı
ayrıca işler. Bir alt süreç zinciri bu sınırı yenileyemez.

[Avis çağrısı](../src/syscall.goose) `syscall(0x4156, işlem, sayfa, kesme)`
yalnız çağıran PID üzerinde çalışır. Linux çağrısı değildir.

| İşlem | Sonuç |
| --- | --- |
| 0 | İki tavanı birlikte düşürür. Sıfır verilen alan değişmez. Başarıda 0 |
| 1, 2 | Sırasıyla geçerli sayfa ve kesme tavanı |
| 3, 4 | Sırasıyla kullanılan özel sayfa ve harcanan kesme sayısı |

Sorguda iki değer de sıfır olmalıdır. Artırma girişimi EPERM, mevcut sayfa
kullanımından küçük veya harcanan kesme sayısını aşmayan pozitif sınır
EINVAL verir. Hatalı çağrıda iki değer de korunur. Çocuk iki tavanı devralır,
kendi kesme sayacı sıfırdan başlar. Başarılı ve başarısız `execve` aynı
süreçte tavanları ve geçen süreyi korur.

Özel kullanım, ELF ve yığın dahil kuruluş çerçeveleri, heap, özel mmap
sayfaları (PROT_NONE dahil) ve her açılan 512 yuvalık grup için bir tablo
ve bir kayıt sayfasıdır. En fazla 4190 + 4096 + 16 sayfa sayılır.
Yeni eşlemede yalnız boş yuvalar ek yük getirir. Ret durumunda açılan
tablolar geri alınır. Mevcut eşleme değişmez. Aşımda başlangıçta
`ELF REJECT 50 ENOMEM`, `mmap` ve `execve` için ENOMEM, `brk` için önceki
adres döner. Son eşleme kalkınca grup tabloları da iade edilir.
Kota kalıcı özel adres alanını sınırlar. Yeni görüntü kurulurken eski
görüntü, geçici disk okuma alanı ve aileye ortak dosya sistemi için ek
fiziksel bellek gerekir. Bunlara ayrı boyut ve ayırıcı denetimleri uygulanır.

Kesme başına yaklaşık 10 ms sayılır. Ertelenen birden fazla kesme, sayaç
farkıyla tek seferde işlenir. Bekleyen sürece başka PID'nin süresi yazılmaz.
Aile sınırından önce kendi sınırına ulaşan süreç normal temizleme yolunu
izler. Üst süreç `wait4` durum sözcüğünde 24 görür. Bu SIGXCPU kodudur,
sinyal işleyicisi çağrılmaz. Kök süreç için `APP FAULT 32 0` bildirilir.
Kalan çocuklar çalışabilir. 100. kesmede ortak durdurma önceliklidir.
[Konuk deneyi](../tests/progs/quota.c) ve [dış gözlem](../tests/quotas.py).

### Aile kaynak sınırları

`avis-run quota 800 90 pool 700 4 4 user 1000 1000 fs memory` örneğinde
aile 700 özel sayfayı ve kök dahil dört süreç yuvasını paylaşır. Her süreçte
0–2 konsol, 3 ise tek dosya veya soket yuvasıdır. [Açılış seçeneği](../src/application.goose)
`pool` isteğe bağlıdır. Varsa `quota` sonrasında ve `user` öncesindedir.
Üç ondalık alan sırasıyla 1–136958, 1–16 ve 3–32 aralığındadır. Üst sınırlar
varsayılandır. 136958 sayfa, 16 × 8302 sayfa ile geçici yeni görüntünün
en fazla 4126 sayfasının toplamıdır. Ayrılmış bellek sözü verilmez.
Geçersiz seçenek `0xe605` ile durur. Süreçler bu tavanları değiştiremez.

[Sayfa hesabı](../src/process.goose) çalışanın anlık kullanımını ve diğer
çalışabilir veya bekleyen süreçlerin kaydını kullanır. `fork` tam kopyaya,
`execve` eski ve yeni görüntüye birlikte yer arar. Tablo sayfaları da
sayılır. `fork` için yer yoksa EAGAIN, `execve` ve `mmap` için ENOMEM,
`brk` için eski adres döner. Çıkan çocuğun sayfaları hemen geri verilir,
beklenen çıkış kaydı alınana dek PID yuvası doludur. Paylaşılan çekirdek
alanları ve disk tamponları ayrı sınırlara tabidir.

[AVFS](../src/files.goose), [disk ve geçici alan](../src/disk.goose) ile
[yerel soketler](../src/localnet.goose) aynı tanıtıcı sınırına uyar.
Dolu masada yeni açma EMFILE ile sonuçlanır. Dosya oluşturma ve kısaltma
bu denetimden sonra yapılır. `prlimit64` düşürülmüş tanıtıcı tavanını
iki alanda da bildirir. Eski dosya sistemi olmayan varsayılan profil
NOFILE değerini 3 olarak bildirmeyi sürdürür.

### Yeni x86-64 girişleri

[Assembly](../arch/x86_64/application.S) ve [C köprüsü](../arch/x86_64/entry.c)
Goose'a fiziksel sayfa listesini ve süreç deposunu sınırlarıyla sunar.
C'nin işi derleyicinin kullandığı dilim ABI'sini taşımaktır.
`app_trap` dönüş çerçevesini korur, kullanıcı FP'sini saklar ve ana köke geçer.
`avis_app_event` çağrısında RDI/RSI çerçeve ve 22, RDX/RCX 2 MiB başlangıç
ve 344 MiB uzunluk, R8 geçen kesme sayısıdır. Son iki dilim tam olarak
yığına gider. Sırayla page_state/page_count ve proc_store/848384 aktarılır.
Çağrıdan önce RSP 16'nın katıdır. EAX sıfırsa seçilen kullanıcıya dönülür.
EAX 2, güvenli dönüş noktasında gönüllü devir ister. Ertelenen kesmede
veya bu istekte `avis_deadline` geçen kesme sayısını RDI, çerçeveyi
RSI/RDX, pencereyi RCX/R8 ve devir isteğini R9 ile alır. Son iki dilim
yukarıdaki sırayla yığındadır.

Aşağıdaki yapraklar SysV AMD64'e göre RBX, RBP, R12–R15 ve RSP'yi
korur. Girişte RSP mod 16 değeri 8'dir. Yön bayrağı temizdir.

| İşlev | Girdi | Dönüş ve yan etki |
| --- | --- | --- |
| proc_copy | RDI hedef, RSI kaynak | Sonuç yok, 4096 baytı kopyalar |
| proc_save | RDI hedef | Sonuç yok, saklı FP alanından 512 bayt kopyalar |
| proc_select | RDI kaynak, RSI kök | Sonuç yok, kullanıcı FP alanı ve dönüş kökü değişir |
| proc_exec | RDI kök | Sonuç yok, başlangıç FP alanı ve dönüş kökü seçilir |
| `ata_identify` | RDI 512 baytlık çekirdek tamponu | RAX sektör sayısı veya −5, yalnız LBA ve 512 baytlık mantıksal sektör |
| [ata_io](../arch/x86_64/ata.S) | RDI çekirdek tamponu, RSI 0 oku veya 1 yaz, RDX başlangıç, RCX 1–255 sektör | RAX 0 veya −5, hariç son en çok IDENTIFY kapasitesi |
| [ps2_next](../arch/x86_64/serial.S) | Yok | RAX −1 süre doldu, 0 geçersiz, diğer değer tarama kodu |

## AD01 ve IDE

`avis-run disk` ilk önyüklemede, `avis-run disk read` ikinci önyüklemede
kullanılır. [AD01](../src/disk.goose) tek bir sayfaya sığar. ATA PIO
birincil master için LBA 0–7 seçer. Aygıt kesmesi nIEN ile kapalıdır.
Hazır yanıt hemen işlenir. Aygıt meşgulse veya beklenen duruma henüz
gelmemişse [ATA sürücüsü](../arch/x86_64/ata.S) ilk başarısız okumada,
sonra 256 sorguda bir [PIT kanal 0](../arch/x86_64/interrupts.S) değerini
[iki baytı birlikte sabitleyerek](https://www.scs.stanford.edu/20wi-cs140/pintos/specs/8254.pdf#page=7)
okur. Sayacın dördüncü kez yeniden yüklendiği görülünce o bekleme EIO verir.
100 Hz ayarında örnek kaçırılmazsa bu yaklaşık 30–40 ms sürer. Kesme
teslimi gerekmez. Sayaç durduğunda da 8.388.608 sonuçsuz durum sorgusu
beklemeyi sonlandırır. 578 sektörden büyük birimlerde, IDENTIFY yanıtı
16 sektörlük aktarımın zaten etkin olduğunu gösteriyorsa ve istek tam
16 sektörün katıysa [ATA sürücüsü](../arch/x86_64/ata.S) her hazır
sinyalinde 8 KiB aktarır. Her 8 KiB grubu bir sorgu bütçesi alır.
Diğer isteklerde veri aktarımında bu bütçe en çok sekiz sektör
(4 KiB) arasında paylaşılır. Örneğin dokuz sektörün ilkinden sonra kalan
sekiz için bütçe yenilenir. Son veri durumunu beklerken son grubun kalan
bütçesi kullanılır. Sürücü seçimi ve FLUSH ayrı bütçe alır. Bu sınır tüm
isteğin süresi için garanti vermez. Meşgul biti temizken ERR
ve DF hataları doğrudan iletilir. Yazma sonrası FLUSH gönderilir.
Zaman aşımında komut tekrarlanmaz. EIO, hiçbir baytın yazılmadığını
garanti etmez.
Seçenek yalnız deneme imajında kullanılmalıdır. İmzaya bakarak gerçek
donanım ile deneme aygıtı ayırt edilemez.

| Alan | Küçük uçlu yerleşim |
| --- | --- |
| Sektör 0 | AD01, sürüm 1, sektör sayısı 8, kök 0 ve tahsis bitleri. 8/10/12 konumlarında 0755, uid ve gid |
| Sektör 1–7 | 0 tür, 1 ebeveyn, 2 ad uzunluğu, 4 boy, 6 kip, 8 uid, 10 gid, 12 kendi blok numarası, 13 bağlantı sayısı 1 |
| Kayıt içeriği | 16'dan başlayarak 48 bayt ad, 64'ten itibaren en çok 448 bayt veri. Klasörün verisi boş |

Girdi okunurken ve yazmadan önce kayıtlar doğrulanır. İşlemler aynı
çekirdek tamponunda sırayla yürür. Süreç kimliği açılışta seçilir.
Sahip, grup, diğer sırasıyla erişim sınıfı seçilir. Geçiş için x,
değişiklik için üst dizinde wx gerekir. Başlangıç umask değeri 0022'dir.
Sembolik bağlantı izleme 40 adımda durur. İsim değişikliğinde hedefin
yerine geçme kapalı dosyalarla sınırlıdır. Günlük yoktur. Aygıt arızasında
veya kesinti sonrasında sekiz sektörün birlikte yazılma garantisi yoktur.

[Dosya izinleri](../src/disk.goose) 21 access ve 269 faccessat çağrılarına
aynı yol çözümünü uygular. Sıfır varlığı sorgular. Okuma 4, yazma 2 ve
çalıştırma veya dizin geçişi 1 ile gösterilir. İstenen her bit seçilen
sınıfta bulunmalıdır. Bu sorgu hak vermez. Açılış ve yürütme sırasında
tekrar izin aranır. 90 chmod ve 268 fchmodat ile yalnız sahip kip
değiştirebilir. İzin aralığı 0000–0777'dir. Fazla bitler EINVAL, sabit kök
ve yabancı sahip EPERM verir. AVFS ve paket imajı EROFS döndürür.
Bağlantı izlenirse kip denetimi hedefte yapılır. Değişiklik yeni açılışlara
uygulanır. Eski tanıtıcılar aldıkları haklarla ve `fd_limit` sınırlarıyla
çalışmayı sürdürür. Ek erişim listeleri ve özel kip bitleri desteklenmez.

Diğer dosya çağrıları 0 read, 1 write, 3 close, 5 fstat, 8 lseek, 74 fsync,
75 fdatasync, 77 ftruncate, 95 umask, 102/104/107/108 kimlik, 257 openat,
258 mkdirat, 263 unlinkat, 264 renameat, 266 symlinkat ve 267 readlinkat
olarak yönlendirilir. Bunların tamamı için genel Linux davranışı doğrulanmadı.
Desteklenmeyen bayraklar ve dosya türleri için kod yolları sınırlıdır.

## Güvenilmeyen ortamı veri olarak okuma

`avis-run media disk` ve `avis-run media fs data` ile güvenilen önyükleyici
[veri okuma profilini](../src/application.goose) seçer. `media` varsa `quota`,
`pool` ve `user` seçeneklerinden sonra gelir. Yalnız ayrı verilen statik programlar
başlatılır. Dinamik yorumlayıcı, ağ ve geçici paket kipiyle birleştirilemez.
[Dosya erişimi](../src/disk.goose) olağan izinlerin üzerine salt okuma kuralı
ekler. Klasör geçişine izin verilebilir. Yazma, oluşturma, yeniden adlandırma,
silme ve kip değiştirme engellenir. Diskte yazan kip değişmez. `access`
geçerli erişimi sınar. `execve`, çalıştırılabilir yeni [eşleme](../src/vma.goose)
ve sonradan çalıştırma izni verme reddedilir. Bu son kural bellek içine
kopyalanan veriler için anonim eşlemelere de uygulanır.

[Disk boyutu](../tests/media.py) biçimi seçer. AD01 yalnız 8 sektör,
AD02 tam 578 sektör, AD03 en çok 65.602 sektör olabilir. Üst sınır her
kopyada 33 üstveri sektörü ve 16 MiB veriye karşılık gelir. AD01 bir kez
doğrulanıp bellekte tutulur. AD02 ve AD03'te 33 bit dışındaki tahsis bitleri
sıfır olmalıdır. İki kopya da bozuksa erişim EIO döndürür. Eski `disk`,
`disk read` ve `fs` komutları aynı davranışı sürdürür. `disk read`
sadece uygulamaya bir argüman iletir.

## AD02 ve sürüm seçimi

[Sınama imajı](../tests/wide.py) 578 sektör içerir. Her 289 sektörlük
kopyanın ilk sektörü kök, tahsis haritası, 24. baytta 64 bit sürüm ve
32. baytta CRC-32 içerir. Denetim toplamı kendi alanı hariç kopyanın
tamamını kapsar. 1–32. sektörlerde birer düğüm vardır. 64. bayttan sonra
sekiz adet 16 bitlik dolaylı blok numarası bulunur. Her liste yalnız kendi
sekiz sektörünü, doğru sırada gösterebilir. 33–288. sektörler 32 nesneye
4096'şar bayt sağlar.

[Yayınlama](../src/disk.goose) önce etkin olmayan kopyanın düğümlerini
ve içeriğini yazar. ATA her aktarımın ardından FLUSH uygular. Son olarak
yeni sürüm ve CRC içeren başlık yazılır. Açılışta her iki kopyanın CRC'si
ve yapısı sınanır. Geçerli olanların en yenisi kullanılır. Eşit sürümde
iki sağlam kopyanın 289 sektörünün tamamı aynı olmalıdır. Çelişkide,
okuma hatasında veya ikisi de geçersizse `EIO` döner. Yazma hatasında
önbellek geçersiz kılınır. Birden
fazla sistem çağrısı tek işlem sayılmaz. AD01 biçiminde bu koruma yoktur.

## AD03 ve değişken boylu dosyalar

[ATA IDENTIFY](../arch/x86_64/ata.S) birincil IDE diskin kapasitesini
okur. Desteklenen aygıt 8 ile `0x0fffffff` arasında 512 baytlık sektör
bildirir. LBA48 varsa bildirilen sektör sayıları eşleşmelidir. Aktarımın
başlangıcı ve hariç sonu aygıt sınırında ayrıca denetlenir. 8 sektörlük
AD01 ve 578 sektörlük AD02 yerleşimleri korunur. Daha büyük imajlar
[AD03](../src/extents.goose) kullanır. Otomatik biçimlendirme veya
önceki dosyaları dönüştürme yoktur.

Her sürümde `B = floor(sektör sayısı / 2)` sektör bulunur. Tek kalan son
sektör kullanılmaz. Başlangıçlar 0 ve B’dir. Küçük uçlu alanlar şöyledir.

| Sektör | İçerik |
| --- | --- |
| 0 | AD03, biçim 3, kök, tahsis bitleri. Bayt 24’te 64 bit sürüm, 32’de CRC-32, 40’ta 64 bit B |
| 1–32 | Nesne başına tür, ebeveyn, ad, izinler ve kimlik. Bayt 64’te 64 bit uzunluk, 72’de 64 bit göreli ilk sektör, 80’de CRC-32 |
| 33 ve sonrası | Her dosyanın verisi kayıt sırasıyla tek bitişik alanda. Son sektör sıfırla tamamlanır |

Başlık CRC’si kendi dört baytı hariç ilk 33 sektörü, veri CRC’leri dolgu
dahil her alanı kapsar. Okuyucu her başlangıcın sıradaki boş sektör
olduğunu ve boyun kalan baytlara sığdığını adres hesabından önce sınar.
Bir dosya, diğer nesnelerin yuvarlanmış sektörleri düşüldükten sonra
`(B − 33) × 512` baytlık havuzun tamamını kullanabilir. Ayrı dosya kotası
yoktur. Büyüme sığmazsa `ENOSPC` döner. Küçültme ve silme yer açar.
Sektörlerin eski kopyada kalması, güvenli silme garantisi vermez.

Her değişiklikte geçerli kopya olduğu gibi kalır. Çekirdek eski veriyi
64 KiB’lık parçalarla okuyup değişiklikleri uygulayarak öteki yarıya
yeniden dizer. Veriler ve düğümler yazılıp FLUSH tamamlandıktan sonra
sürüm ve CRC içeren tek başlık sektörü yazılıp FLUSH edilir. Hata
önbelleği geçersiz kılar. Açılışta iki başlıktaki sürüm yalnız deneme
sırasını belirler. Önce yüksek sürüm, eşitlikte ikinci yarı okunur.
Yeni sürüm başlık, sınır, içerik ve dizin denetimlerinden geçerse eski
sürümün verisi okunmaz. Sürümler eşitse üstveri ve dolgu dahil kullanılan
sektörler karşılaştırılır. Boş alanın farklı olması sorun yaratmaz.
Bir kopyanın bozukluğu doğrulanırsa sağlam olan kullanılır. Aynı sürümde
iki sağlam kopya farklıysa, ikisi de bozuksa veya aygıt okuma hatası
verirse çekirdek diske yazmadan `EIO` döndürür. Tek sistem çağrısı
kapsamında kurtarma vardır. Dolu alan arttıkça küçük bir güncellemenin
maliyeti de artar. CRC kimlik doğrulama sağlamaz.

Disk tamponu için mevcut süreç deposu yeniden kullanılır. Diskten
`execve` sadece seçilen dosyayı geçici, ayrıcalıklı RAM’e okur ve CRC’yi
yeniden sınar. İşlem sonunda sayfalar silinip iade edilir. ELF yükleyicinin
16 MiB kabul sınırı ve AppImage için geçici dosya başına 2 MiB
sınırı vardır. Bunlar normal AD03 veri dosyalarına uygulanmaz.

## Yerel soketler

[Yerel aktarım](../src/localnet.goose) yalnız AF_INET ve 127.0.0.1
içindir. 41 socket, 42 connect, 43 accept, 44 sendto, 45 recvfrom,
49 bind, 50 listen, 51 getsockname ile 0/1/3 alt kümesi kullanılır.
Sekiz uç için 576'şar bayt ayrılır. Her uç bir 512 baytlık tampon,
dinleyici bir bekleyen bağlantı tutar. Akışta alınmayan baytlar kalır.
Datagramda kalanlar atılır. Ailede EAGAIN durumunda iki baytlık SYSCALL
komutu kontrol edilip en çok 16 kez sıra diğer sürece bırakılır.
Kapatma ve aile bitişi tamponları bırakır.

### virtio-net ve IPv4

[PCI sürücüsü](../arch/x86_64/virtio.S) 00:05.0 konumunda 1af4:1000
ve eski tip I/O BAR kullanır. Konuk adresi `10.0.2.15`, MAC adresi
`52:54:00:12:34:56` olarak ayarlanır. ARP ile QEMU ağ geçidinin
(`10.0.2.2`) MAC adresi öğrenilir. IP başlığında soketin gerçek hedefi
kalır. TCP ve UDP ile farklı IPv4 adres ve portlarına çıkılabilir.
`127.0.0.1` konuk içindeki yerel iletişim için ayrılır.

`avis-run net PORT` önceki testlerin portunu örnek programa argüman
olarak verir. Bu kipte iki bağlantı sınırı ve fork, clone, execve için
−95 korunur. Normal disk ve AVFS konsolları bu tanı kipini kullanmaz.

İki 256 girişli bölünmüş kuyruğun her birinde tanımlayıcılar 0,
hazır listesi 4096, tüketim listesi 8192 konumundadır. On altı adet
2048 baytlık alma tamponu ve bir gönderme tamponu yalnız çekirdekte
eşlenir. Eşzamanlı tek gönderici ve kuyruk sırası için bellek bariyerleri
kullanılır. Aygıt kesmesi yerine yoklama yapılır. Kapanışta aygıt
sıfırlanır, PCI komut yazmacı geri yüklenir, halka ve veri silinir.

| SysV AMD64 yaprağı | Argüman | RAX ve yan etki |
| --- | --- | --- |
| nic_start | Yok | 0 veya −19, PCI ve kuyrukları ayarlar |
| nic_send | RDI veri, RSI 14–1514 | 0 veya negatif hata, kopyalar ve gönderir |
| nic_recv | RDI çekirdek tamponu | Boy, 0 veya −5, kopyalar ve yuvayı geri verir |
| nic_ticks | Yok | PIT sayacı |
| nic_stop | Yok | 0, aygıtı ve belleği temizler |

Girişte RSP mod 16 değeri 8'dir. RBX, RBP, R12–15 ve RSP korunur.
[Ağ kodu](../src/wire.goose) işlem belleğinde sekiz soket veya olay
tanıtıcısının ardından `17*STRIDE+8192` konumundan başlayarak üç adet
21.504 baytlık alan ayırır. Alanlar `DISK_AT` öncesinde biter. Her dış
bağlantının kendi uzak adresi, port çifti, sıra sayacı ve en çok on
çerçevelik kuyruğu vardır. Dolu kuyruk yeni geleni düşürür. Dördüncü
dış bağlantı EBUSY alır. Son bağlantı kapanınca kart durur.

ARP, IPv4, UDP ve TCP uzunlukları, adres ve portlar, protokol, sıra
ve sağlama toplamları denetlenir. IP seçenekleri ve parçaları düşer.
IPv4 UDP sıfır sağlama toplamını kabul eder. TCP aktif açılış, sıralı
veri, ACK, FIN ve RST destekler. Bir defada en çok 960 baytlık bir TCP
bölümü onay bekler. Yoklama sırasında SYN ve onaylanmamış veri 50 tik
aralıkla en çok üç kez yeniden gönderilir. UDP tek sokette tek dış
hedefe, datagram başına en çok 1472 bayt yollar. Genel TCP kapanış
durumları, dışarıdan dinleme, SACK, DHCP ve IPv6 desteklenmez.

[Soketler](../src/localnet.goose) için `O_NONBLOCK`, `SO_ERROR`,
`SO_TYPE`, `TCP_NODELAY`, tek vektörlü `recvmsg` ve engellemesiz
`eventfd2` alt kümeleri vardır. [poll ve select](../src/netwait.goose)
ağ olaylarını işleyerek ilerler. Etkileşimli klavye bekleme sunmaz.
Kalıcı disk konsolunda `readv` aynı okuma haklarıyla en çok 16
tampona veri aktarır. Bu çağrıyı musl dosya girdisi için kullanır.
[Konsol çalışırken](../src/netfiles.goose) `/dev/null`, `/dev/random`,
`/dev/urandom` ve `/etc/resolv.conf` sanal olarak açılır. Rastgele
baytlar RDRAND kaynağından gelir. musl, DNS isteklerini UDP ile
`10.0.2.3:53` adresine gönderir. Kalıcı disk kipinde CLOCK_REALTIME,
QEMU'nun 24 saatlik BCD saatinden UTC saniyesi okur (2000–2099).
[TLS ve kök sertifikalar](LOGIN.md#internet-ve-curl) kullanıcı programındadır.

## Dinamik yükleme

`avis-run fs` veya `avis-run dyn` ile ilk modül 4 MiB'ye kadar AVFS, sıradakiler en çok
16 MiB'lik programlardır. Dinamik yorumlayıcılı PIE için eski
256 sayfa ve yer değiştirme sınırları ayrıca geçerlidir. Yalnız konsolun
ana dinamik programında tamamı sıfır dolu, yazılabilir ve yürütülemeyen
en çok 256 ek sayfa ayrılabilir. Tek bir dosya baytı taşıyan sayfa bile
normal sınıra dahildir. Yorumlayıcı bu ek hakkı kullanamaz. Dinamik
konsol yığını 80 sayfadır. Süreç ve aile kotaları değişmez.
Modüller doğrulanmış ve birbiriyle çakışmayan
RAM'de 40 MiB altında kalır. Ana kökteki geçici modül alanı 288–306 MiB,
dosya alanı 306–310 MiB'dir. İkisi de salt okunur ve yürütülemez.
[Yükleyici](../src/loader.goose) ana PIE için [0x400000, 0x8400000),
ld.so için [0x10000000, 0x18000000) aralığında 4 KiB hizalı birer
taban kullanır. [prepare_image](../src/application.goose) hem ilk
yüklemede hem execve sırasında PT_INTERP yolunu ve izinleri kontrol eder. İç içe yorumlayıcı, bütçe aşımı
ve yazılabilir yürütülebilir bölüm reddedilir. Başlangıç RIP değeri
yorumlayıcıya gider. Bağlama işini kullanıcı kipindeki gerçek ld.so yapar.

Yığın argc, argv, boş çevre ve yardımcı vektörü taşır. AT_PHDR, PHNUM,
PHENT ve ENTRY ana programa aittir. AT_BASE yorumlayıcı tabanıdır.
PAGESZ, RANDOM, HWCAP, UID/EUID/GID/EGID, SECURE, CLKTCK, EXECFN,
FLAGS ve NULL da yazılır. AT_RANDOM iki app_seed örneği içerir.
`build/avis-aslr` için [bağlama adımı](../arch/x86_64/relocate.py) en
çok 1023 düzeltme adresi üretir. [32 bit giriş](../arch/x86_64/relocate.S)
çekirdeği 1 ile 64 sayfa yukarı taşır. Ayırma sonu 2 MiB'ı geçemez.
Yığın sonu 0x3ffff000 adresinden 0 ile 255 sayfa aşağıdadır. 16 MiB
mmap alanı 0x20000000 tabanından başlayarak 2 MiB aralıklı 128 adaydan
seçilir. ELF ve olası heap sayfalarıyla çakışan adaylar elenir.
[Çocuk süreç](../src/process.goose) iki konumu miras alır. Başarılı
execve ikisini yeniden seçer. Başarısız çağrı eski eşlemeleri korur.
Tanı imajında yığın ve statik programların mmap başlangıcı sabittir.
PIE için her iki imajda da kitaplık alanı yeniden seçilir.
[Dosya eşlemesi](../src/vma.goose) yürütme iznini yalnız özel, okunur
ET_DYN koduna verir. Program başlıkları, dosya sınırları, sanal sıralama,
4 KiB hizası, dinamik bölümün kapsanması ve RX sayfaları denetlenir.
PIE için anonim yürütme ve mprotect ile yeni yazma veya yürütme izni
edinme reddedilir. Geçersiz sabit eşleme önceki içeriği değiştirmez. Adres çeşitlendirmesinin gücü
ölçülmedi. Özel sayfalar ortak VMA kurallarına tabidir.
MAP_DENYWRITE biti yok sayılır. İlk salt okunur kitaplık eşlemesinde
sıfır ofsetle dosya boyundan en çok 16 sayfa fazla ayrılabilir. Ek
alan sıfırdır. Bu, genel dosya sonu sinyal davranışını sağlamaz.
262 newfstatat bu profilin yol aramalarını karşılar. 21 access için ortak izin denetimi kullanılır.
20 writev konsolda en çok 16 vektör ve toplam 65536 baytı göndermeden
önce denetler. PIE süreçleri de özel sayfalarını fork ile kopyalar. execve için önce tüm yeni görüntü doğrulanır.

## VGA ve PS/2

[Seri yazıcı](../arch/x86_64/serial.S) 0x3cc renk kipini bildirirse
0xb8000'deki 80×25 hücreyi de kullanır. Ekran dolunca 24 satır taşınır,
son satır boşaltılır. [Klavye](../src/keyboard.goose) IRQ1 yerine i8042
yoklaması yapar. Sorgu başına 20.000 adım, satır başına en çok 512 deneme
ve 80 baytlık sınır vardır. Girdi read(0) ile alınır. BIOS çevirili
set 1, küçük ASCII kümesi, silme ve Enter vardır. Genel düzen, değiştirici
tuşlar ve kesme tabanlı halka tamponu yoktur.

## El Torito açılışı

[ISO yazıcısı](../tests/iso.py) çekirdeğin Multiboot başlığını ve
yükleme sınırlarını denetler. Katalog 22. sektörü, [giriş kodu](../arch/x86_64/cdboot.S)
23. sektörü kullanır. BIOS yükleyicisi E820 kaydını toplar, INT 13h ile
24. sektörden itibaren en çok 192 × 2048 bayt okur. Korumalı kipte
çekirdeği 1 MiB'ye ve tek programı 2 MiB'ye taşır, BSS'yi temizler ve
Multiboot bilgileriyle girişe atlar. [Donanım sınırları](HARDWARE.md).

## Type 2 deneme profili

[Statik kullanıcı programı](../tests/appimage/avis-appimage.c) projedeki
[üreticinin](../tests/appimage/make_fixture.py) imajını veri olarak açar.
`avis-run tmp` ilk modülü salt okunur image adıyla sunar. RAM'de 1029 çerçeveyle
geçici dosya sistemi kurulur. IDE'ye dokunulmaz. Dış ELF'in girişine atlanmaz. AI 02
işareti ve 4096 sınırındaki SquashFS v4 incelenir. İlk küçük profilin
üstverisi sıkıştırılmamıştır. Gzip ailesinden zlib sabit Huffman
blokları ve Adler-32 kontrolü kullanıcı alanındadır. Girdi en çok 16 KiB,
kök dahil 6 kayıt, derinlik 2, dosya 448, toplam içerik 1024 bayttır.
İzin bitleri, tek bileşenli adlar ve aynı dizinde dosyaya giden göreli
bağlantılar denetlenir. Sabit bağlantı ve özel aygıt yoktur.

[Geniş profil](../tests/appimage/large.h) 2 MiB girdi, kök dahil
31 kayıt, dosya başına 2 MiB, toplam 4 MiB açılmış veri kabul eder.
RAM hacmi 33 üstveri sektöründen sonra içerikleri düğüm sırasıyla
saklar. Boyutlar düğümün 80. baytından başlayan 32 bit alandadır.
Yazma ve kesme öncesinde tek dosya ve toplam alan ayrı sınanır.
Bağlantı hedefleri de yer kaplar. Küçültülen alan temizlenir. Başlatıcı
çıkarılan dosyaları ters sırada silerek art arda veri taşımayı önler.
Düz dizin, sıkıştırılmamış zincirli üstveri, 4 KiB veri blokları ve
AppRun için tek fragment kullanılır. [DEFLATE](../tests/appimage/deflate.h)
tek son blokta sabit veya dinamik Huffman tablolarını kullanır.
[XZ](../tests/appimage/xz.h) tek blok, CRC-32, 4 KiB sözlük ve
tek sıfırlamalı LZMA2 parçasıyla sınırlıdır. Genel arşiv desteği yoktur.

Çalışma dizini konuk köküdür. `tmp/avis-appimage-<pid>-<sayaç>` için
en fazla sekiz ad denenir. Dizin 0700 olur. AppRun çocuğu APPDIR ile LANG=C
alır. Başlatıcıya boşlukla ayrılmış en çok 14 ek argüman ve toplam
127 bayt verilebilir. Tırnaklı veya boş argüman ayrıştırması yoktur.
Bekleme sonrası ters sırada silme yapılır. Kalan kayıtlar 125
çıkışıyla bildirilir. Modül sonunda RAM alanı sıfırlanır. Yükleyici
için genel sıkıştırma, FUSE, çoklu eşzamanlı açma ve bağımsız çökme
sonrası dizin taraması yoktur.
