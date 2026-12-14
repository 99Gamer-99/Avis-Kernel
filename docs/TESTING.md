# Avis Çekirdeği Test Rehberi

Proje kökünde `make clean && make && make test` çalıştırın. Son komut aşağıdaki
beş kontrolü birlikte yürütür. [Mimari belgesi](ARCHITECTURE.md) yığın yerleşimini
ve hangi çağrıda hangi yazmaçların korunacağını gösterir.

## Kısa özet

| Komut | Neyi doğrular | Geçme ölçütü |
| --- | --- | --- |
| `make` | Goose kaynağının C'ye çevrilip bağlanması | `avis-kernel` üretilir |
| `make check` | Goose birim testleri + ELF/Multiboot yerleşimi | Çıkış kodu `0` |
| `make boot-test` | 128 MiB, modülsüz çekirdek | Gönüllü ve zorunlu geçişler, sayfalar, Ring 3, seri günlük ve son işlemci durumu |
| `make abi-test` | Aynı assembly nesneleriyle ayrı test ikilisi | Yazmaçlar, yığın hizası ve COM1 sözleşmesi geçer |
| `make memory-test` | 512 MiB ve ayrıca 128 MiB + 2 MiB modül | Her iki açılış ve tüm çerçeve kayıtları doğrulanır |
| `make fault-test` | 35 geçici kopyada birer kasıtlı hata | Her kopyayı açılış denetimi beklenen nedenle reddeder |

İlk iki kontrol aynı `avis-kernel` dosyasını kullanır. `make check` dosyanın *yapısını* denetler,
`make boot-test` ise işlemcinin gerçekten 64 bit modda açılıp beklemeye geçtiğini
görür. Her derlemede ikisi birlikte çalıştırılmalıdır.

## Ortam ve süre sınırları

Sınanan araçlar QEMU 11.1.4, GDB 18.1, GCC 16.2.1, GNU ld 2.47, GNU Make 4.4.1,
Python 3.14.10 ve Goose `a8de9df` (çalışma zamanı `07e5b04d5a0e`).
`tests/boot.py` tüm ikililerde aynı makine ve işlemciyi kullanır.

`-machine pc-i440fx-11.1,accel=tcg -cpu qemu64 -smp 1 -nodefaults -display none -no-reboot`

`-kernel` ile Multiboot yüklenir. COM1 bir dosyaya yazılır. `-qmp stdio`
üzerinden işlemci ve fiziksel bellek okunur. Varsayılan `-m 128M` olur.
`--ram 512` RAM’i değiştirir. `--module` ayrı bir açılışta 2 MiB boyunda
`0x5a` dolgulu bir `-initrd` ekler. QEMU için 6 saniyelik açılış süresi,
3 saniyelik kapanış beklemesi ve betik başına toplam 10 saniyelik alarm
vardır. Bozma koşucusu her açılış betiğini ayrıca 12 saniyeyle sınırlar.

Asıl çekirdek `-S` ile duraklatılmış başlar. GDB testin geçici dizinindeki
özel Unix soketinden QEMU’ya bağlanır. TCP portu açılmaz. `objdump` o an
sınanan ikilideki komut adreslerini verir. GDB donanım kesme noktalarıyla
aynı açılışı gözler, `idle` girişinde ayrılır. QMP son duruşu okur.
GDB yoksa, 6 saniyede bitmezse veya beklenen gözlemler eksikse test başarısız
olur. Ayrı ABI ikilisi kesme deneyi içermediğinden GDB kullanmaz.

İki temiz derlemeyi karşılaştırmak için proje kökünde çalıştırın.

```sh
set -e
work=$(mktemp -d)
make clean && make && make test
cp avis-kernel "$work/ilk"
make clean && make && make test
cmp "$work/ilk" avis-kernel
wc -c "$work/ilk" avis-kernel
sha256sum "$work/ilk" avis-kernel
file avis-kernel
readelf -d avis-kernel
nm -u avis-kernel
```

`cmp` çıkışı 0 olmalı, dinamik bölüm ve tanımsız simge bulunmamalıdır.

## `make check` neyi korur

