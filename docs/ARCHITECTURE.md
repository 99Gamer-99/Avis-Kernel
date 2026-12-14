# Avis x86-64 mimarisi

Aşama 1 tek işlemcide üç ayrı görev çifti kullanır. İki Goose görevi sırayı
gönüllü devreder. İki çekirdek döngüsünü zamanlayıcı keser. Son çift,
birbirinden ayrı adres alanlarında kullanıcı yetkisiyle (Ring 3) çalışır.
Her deney kendi A ve B adlarını kullanır.

## Dosyalar ve katmanlar

| Katman | Dosya | Dil | Sorumluluk |
| --- | --- | --- | --- |
| Açılış | `arch/x86_64/boot.S` | Assembly | Multiboot v1 girişi, GDT, ilk 2 MiB için bire bir eşleme, 64 bit moda geçiş, 8 KiB açılış yığını ve duruş |
| Seri port | `arch/x86_64/serial.S` | Assembly | COM1 kurulumu ve hazır olana kadar bekleyerek yazma |
| Bağlam | `arch/x86_64/context.S` | Assembly | İlk çerçeve, yığın ve yazmaç değişimi, görev adımına giriş |
| Kesme | `arch/x86_64/interrupts.S`, `preempt.S` | Assembly | IDT, PIC/PIT, ortak çerçeve, iki kesilebilir döngü ve `iretq` |
| Adres alanı | `arch/x86_64/spaces.S` | Assembly | Sayfa tabloları, TSS, CR3, sıfırlama ve yerleşik Ring 3 test kodu |
| Kesme kararı | `src/interrupts.goose`, `src/preempt.goose` | Goose | Olay denetimi, bekleyen istek, zaman dilimi ve sıradaki çerçeve |
| Fiziksel bellek | `src/pages.goose` | Goose | Multiboot kayıtlarını doğrulama, rezervasyon, ayırma ve iade |
| Görev ömrü | `src/spaces.goose` | Goose | Sayfa sahipliği, kullanıcı görevi seçimi, hata ve çıkış sonrası geri alma |
| Yerleşim | `arch/x86_64/kernel.ld` | GNU ld betiği | ELF yükleme bölgeleri, ilk eşleme sınırı ve BSS |
| Derleyici bağlantısı | `arch/x86_64/entry.c`, `avis_runtime.h` | C | Goose başlatma ve zorunlu çalışma zamanı işlevleri |
| Açılış denetimi | `src/boot.goose`, `src/format/elf.goose`, `src/format/pe.goose` | Goose | İmza, başlık tanıma, iki yığın ayırma ve ilk seçim |
| Bellek ve sıra | `src/memory.goose`, `src/scheduler.goose` | Goose | Hizalı alan ayırma, koruma değerleri ve sıradaki görevi seçme |
| Görevler | `kernel.goose`, `src/serial.goose` | Goose | A ve B örnekleri, sayaçlar, seri metin, `yield` ve son denetim |
| Derleme | `Makefile` | GNU Make | Goose çıktısını derleme, statik bağlama ve test hedefleri |
| Denetim | `tests.goose`, `arch/x86_64/abi_test.S`, `tests/*.py` | Goose, assembly, Python | Birim testleri, ayrı ABI ikilisi, ELF ve QEMU doğrulaması, bozma testleri |

Ring 3 test kapısı yalnızca yerleşik görevlerin durumunu bildirir.
Sistem çağrısı geçişi ileride assembly katmanına eklenecek. Süreçler,
dosyalar, yükleyiciler ve uyumluluk için ana dil Goose.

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

