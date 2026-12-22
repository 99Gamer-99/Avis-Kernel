# Uygulama durumu

## 23 Aralık 2026 · İki sanal işlemci ve Linux çağrıları

Varsayılan konsol iki sanal işlemci kullanır. [Eşzamanlılık testi](../tests/cpu_work.py)
iki işlemcide kullanıcı kodunun aynı anda ilerlediğini iki duraklatmada ölçer.
[Grup testi](../tests/multi_lane.py) 16 görev yuvasını doldurur ve tekrar kullanır.
[Linux ile karşılaştırma](../tests/thread_time.py) süreli bekleme, uyandırma,
eşleme koruması, fork, wait4, execve ve çalıştırılabilir dosya yolunu sınar.
[Başlangıç deneyi](../tests/progs/linux-startup.S) artık rseq kesmesini,
kullanıcı işleyicisini ve sinyalden dönüşü denetler.
[Yük testi](../tests/login_load.py) iki ve üç sanal makineyi
aynı ana makine işlemcisinde çalıştırır. Fiziksel çok işlemcili sistem denenmedi.

## 22 Aralık 2026 · Linux başlangıcı

[Üç hedef](TESTING.md#linux-başlangıç-çağrıları-ve-dağıtım-araçları) tek işlemcili
QEMU'da geçti. İki yüklemede SIGTERM bekletildi, engel kaldırılınca ebeveyn
çocuğun sinyalle sonlandığını gördü. Üç maske değişikliği yakalandı ve geri
alındığında test geçti. Altı GNU komutunun çıktısı ve çıkış kodu Linux ile
eşleşti. Bu ölçüm özel sinyal işleyicisini, iş parçacıklarını veya genel TCP
sunucusunu kapsamaz. O sürümde `rseq` kayıt isteği ENOSYS döndürüyordu.

## 22 Aralık 2026 · Tek işlemcide iki iş parçacığı

[Ayrı deneyde](../tests/thread_group.py) Linux ve Avis aynı programı sıfır
çıkış koduyla tamamladı. Avis, ikinci programla iki yüklemede toplam 64 kez
iş parçacığı açtı, bekleme ve uyandırmayı sınadı ve her çıkışta TID temizliğini
doğruladı. Bu sonuç çok çekirdekli zamanlamayı kapsamaz.

[glibc 2.44 programı](../tests/progs/linux-pthread.c) iki yüklemede de 32 kez
yardımcı iş parçacığını oluşturup sonlanmasını bekledi. Linux ve Avis'te aynı
`JOIN` çıktısı alındı.

## Giriş diskinde internet

`make console-login` yeni disklerde [curl ve DNS](LOGIN.md#internet-ve-curl) içerir.
[Ek ağ testleri](../tests/internet.py) için `make wired-test` ve `make internet-test`
kullanılır. Aşağıdaki önceki ölçümlerin `net-test` satırı yalnız tanı kipini kapsar.

## 21 Aralık 2026 · Sistem diski ve program uyumu

[Kalıcı oturum](CONSOLE.md#kalıcı-oturum) ve [çevrimdışı kurtarma](DISK_TOOLS.md#sistem-imajını-kurtarma)
16 MiB QEMU imajı içindir. İki yeni hedefle birlikte 32 hedef vardır.
[Komut karşılaştırması](../tests/tools_text.goose) 18 programın 21 kullanımını
sınar. Bu eski ölçümde uygulamalar tek işlemcide çalıştı. Fiziksel donanım, genel
Windows ve AppImage desteği ile [açık güvenlik maddeleri](SECURITY.md)
tamamlanmış sayılmaz.

## 20 Aralık 2026 · Metin konsolu

[Konsol deneyleri](CONSOLE.md) ayrı bir canlı ISO, AD03 oturumu, salt
okunur Linux araçları, sabit tabanlı bir PE32+ programı ve iki işlemciyle
açılış sayımını kapsar. Bu aşamada [30 hedef](TESTING.md) vardı.
Aşağıdaki eski ölçümler kendi tarihlerindeki imajlara aittir.

## 18 Aralık 2026 · Büyük programlar, disk araçları ve süreç kotaları

Aşağıdaki sonuçlar yerel x86-64 QEMU örneklerine aittir.
[make test](../Makefile) kapsamındaki 499 bozma deneyinin 432’sinde
bozuk örneğin reddi ve geri alma sonrası başarı (`1 -> 0`) denetlenir.
Önceki 460 deney korunur. Ek 39 deneyin 5’i yükleme izinlerini, 3’ü AD03
yüklemeyi ve sürüm seçimini, 3’ü geçici alanı, 13’ü disk araçlarını ve 15’i
süreç sınırlarını denetler. Dinamik RAM ve AD03 aşamasında 12 bellek,
17 AD03 ve 5 ATA deneyi eklenmişti. R2’de 31 deney
eklendi. R3’te iki geçersiz AD02 kopyasında ilk açmanın `EIO=5`
yerine `ENOENT=2` vermesi sınandı. R4’te sistem çağrısında ertelenen
sıra değişimi ve dönüşte ayrı ayrı `RAX` ve `RSP` bozmaları eklendi.
Kalan 67 eski deney bozuk örneği reddeder, geri alma sonrası aynı deneyi
tekrarlamaz. Bağımsız doğrulama bekleniyor.

| Paket ve hedef | Deney | Bozma | Kalan sınır |
| --- | --- | ---: | --- |
| 0 · İlk yedi hedef | 67 bozuk ELF, 39 + 31 + 182 bozma ve [5 izin deneyi](../tests/size_limits.py), [12 bellek deneyi](../tests/ram.py), FMASK 20 tekrar | 269 | Tek işlemcili test profili |
| 1 · `make read-test` | Aynı 13 senaryo hem özgün hem 1024 bayt yollarla. 32 tanıtıcı, 1025 bayt ve 33. tanıtıcı reddi, [AVFS sınırları](../tests/volumes.py) | 25 | 32 sayısına üç konsol tanıtıcısı dahil. Bileşen en çok 255 bayt |
| 2 · `make mmap-test` | 128 MiB ve 8 GiB RAM ile 16 MiB yazma, koruma, okuma ve iade. İki kez 1000 döngü, duruşta 0 canlı çerçeve | 16 | Özel eşleme ve sabit başlangıç adresi |
| 3 · `make process-test` | Avis çıktısı iki kez birebir PID 2, 3, 4. Kök 23 ile çıktıktan sonra PID 2 çalışır, PID 3'ü bekler ve 0 ile çıkar | 24 | 16 yuva, tek CPU, aileye ortak üst sınır |
| 4 · `make disk-test` | AD01 korunur. [AD02](../tests/wide.py) 32 nesne, 4096 bayt, diskten statik execve, iki geçersiz kopyada ilk açmada EIO, yarım imaj ve [2048 bayttan sonra durdurulan QEMU](../tests/powercut.py) ile geri dönüş ve [AD03](../tests/large.py) ile 1 MiB + 17 bayt, dolu disk, 856.664 baytlık ve 16 MiB ELF ile 512 KiB yazdıktan sonra kesinti | 55 | 32 nesne ve disk başına iki sürüm. Gerçek güç kesintisi denenmedi |
| 5 · `make net-test` | 100 soket, 50 yerel bağlantı, UDP, 2×1 MiB HTTP, ayrı deneyde aynı anda iki istek ve ters yanıt sırası | 25 | Tek virtio kartı, yalnız yerel test sunucusu. Üçüncü bağlantı EBUSY |
| 6 · `make dynamic-probe` | İki PIE, libc ve libm, 0/42, iki açılışta farklı tabanlarla eşit çıktı. Normal fs kipinde dinamik fork ve execve | 17 | Yalnız ana PIE ve yorumlayıcı adresleri değişir. Kriptografik güvence yok |
| 7 · `make iso`, `make hardware-test` | QEMU BIOS, seri AVIS, VGA, PS/2 ve El Torito CD. Ek q35 denemesi geçti. ATA kapasitesi ve aktarım sınırları | 16 | Gerçek donanım ve USB denenmedi |
| 8 · `make appimage-test` | 27 + 12 bozuk paket. Kendi 1 MiB üzeri zlib ve XZ paketlerimiz, 31 kayıt, üstveri zinciri, fragment, 856.664 baytlık AppRun, silme | 24 | Girdi 2 MiB, dosya 2 MiB, açılmış veri 4 MiB. Tek XZ bloğu, sınırlı DEFLATE, FUSE yok |
| 9 · `make disk-tools-test` | [AD01/AD02 aktarımı, durum ve 3 kesinti](../tests/disk_tools.py) | 13 | Çevrimdışı, kaynak korunur, ayrı hedef gerekir |
| 10 · `make quota-test` | [Özel sayfa ve işlemci süresi](../tests/quotas.py), ebeveyn, çocuk ve kardeş yalıtımı, kaynak iadesi | 15 | 1–8302 sayfa ve 1–100 kesme, ayrıca aile başına 100 kesme |

[Deneyler ve Linux izleri](TESTING.md) · [Uyumluluk](COMPATIBILITY.md) ·
[Mimari](ARCHITECTURE.md) · [Güvenlik](SECURITY.md) · [Donanım](HARDWARE.md)

### RAM hesabı ve dosya alanı

[Multiboot karşılaştırması](../tests/boot.py) modülsüz ölçümlerde ayrılmış
sayfaları ve donanım boşluklarını düşer. Son sütun boş toplamına dahil değildir.

| QEMU RAM | Serbest 4 KiB çerçeve | Durum dizisi ve tabloları, sayfa |
| --- | ---: | ---: |
| 128 MiB | 32.215 | 9 |
| 512 MiB | 130.495 | 33 |
| 1 GiB | 261.535 | 65 |
| 4 GiB | 1.047.711 | 321 |
| 8 GiB | 2.096.030 | 578 |
| 16 GiB, ek deney | 4.192.669 | 1.091 |

128 MiB ve 2 MiB modülle 31.811 çerçeve kaldı. 8 GiB’da yaklaşık
7,996 GiB serbest. 4 GiB ve üstü deneylerde `0x100000000` adresinden
başlayan çerçeveler gerçekten kullanılıp temizlendi. Fiziksel adres aralığı
CPUID genişliği ve 1 TiB ile sınırlı. Çerçeve durum dizisi ile tabloları
için bitişik kullanılabilir RAM gerekir. [Yerleşim hesabı](ARCHITECTURE.md)

`avis-kernel` 110.896 bayt. SHA-256
`1f0c0c5bc93ffa6173144353fd80121403e82de8245f051c225507a97911a9a7`.
`.multiboot` 32, `.text` 93.582, `.rodata` 3.633, `.data` 62 ve
`.bss` 496.912 bayt. Yüklenen alan sayfaya yuvarlanınca 147 sayfa
(588 KiB). Son adres hariç `0x192510`. İlk 2 MiB ayrılmış kalır.

AD03 diskin her yarısında 33 üstveri sektörü ayırır. Kalan 512 baytlık
sektörleri 32 nesne paylaşır. LBA28 için aygıt en çok `0x0fffffff` sektör
olabilir. Her yazma dolu veriyi diğer yarıya yeniden kopyalar. Fiziksel
güç kesintisi denenmedi. Statik ELF için 16 MiB dosya ve 4096 yük sayfası
sınırı kullanılır. Başarılı yükleme için yeterli fiziksel bellek ve yer
gerekir. AD01 ve AD02 kendiliğinden değişmez. [Disk komutları](DISK_TOOLS.md)
ve [süreç ayarları](ARCHITECTURE.md#süreç-kotaları) ayrı belgelenmiştir.
AppImage deneyi kendi Type 2 örneklerimizle sınırlıdır.

### R2 doğrulama kaydı (AD02 hata kodu deneyi eklenmeden önce)

İki ayrı geçici kopyada `make clean && make && make test` 0 döndü.
Her koşuda 15/15 hedef, 63/63 bozuk ELF reddi, 20/20 FMASK tekrarı
ve 422/422 bozma deneyi geçti. Önceki 391 deneyin adları ve ait oldukları
sınama grupları karşılaştırıldı. 31 yeni bozma var.

İki temiz derlemeden kalan 85 dosyanın tümünde `cmp` 0 döndü ve
SHA-256 özetleri eşleşti. Bunlar arasında 52 ELF, 14 nesne dosyası,
3 Type 2 paket, iki ham kod dosyası ve BIOS kalıbı var.

| Çıktı | Bayt | SHA-256 |
| --- | ---: | --- |
| `avis-kernel` | 97752 | `4d2d95f1cdc239f55577a0c03f14120049c260e9d71d9869d329dd0ee6ae2670` |
| `build/avis.iso` | 157696 | `3f27adc426560a100b1aa4345ed72569941ad8efd694bf17b17b1d9bd52b16f2` |

İlk iki deneme uzun soket yolunda durdu. Kesinti testinde göreli yola
geçildikten sonra temiz derlemeler baştan başlatıldı. Ek bir deneyde
ilk PS/2 tuşunun GDB duraklamasında kaybolduğu görüldü. İki koşuda da
donanım hedefi başlamadan önce sınayıcıya QEMU çalışma durumu denetimi
eklendi. Çekirdek ve program girdileri koşu boyunca sabit kaldı.
Son kaynak ve sınama betikleriyle yapılan iki ek derlemede de 72 ikili
çıktı aynıydı. Bu iki ek derleme tam test sayısına dahil edilmedi.

[ISO yazıcısı](../tests/iso.py) ek sistem paketi gerektirmez.

## Önceki sürüm · 16 Aralık 2026

Başlangıçta GCC 16.2.1, glibc 2.44, ld 2.47, Goose a8de9df (07e5b04d5a0e),
QEMU 11.1.4 ve GDB 18.1 kullanıldı. [QEMU seçenekleri](TESTING.md) içinde
`pc-i440fx-11.1,accel=tcg`, `-smp 1`, `-icount shift=5` yer alır. Yeni deneyler için diğer sanal saat hızları test rehberinde kayıtlıdır.
İlk çekirdek 40.208 bayt, SHA-256 `04ce998e99107487681f01356dcca17f540d7bbc3a0babe15482c1029470b47d`.

### İlk iki koşu

Dört ara koşu `process-test` sırasında durdu. İkinci exec-test
yüklemesi 4 MiB sınırını aştı ve 44 ile reddedildi. Yalnız bu başvuru programı `-s` ile bağlanınca iki
yükleme geçti.

16 Aralık 2026'da iki ayrı temiz kopyada `make clean && make && make test`
dönüş kodu 0 oldu. İki koşuda da 15/15 hedef, 63 bozuk ELF ve 391
bozma deneyi geçti. İlk 252 deneye 139 deney eklendi. FMASK 20/20.
Araç eksikliği nedeniyle ISO açılışı iki koşuda da atlandı.
Gerçek donanım denenmedi. Geçen testler tüm paketlerin eksiksiz olduğu
anlamına gelmez. Yazma izinleri, aygıt hataları, erken aile kapanışı,
seri aygıtsız açılış ve geçici alanın birebir karşılaştırması için
[ek ölçümler](TESTING.md) alındı.

Çalışma ağacı ve dört temiz derlemedeki 45 çalıştırılabilir dosya
bayt bayt aynıydı. O sürümde çekirdek 84.760 bayt, SHA-256
`fe38d0f1d405c97a31358ff294f8b6bb360dae2e1d4f4f8a39a69972eab97e41`.
Commit veya push yapılmadı.