1. **Goose birim testleri** (`tests.goose`): 16 KiB havuzdan iki ayrı 8 KiB yığın
   ayrılması, bir bayt eksik havuzun reddi ve korumanın her baytına duyarlılık.
   Dört yuvalı sıra ayrıca 32 KiB test havuzuyla sınanır. Beşinci görev
   reddedilmeli ve 1.000 seçimde sıra korunmalıdır.
   `test_pages` kısmi çerçeveleri, rezervasyon önceliğini, tükenmeyi,
   iadeyi ve ilk eşlemenin iki sınırını da sınar.
2. **ELF yerleşimi** için `tests/check_elf.py`, x86-64 `ET_EXEC` türünde
   little-endian ELF64 ve tam iki yükleme bölgesi (RX ve RW) arar. Her iki
   bölgede `p_align` sıfır veya ikinin kuvveti olmalıdır. 1’den büyükse
   `p_vaddr` ve `p_offset` bu değere bölündüğünde aynı kalanı vermelidir.
   Bu denetimler çözülmemiş simgeleri arayan `nm` çağrısından önce yapılır.
3. **Başlık bütünlüğü**: `e_ehsize` tam 64 bayt olmalı. Sıfır ya da bozuk bir
   başlık boyutu, yükleyicinin dosyayı yanlış yorumlamasına yol açar.
4. **Bellek çakışması**: RX segmentinin *bellekte kapladığı* alan (`p_memsz`,
   yalnızca dosyadaki `p_filesz` değil) RW segmentine girmemeli. Bir baytlık
   çakışma bile sayfa izinlerini bozar.
5. **Multiboot v1 başlığı**: sihirli sayı, sağlama toplamı, `header == start + pos`,
   yükleme aralığının ELF ile aynı olması ve BSS sonunun 2 MiB altında kalması.
6. **Bölüm kapsamı** için test, `SHF_ALLOC` işaretli her bölümün tamamını
   `kernel.ld` ile belirlenen `PT_LOAD` bellek aralığında arar. Dosyadan
   yüklenen bölüm aynı bölgenin dosya aralığına da sığmalı ve iki başlangıca
   göre aynı konumda olmalıdır. `.bss` gibi `SHT_NOBITS` bölümleri yalnızca
   bellekteki sıfırlanan alana sığmalıdır. Bölüm tablosu olmadan test geçmez.

## `make boot-test` neyi korur

`tests/boot.py` QEMU’yu `-kernel` ile açar. Test yalnızca çekirdeğin kendi
`idle` noktasındaki duruşu kabul eder. Monitörün `info registers` çıktısında
aşağıdaki üç koşulla birlikte açılış yığınına dönüşü ve IF ile DF bayraklarının
sıfır olduğunu denetler.

- `CS64`: işlemci 64 bit kod segmentinde.
- `RAX=0000000041564953`: çekirdek `AVIS` imzasını döndürdü.
- `HLT=1`: işlemci beklemeye alındı, sonsuz döngüde değil.

COM1 günlüğünün ilk bölümü `AVIS`, ardından `A=1`, `B=1` sırasıyla beş tur ve
`FINAL A=5 B=5 CANARY OK` içermelidir. Eksik, fazladan veya tekrarlanan bir
satır hata verir. Test ayrıca QEMU monitöründen fiziksel belleği okuyarak iki
korumayı, görevlerin kayıtlı yığın adreslerini ve her iki son sayacı doğrular.

QEMU bulunamazsa `make QEMU=/tam/yol/qemu-system-x86_64 boot-test` kullanın.

### İkinci yarının kanıtları