`entry.c` ayrıca ilk eşlemeyi ve sabit sayfa durum dizisini Goose dilimi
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
| `_start` | EAX imza, EBX fiziksel Multiboot bilgi adresi | Dönmez | Yok | Gelen yığına güvenmez, çağrıdan önce 16’ya hizalar | GDT, sayfalama, uzun mod, IF ve DF sıfır. EBX sıfırla genişletilip `boot_info` içine kaydedilir |
| `stop_boot` | EDI kod | Dönmez, EAX kodu taşır | Yok | Normal, yığına dokunmaz | Kesmeleri kapatır ve bekler. ABI testi kodu okur |
| `serial_init` | Yok | Yok | Kalıcı | Normal | COM1, 115200 8N1, kesmesiz FIFO. ABI testi böleni, biçimi, kesme ayarını ve IIR üzerinden FIFO durumunu okur |
| `serial_write` | DIL bayt | Yok | Kalıcı | Normal | COM1 hazır olunca bir bayt yazar. QEMU, `serial_write_str` içinden gelenler dahil her girişin RSP değerini denetler |
| `serial_write_str` | RDI adres, RSI negatif olmayan uzunluk | Yok | Kalıcı | Normal | Tam uzunluk kadar yazar. Sıfır uzunlukta bellek okumaz. ABI testi gömülü sıfırı da sınar |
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
| `irq_probe` | Yok | EAX 0 veya hata | Kalıcı | Normal | IF kapalı girer ve çıkar. IDT, PIC ve PIT kurulur, dönüşler ve maske sınanır |
| `timer_gate` | EDI 0 kapat, diğer değerler aç | Yok | Kalıcı ve IF | Normal | Ana PIC üzerindeki IRQ0 maskesini değiştirir |
| `.Lvec0…255`, `.Lcommon`, `irq_resume` | İşlemci çerçevesi, varsa hata kodu | Seçilen bağlamda `iretq` | Hedefin 15 genel yazmacı ve işlemci çerçevesi | Donanım 16’ya hizalar, ortak girişte toplam 176 bayt | DF temizlenir, IRQ0 sayılır ve PIC’e bildirilir. Beklenmeyen çekirdek hatası durdurur |
| `avis_irq` (Goose) | RDI çerçeve, RSI 22, RDX çerçeve adresi, RCX sayaç, R8 CR2 | RAX hedef adresi, 0 ölümcül hata | Kalıcı | Normal | Olayı işler ve hangi yığından dönüleceğini seçer |
| `preempt_probe` | Yok | EAX 0, hatada durur | Kalıcı | Normal | IF kapalı, bekleyen isteği tüketir, INT 48 ile geçişi başlatır |
| `hold_ticks` | Yok | RAX toplam kesme sayısı | Kalıcı | Normal | Etkin Goose çağrısında iki IRQ bekler ve IF kapalı döner |
| `seed_irq` | RDI yuva 0 veya 1 | RAX ilk çerçeve | Kalıcı | Normal | BSS’de sıfırla başlayan 8 KiB yığını, korumayı ve ilk dönüşü hazırlar |
| `record_frame` | RDI 0…5, RSI adres, RDX 22 | Yok | Kalıcı | Normal | Kesme kaydını `irq_history` içine kopyalar |
| `irq_thread` | R15 görev etiketi, R12 ve R13 sıfır | Çağrıya dönmez | Durumunu kesme yolu saklar | İlk RSP 16’ya hizalı | İki sayacı artırır, tutarsızlıkta veya sınırda durur |
| `vm_init` | Yok | EAX 0 veya `0xe401` | Kalıcı | Normal | NX, yazma koruması, 4 KiB eşlemeler, TSS ve INT 128 kapısı |
| `vm_pages` | RDI yuva, RSI sahipli 7 fiziksel adresin dizisi, RDX 0 kur veya 1 kaldır | EAX 0 veya `0xe402` | Kalıcı | Normal | Çekirdek CR3’ünde geçici eşleme, silme, tablo kurma veya inceleme kopyası |
| `vm_enter` | RDI yuva, RSI fiziksel kök | RAX dönüş çerçevesi | Kalıcı | Normal | TSS.RSP0 ve CR3 değişir |
| `vm_leave` | RDI yuva, RSI kök, RDX çerçeve | RAX özel sayaç veya −1 | Kalıcı | Normal | Kökü, yığını ve korumayı doğrular, çekirdek köküne döner |
| `user_dispatch` | Yok | Yok | Tüm genel yazmaçlar ve RSP | Normal | INT 49 ile açılış dönüşünü saklar, kullanıcı olayı sonrası geri döner |
| `user_code` | RDI yuva | Çağrıya dönmez | Yok | Özel RSP 16’ya hizalı | Veri ve yığın sıfırlarını sınar, INT 128 ile ara değer veya çıkış bildirir |

`vm_*` ve `user_dispatch` IF kapalı çalışır. `irq_thread` ve `user_code`
doğrudan `iretq` ile başlar. Bunlar ile donanım girişleri C işlevi değildir.

## Gönüllü geçiş nasıl çalışır?

1. `avis_boot` COM1’i açar. `prepare_boot` imza ve ELF denetiminden sonra
   16 KiB havuzdan iki ayrı 8 KiB yığın ayırır. A’nın en düşük sekiz baytına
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
gerekmiyor. `irq_probe` 256 kapılı IDT’yi yükler, INT3 ile dönüşü sınar,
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
   IRQ0 için sayacı artırıp PIC’e alındı bildirimi gönderir. IDT kurulduktan
   sonra Goose’a giren yollar `goose_active` bayrağını çağrı boyunca tutar.
   Etkin çağrıda IRQ0 yalnızca bekleme bitini de kurup aynı bağlama döner.
   Eşzamanlı bir çekirdek hatasında iç içe çağrı yapılmadan durulur.
3. Dört kesmeden sonra iki PIT yenilenmesi boyunca IF açık ve IRQ0 maskelidir.
   Sayaç 4’te kalır. Sonra `avis_busy` içindeki `hold_ticks` iki gerçek kesme
   alır. Sayaç 6 olur. Dış çağrı döndükten sonra `preempt_probe` tek bekleme
   bitini tüketir ve INT 48 ile açılış çerçevesini saklatır.