| Denenen senaryo | Beklenen | Bu sürümde gözlenen |
| --- | --- | --- |
| 1. INT3 ve PIT, ardından iki yenilenme boyunca maske | 15 yazmaç, RSP, CF ve DF korunur, maske açıkken sayaç durur | `IRQ 1`…`IRQ 4` ve `IRET OK MASKED 0` |
| 2. Etkin Goose çağrısı, ardından iki kesilebilir döngü | İki kesme tek isteğe dönüşür. Her görev diğerinden sonra aynı yığında ilerler | `BUSY EXIT`, `DEFER 2 -> A`, `PREEMPT A1`…`PREEMPT B3`. Altı kayıt ve dört geri yükleme eşleşti |
| 3. Tükenmeye dek sayfa ayırma ve iade | Uygun sayfalar benzersiz, 4 KiB hizalı, geri alınabilir. İkinci iade reddedilir | 128 ve 512 MiB için 32.224 ve 130.528, modüllü 128 MiB için 31.899 çerçeve. `EXHAUST REUSE OK` |
| 4. Ring 3’te A’nın koduna yazması | A durur, B devam eder, çekirdek kontrolü geri alır | `USER A 42`, `USER B 1`, `PF A WRITE RX STOP`, `USER B 2 EXIT`, `RECLAIM 14 ISOLATION OK` ve `RAX=0x41564953` |

- Her iki PIT yenilenmesinde GDB ile `RFLAGS.IF=1`, sayaç 4, ana PIC
  maskesi `imr=ff` ve döngü sayacı sırasıyla 2 ve 1 olmalıdır.
  Böylece işlemcinin tüm kesmeleri kapattığı bir açılış reddedilir.
- Kesme günlüğünde 12 donanım kesmesi vardır. İlk dördü dönüş testi,
  ikisi etkin çağrı, altısı zorunlu geçiş içindir. `avis_irq` girişlerinde
  sayaç 4’ten 6’ya atlar. İki ertelenmiş kesme Goose’a girmez. QEMU’nun
  kesme öncesi 15 yazmacı, RIP, RSP ve bayrakları kayıtla eşleşmelidir.
  Bu TCG profilinde yığına itilen bayraklarda RF biti de kurulur.
  `irq_resume` noktasında geri gelen 15 yazmaç ve çerçeve adresi denetlenir.
  GDB, `iretq` komutunun hemen önünde gerçek RSP’den beş sözcük okur.
  İlk altı donanım kesmesinde RIP, CS, RFLAGS, RSP ve SS kesilen işlemcinin
  durumuyla, diğer görev araya girdikten sonraki dört dönüşte `irq_history`
  kaydıyla eşleşmelidir. Son iki çerçeve tekrar yüklenmediğinden bunların
  tamamı duruşta bellekten doğrulanır. Görev başına R12 artmalıdır.
- `avis_busy` sırasında iki dönüşte `irq_pending` ve `goose_active` 1 olur.
  INT 48’e girilmeden, diğer tüm dönüşlerde ve QMP’nin son bellek kaydında
  iki bayrak da 0 olmalıdır. Test 22 dönüşü yığın adresi ve kesme sayacıyla
  eşleştirir. Aynı komutta ilerlemeden yinelenen özdeş kayıt bir kez sayılır.
- Testçi `pmemsave` ile ilk 2 MiB’yi okur. Kullanılabilir çerçeveleri
  Multiboot kayıtlarından bağımsız hesaplar, çakışan rezervasyonları ve
  modül sayfalarını çıkarır. 131.072 durum baytının tamamı ve seri sayı
  eşleşmelidir. Modüllü toplam imgenin yerleşimine göre değişebilir.
- Kullanıcı modunda gerçek olay sırası INT 128, INT 128, sayfa hatası,
  INT 128 olmalıdır. Farklı CR3 kökleri ve dönüş yığınları, CR0.WP,
  EFER.NXE, hatanın komut adresi, hata kodu 7 ve CR2 `0x40000000` denetlenir.
  Ayrılan 14 sayfa ilk 14 uygun çerçeveyle eşleşmelidir. Test, kaldırma
  öncesinde kopyalanan tabloları ve kalan çekirdek eşlemelerini okur.
  Yalnız işlemcinin erişildi ve değişti bitleri göz ardı edilir. Son durumda
  geçici eşleme yoktur. Sabit dönüş yığınları ve iade edilmiş 14 fiziksel
  çerçeve bayt bayt sıfır olmalıdır.

## Çağrı sözleşmesi ve bozma testleri