4. Goose iki ayrı korumalı yığın hazırlatır ve A’yı seçer. İki döngü gönüllü
   devir yapmaz. Her birinin R12 ve R13 sayaçları ilerler. Goose altı IRQ’da
   kesilen yığının adresini kaydeder, önceki ilerlemeyi denetler ve sırayla
   diğer yığını, en son açılış yığınını seçer. Assembly seçilen RSP’yi yükler,
   15 yazmacı alır, vektör ve hata kodunu atar. `iretq` aynı bağlamın RIP,
   RFLAGS ve yığınını geri yükler.

Derleme `-mgeneral-regs-only` kullanır. Kayan nokta ve SIMD durumu saklanmaz.
Kullanıcı uygulaması aşamasında bu durum ayrıca doğrulanmalıdır.

## Fiziksel çerçeveler

İlk 2 MiB geçici olarak bire bir eşlenir. `boot_info` ve başvurulan her
tablo okunmadan önce adres ve uzunluk `[0x500, 0x9fc00)` veya
`[bss_end, 0x200000)` içine sığmalıdır. Metinler en çok 4096 bayt taranır.
Harita bayrağı yoksa, alan eşlenmemişse, ek tablo türü desteklenmiyorsa,
kayıt kısaysa veya aralık taşıyorsa `INVALID MAP` ile durulur. Modül
içeriği okunmaz. Tanımlayıcıdan fiziksel sınırları alınır.

`src/pages.goose` yalnız tür 1 aralıklarına bütünüyle giren 4 KiB sayfaları
işaretler. İkinci geçişte diğer kayıtların tek bayt bile değdiği sayfaları
çıkarır. İlk 2 MiB ve modüllerin kapladığı tüm çerçeveler ayrılmış kalır.
Böylece yükleyici verileri, çekirdek, sabit yığınlar, ilk sayfa tabloları ve
`page_state` korunur. 512 MiB’ye kadar her sayfanın bir durum baytı vardır
(0 ayrılmış, 1 boş, 2 kullanımda). Daha yüksek adresler kullanılmaz.
`take_page` tükenince 0 verir. `give_page` hizasız, aralık dışı, ayrılmış
veya zaten boş adresleri reddeder, arama konumunu gerekirse geri taşır.
`src/memory.goose` küçük nesne ve yığınlar için 16 KiB sabit havuzdan
16 bayt hizalı alan verir. Bu açılışta havuzu ilk iki yığın doldurur.

## Kullanıcı görevleri ve hata sınırı

1. `vm_init` NX desteğini doğrular, EFER.NXE ve CR0.WP’yi açar. İlk büyük
   sayfa yerine yalnız çekirdeğin eriştiği 512 küçük sayfa kurar. Kod RX,
   salt okunur veri R/NX, yazılabilir bellek RW/NX olur. NX yürütmeyi yasaklar.
2. Goose görev başına dört tablo ve üç içerik çerçevesi alır. Açılış CR3’ünde
   `0x200000` konumundaki geçici RW/NX penceresiyle yedisi de sıfırlanır,
   okunup doğrulanır ve hazırlanır. Kullanıcıya dönmeden pencere kaldırılır,
   CR3 yeniden yüklenir. İki kökte de düşük çekirdek dalı ayrıcalıklıdır.
3. İki görevde de `0x40000000` kod (RX), `0x40001000` veri (RW/NX),
   `0x40002000` eşlenmemiş boşluk, `0x40003000` yığın (RW/NX) olur.
   INT 49 olayında Goose kendi seçtiği görev için CR3 ve TSS.RSP0 yükletir.
   `iretq` kullanıcı koduna CS `0x23` ve SS `0x1b` ile döner. Bu deneyde
   zamanlayıcı maskelidir. INT 128 dışındaki kapılar kullanıcı çağrısına kapalıdır.
4. A 42 ve B 1 yazar. INT 128’de her görev kendi 8 KiB çekirdek yığınına
   döner. Yeniden başladıklarında yığınlarındaki değerle özel veriyi karşılaştırırlar.
   A koduna yazmaya çalışır. Sayfa hatası 14, kod 7 ve CR2 `0x40000000`
   yalnız A’yı sonlandırır. Hatanın beklenmeyen bir türü de testi başarısız
   kılar. B kendi sayacını 2’ye yükseltir ve çıkışını bildirir.
5. `vm_leave` çekirdek köküne, ortak dönüş de açılış yığınına geçer.
   `avis_reap` biten görevin tablolarını test için kopyalatır, yedi sayfayı
   silip bir kez iade eder ve adreslerini temizler. Sabit çekirdek dönüş
   yığınları silinir ve yeniden kullanıma hazır kalır. Bunlar fiziksel
   ayırıcının serbest listesine girmez.