`make boot-test` ve `make abi-test` işlemciyi QEMU/TCG ile izler. `nm` işlev
adreslerini, `objdump` her `call context_switch` sonrasındaki ilk komutun
adresini verir. `-d cpu,nochain,int` ve `-dfilter` ile bu adreslerdeki yazmaçlar
kaydedilir. Aynı komutta art arda gelen özdeş kayıtlar bir kez sayılır.
Beklenen çağrı veya dönüş sayısına ulaşmayan iz reddedilir.

- İzlenen her C ABI girişinde `RSP % 16 = 8` olmalıdır. COM1’e
  yazılan her bayt için bir `serial_write` girişi aranır. `serial_write_str`
  içinden gelen çağrılar da bu sayıya dahildir.
- Normal çekirdekte 11 geçişin ikisi görevleri başlatır. İlk çerçeveler
  `context_init` girdileriyle karşılaştırılır. Dokuz geri dönüşte, açılışa
  son dönüş dahil, altı yazmaç ve RSP o yığının önceki kaydıyla eşleşmelidir.
- `build/abi-test` aynı açılış, seri port ve bağlam nesnelerini kullanır.
  Açılış → A → B → açılış sırasını beş kez çalıştırır. İlk turda A ve B
  başlar. Açılışa beş, A ve B’ye dörder dönüşte assembly her yazmaç için
  bağlama ve tura özgü 64 bit değeri yeniden hesaplar ve RSP’yi denetler.
  `serial_init` dönüşünde `0x3fa` portundaki IIR okunur. FIFO açıksa
  `(IIR & 0xc0) == 0xc0` olmalıdır.
  Seri port testi sıfır uzunluğu ve metin içindeki sıfır baytını da sınar.
- İki ikilide de test, işlemci durduğunda `pmemsave` ile yığınları kaydeder.
  Her görevin son kayıt adresini `context_init` girişindeki RCX’ten bulur.
  Kayıtlı RSP son geçişin giriş RSP’sinden 48 bayt aşağıda olmalıdır.
  Bu adresten başlayarak R15, R14, R13, R12, RBP ve RBX değerleri aynı
  geçişin işlemci kaydıyla karşılaştırılır. Ardındaki dönüş adresi de o
  yığının önceki dönüşüyle eşleşmelidir.

`make fault-test` her deneme için geçici bir kaynak kopyası oluşturur.
`tests/boot.py` her seferinde `1` ile çıkmalı ve beklenen tanı görünmelidir.
Derleme hatası veya zaman aşımı bozma testini geçirmez.

| Değişiklik | Aranan kanıt |
| --- | --- |
| A korumasının ilk baytı sıfır | `CANARY FAIL A` ve bellekte A koruması farklı |
| B korumasının son baytı sıfır | `CANARY FAIL B` ve bellekte B koruması farklı |
| Her turda aynı sayı yazılıyor | Son satır doğru olsa bile `Unexpected COM1 sequence` |
| `resume` yanlış sayaçla yanıt veriyor | `A=1`, `B=1` sonrasında görev devam etmeyi reddeder, `RAX=0x7` |
| Askıdaki görevin sonucu erken okunuyor | `A=1` sonrasında `RAX=0xbad7` |
| Dönüşte RBP’nin üst 32 biti siliniyor | ABI denemesinde `RAX=0xbad5` |
| Yalnız A’ya veya yalnız B’ye geçişte RBP’ye 42 yazılıyor | İlgili görevin girişinde `RBP=0x2a` |
| Yalnız açılış yığınına son dönüşte RBP’nin bir biti değişiyor | `Switch 11: RBP=` ile kayıt farkı |
| A, B ve açılışın son geri yüklemelerinde R15’in üst yarısı ayrı ayrı siliniyor | ABI ikilisinde 13, 14 ve 15. geçişlerde `RAX=0xbad5` |
| `serial_write_str` çağrıdan önce RSP’yi 8 bayt kaydırıp sonra düzeltiyor | `serial_write` girişinde `RSP%16=0, expected 8` |
| COM1 FIFO denetim değeri 7 yerine 0 | ABI ikilisinde `RAX=0xbad8` |
| A ve B’nin son çerçevesine ayrı denemelerde `+32` konumunda 42 yazılıyor | Başarı imzası korunsa bile ilgili görevde `final frame: RBP=0x2a` |
| `iretq` öncesi CF siliniyor | `RAX=0xe102` |
| PIC maskesini sınarken `sti` yerine `cli` çalışıyor | İki yenilenmede de IF 0, test `PIC mask` tanısıyla durur |
| Kayıt kopyalandıktan sonra gerçek yığında RIP veya RFLAGS değişiyor | İki ayrı kopyada `iretq RIP` ve `iretq RFLAGS` farkı |
| İstek hiç temizlenmiyor, geç temizleniyor veya sonradan yeniden kuruluyor | Üç ayrı kopyada INT 48 ve son bellek denetimleri ilgili farkı gösterir |
| `context_switch` R12’ye 42 yüklüyor | `task A dispatch 1: R12=0x2a` |
| Bekleme isteği kayboluyor | `BUSY EXIT` ardından `RAX=0xe203` |
| Etkin Goose çağrısı içinde INT3 | İç içe çağrıya girmeden `RAX=0xe103` |
| Harita bayrağı yok, adres eşlemenin dışına taşıyor veya kayıt kısa | Üç ayrı kopyada `INVALID MAP` ve `RAX=0xe301` |
| Çekirdeğin 256 numaralı çerçevesi boş sayılıyor | `INVALID PAGE` ve `RAX=0xe302` |
| Kullanıcı kodu RWX veya başlangıç verisi kirli | İki ayrı kopyada `USER STATE FAIL` ve `RAX=0xe407` |
| Çekirdek dalında kullanıcı biti açılıyor veya verinin ya da yığının NX biti siliniyor | Üç kopyada da başarı imzasına rağmen hatalı `Page entry` |

Temiz ikilileri yeniden denemek için `make boot-test abi-test` çalıştırın.

## ELF dosyasında bozma testi

`make check` içindeki `tests/test_check_elf.py` geçici kopyalarda 20 örnek
dener. Bunlar arasında yalnızca girişin ilk baytını içeren RX bölgesi,
birer bayt eksik `.rodata`, `.data` ve `.bss` aralıkları ile RX ve RW için
ayrı ayrı 0, 1, 3 ve `0x200000` hizaları bulunur. 0 ve 1 geçerlidir.
3 geçersizdir. `0x200000` mevcut yükleme adresleriyle uyumsuzdur.
Aşağıdaki elle denemelerde `check_elf.py` bozuk ikilileri reddetmelidir.

```sh
# 1) e_ehsize alanını sıfırla
python3 - <<'EOF'
import struct
d = bytearray(open('avis-kernel','rb').read())
struct.pack_into('<H', d, 52, 0)
open('/tmp/mut_ehsize','wb').write(d)
EOF
python3 tests/check_elf.py /tmp/mut_ehsize   # "Expected a 64-byte ELF header"

# 2) RX belleğini RW'ye 1 bayt taşır
python3 - <<'EOF'
import struct
d = bytearray(open('avis-kernel','rb').read())
ph = struct.unpack_from('<Q', d, 32)[0]
rx, rw = struct.unpack_from('<Q', d, ph+16)[0], struct.unpack_from('<Q', d, ph+56+16)[0]
struct.pack_into('<Q', d, ph+40, rw - rx + 1)
open('/tmp/mut_overlap','wb').write(d)
EOF
python3 tests/check_elf.py /tmp/mut_overlap  # "Segments overlap in memory"
```

Eski betik bu iki dosyayı **geçiriyordu**; yeni betik ikisini de yakalıyor.

## Bilinen sınırlar

- Zorunlu geçiş iki çekirdek döngüsünde, yalıtım iki yerleşik kullanıcı
  görevinde ayrı ayrı sınanır. Linux uygulaması veya sistem çağrısı çalıştırılmaz.
- `make boot-test` QEMU/TCG üzerinde çalışır. Gerçek donanım, hız ve kaynak
  karşılaştırması bu testin kapsamı dışındadır.
- Üçüncü bir segment (örneğin salt-okunur veri) eklenirse `count == 2` kontrolü
  bilinçli olarak kırılır; testin ve bağlayıcı betiğinin birlikte güncellenmesi
  gerekir.
