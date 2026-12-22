# Avis güvenlik durumu

Avis x86-64 QEMU’da `hello-static` ve statik glibc ile bağlanan
`hello-libc` örneklerini çalıştırır. Aşama 3’e giriş yalnız bu ikinci örneği kapsar.
Windows hedefi seçili programlar, tüm Windows değil.
Kanıtlar [statik](../tests/libc.py), [PIE](../tests/dynamic.py) ve alttaki sınırlı test profillerine aittir.
[Tehdit modeli](THREAT_MODEL.md) öncelikleri, [yol haritası](ROADMAP.md) aşama kapılarını belirler.

| Madde # | Kısa Ad | Aşama | Durum | Kanıt Bağlantısı |
| --- | --- | --- | --- | --- |
| 1 | Tehdit modeli | 0-1 | uygulandı | [Varlıklar, saldırgan ve istisnalar](THREAT_MODEL.md) |
| 2 | Kullanıcı ve çekirdek modu ayrımı | 1 | uygulandı | [CPL3, CLI ve kapı yetkisi](../tests/boot.py) · [Testler](TESTING.md) |
| 3 | Süreç yalıtımı | 1 | uygulandı | [Ayrı kökler ve ortak veri bozması](../tests/security.py) · [Testler](TESTING.md) |
| 4 | En az yetki | 3 | yok | [Bekleyen aşama](ROADMAP.md) |
| 5 | Güvenli varsayılanlar | 1-3 | kısmen | [Kapılar, varsayılan izinler](../arch/x86_64/interrupts.S) · [Testler](TESTING.md) |
| 6 | Ayrıcalık geçişlerinde durum koruma | 1 | uygulandı | [15 yazmaç ve beş dönüş alanı](../tests/boot.py) · [Testler](TESTING.md) |
| 7 | Süreçler arası işlem sınırları | 3 | yok | [Bekleyen aşama](ROADMAP.md) |
| 8 | Sayfa izinleri | 1 | uygulandı | [Tablolar ve gerçek erişim hataları](../tests/boot.py) · [Testler](TESTING.md) |
| 9 | Yazma veya çalıştırma ilkesi | 1 | uygulandı | [RWX kod denemesi](../tests/test_boot.py) · [Testler](TESTING.md) |
| 10 | Çalıştırılamayan veri ve yığın | 1 | uygulandı | [Veri ve yığın NX bozması](../tests/test_boot.py) · [Testler](TESTING.md) |
| 11 | Çekirdek belleğinin korunması | 1 | uygulandı | [Çekirdek yazma denemeleri ve CR0.WP](../tests/security.py) · [Testler](TESTING.md) |
| 12 | Koruma sayfaları | 1 | uygulandı | [İki sınır ve acil yığın](../tests/security.py) · [Testler](TESTING.md) |
| 13 | Sistem genelinde adres rastgeleleştirme | 3-6 | uygulandı | `build/avis-aslr` için [çekirdek](../arch/x86_64/relocate.S), [taşıma tablosu](../arch/x86_64/relocate.py), [yığın ve mmap](../tests/progs/slides.c), [QEMU doğrulaması](../tests/slides.py), [PIE ve yorumlayıcı](../tests/dynamic.py). Tanı ve ISO imajlarında çekirdek tabanı sabittir. |
| 14 | Adres sızıntılarının önlenmesi | 1-2 | kısmen | [COM1 izin listesi](../tests/boot.py) · [Testler](TESTING.md) |
| 15 | Belleğin temizlenmesi | 1 | uygulandı | [Desen, iade ve sıfırlama](../arch/x86_64/spaces.S) · [Testler](TESTING.md) |
| 16 | Güvenli ayırma ve serbest bırakma | 1 | uygulandı | [Hatalı iade, tükenme, yeniden kullanım](../src/pages.goose) · [Testler](TESTING.md) |
| 17 | Taşma kontrolleri | 1-2 | kısmen | [Adres ve çarpım sınırları](../tests.goose) · [Testler](TESTING.md) |
| 18 | NX, SMEP ve SMAP | 1 ve 3 | uygulandı | [NX yürütme denemeleri](../tests/boot.py) · [Açılış](../arch/x86_64/boot.S) · [Kesme girişi](../arch/x86_64/interrupts.S) · [Sayaç](../arch/x86_64/spaces.S) · [SMEP ve SMAP](../tests/protection.py) · [Testler](TESTING.md) |
| 19 | Sistem çağrısı girdi doğrulama | 2 | kısmen | [Çağrı numarası ve argümanlar](../src/syscall.goose) · [QEMU](../tests/apps.py) · [Statik glibc](../tests/libc.py) · [Bozma](../tests/test_apps.py) |
| 20 | Kullanıcı belleğine güvenli erişim | 2 | kısmen | [Sayfa denetimi ve kopya](../src/syscall.goose) · [QEMU](../tests/apps.py) · [Statik glibc](../tests/libc.py) · [Bozma](../tests/test_apps.py) |
| 21 | İşlem sırasında yetki denetimi | 3 | uygulandı | [Haklar](../src/files.goose) · [Tanıtıcı deneyi](../tests/rights.py) · [Konuk](../tests/progs/rights.c) · [AD01](../tests/disk.py) · [AVFS](../tests/fileio.py) |
| 22 | Kimlik ve izin modeli | 3 | uygulandı | [Kimlik seçimi](../src/application.goose) · [Hesap deneyi](../tests/identity.py) · [Konuk](../tests/progs/identity.c) · [1000/1000 ve umask](../tests/disk.py) · [AVFS](../tests/fileio.py) |
| 23 | Kaynak sınırları | 2 | uygulandı | [PID](../tests/quotas.py) · [Tanıtıcı ve AD01](../tests/rights.py) · [Sayfa ve zaman bütçesi](../src/loader.goose) · [Aile](../tests/resources.py) · [Konuk](../tests/progs/resources.c) · [QEMU](../tests/apps.py) · [Statik glibc](../tests/libc.py) · [Bozma](../tests/test_apps.py) |
| 24 | Süreç kapanışında temizlik | 1-2 | kısmen | [Görev sonu ve ikinci iade](../src/spaces.goose) · [Testler](TESTING.md) |
| 25 | Güvenli eşzamanlılık | 3 | yok | [Bekleyen aşama](ROADMAP.md) |
| 26 | Hata yalıtımı | 1 | uygulandı | [Sekiz kullanıcı ihlali](../tests/boot.py) · [Testler](TESTING.md) |
| 27 | Saldırı yüzeyini azaltma | 2-3 | yok | [Bekleyen aşama](ROADMAP.md) |
| 28 | ELF doğrulama | 2 | kısmen | [ELF64 kuralları](../src/loader.goose) · [QEMU](../tests/apps.py) · [Statik glibc](../tests/libc.py) · [Bozma](../tests/test_apps.py) |
| 29 | PE ve .exe doğrulama | 5 | yok | [Bekleyen aşama](ROADMAP.md) |
| 30 | AppImage güvenliği | 4 | kısmen | [Dar Type 2 profili](../tests/appimage/avis-appimage.c) ve [paket deneyi](../tests/test_package.py). Tek bloklu XZ/LZMA2 ve zlib alt kümesi var. Genel SquashFS yok. |
| 31 | Yükleyiciyi kısıtlı yetkiyle çalıştırma | 3-5 | yok | [Bekleyen aşama](ROADMAP.md) |
| 32 | Dosya izinleri | 3 | uygulandı | [Kipler](../src/disk.goose) · [İzin matrisi](../tests/permissions.py) · [Konuk](../tests/progs/permissions.c) · [AD01](../tests/disk.py) · [AVFS](../tests/fileio.py) |
| 33 | Dosya yolu güvenliği | 3-4 | uygulandı | [Çözümleme](../src/files.goose) · [Dizin sınırı](../tests/paths.py) · [Konuk](../tests/progs/paths.c) · [AD01](../tests/disk.py) · [AVFS](../tests/fileio.py) |
| 34 | Güvenilmeyen dosya sistemleri | 3 | uygulandı | [Salt okunur bağlama](../src/disk.goose) · [Ortam deneyi](../tests/media.py) · [Konuk](../tests/progs/media.c) · [AD01](../tests/disk.py) · [AVFS](../tests/fileio.py) |
| 35 | Bellek eşlemeleri, dinamik kütüphaneler ve PIE adres rastgeleleştirmesi | 2-3 | uygulandı | [PIE](../tests/dynamic.py) · [Yükleme](../src/loader.goose) · [Özel eşlemeler](../src/vma.goose) · [Kitaplıklar](../tests/library.py) · [PIE konuğu](../tests/progs/dyn-map.c) |
| 36 | Sürücü yetkileri | 3 ve 6 | yok | [Bekleyen aşama](ROADMAP.md) |
| 37 | DMA ve IOMMU koruması | 6 | yok | [Bekleyen aşama](ROADMAP.md) |
| 38 | Kesme ve donanım girişi | 1 ve 3 | kısmen | [PIC, PIT, COM1 ve IDT](../tests/boot.py) · [Testler](TESTING.md) |
| 39 | Modül yükleme | 6 | yok | [Bekleyen aşama](ROADMAP.md) |
| 40 | Ağ yığını güvenliği | 3 | yok | [Bekleyen aşama](ROADMAP.md) |
| 41 | Ağ erişim kontrolü | 3 | yok | [Bekleyen aşama](ROADMAP.md) |
| 42 | İşlemci açıkları | 6 | kapsam dışı | [Kapsam sınırı](THREAT_MODEL.md) |
| 43 | Güvenli açılış | 6 | kapsam dışı | [Kapsam sınırı](THREAT_MODEL.md) |
| 44 | Güncelleme güvenliği | 6 | yok | [Bekleyen aşama](ROADMAP.md) |
| 45 | Rastgele sayı üretimi | 3-6 | uygulandı | [RDRAND](../arch/x86_64/boot.S) · [Kaynak arızaları](../tests/entropy.py) · [Kullanıcı testi](../tests/progs/entropy.S) · [Başlangıç ve sınırlar](../tests/libc.py) · Saat örneği kriptografik değildir ve kaldırıldı. |
| 46 | Gizli verilerin korunması | 2-3 | yok | [Bekleyen aşama](ROADMAP.md) |
| 47 | Günlük ve denetim | 3 | yok | [Bekleyen aşama](ROADMAP.md) |
| 48 | Hata anında güvenli davranış | 1 | uygulandı | [Çekirdek hataları ve sayaç](../tests/security.py) · [Testler](TESTING.md) |
| 49 | Güvenli derleme | 1 | uygulandı | [GCC seçenekleri, makine kodu ve yığın denemesi](../tests/security.py) · [Testler](TESTING.md) |
| 50 | Güvenlik testleri | Her aşama | kısmen | [Test zinciri](../Makefile) |
| 51 | Kod incelemesi ve açık yönetimi | Sürekli | kısmen | [ABI incelemesi ve gerileme testleri](TESTING.md) |

## Durumlar nasıl okunur?

**Uygulandı** ilgili satırda bağlantısı verilen profili kapsar. İki görev aynı
sanal adresi farklı fiziksel sayfalarda kullanır. Buradaki süreç yalıtımı,
bellek ve hata yalıtımıyla sınırlıdır. Yeni [süreç profili](../tests/processes.py) ayrı kökler ve 16 yuva kullanır. **Yok** satırlarının bağlantısı planı gösterir.
**Kapsam dışı** satırları bugünkü tehdit modelinin dışındadır.

### Konsol profiliyle sınırlı önlemler

4, 7, 27, 31 ve 41 için [işlem sınıfları](../src/terminal.goose) ve
[çocuk süreçte ret](../tests/progs/console-child.S) sınanır. Bunlar
tüm programlara zorunlu bir yetki politikası veya ağ adresi filtresi sağlamaz.
29 için [dar PE32+ doğrulaması](../src/windows.goose) dört yükleme reddini ve
[40 ek biçim denemesini](../tests/pe_format.goose) kapsar. Genel PE
yüklemesi desteklenmez. 44 için [çevrimdışı kurtarma](DISK_TOOLS.md#sistem-imajını-kurtarma)
bozuk veriyi eler. Güncelleme imzası ve sürüm geri alma koruması yoktur.
46 için geçici rastgelelik tamponları
silinir. 47 için yalnız son 16 ret uçucu bellekte tutulur.
[Doğrulama kapsamı](CONSOLE.md) dışındaki gereksinimler açıktır.

**45. Rastgelelik** için tek işlemcili QEMU'da `-cpu qemu64,+rdrand,+smep,+smap`
kullanıldı. [Üretim ve ret](../tests/entropy.py) deneyi ve `make test`
19 Aralık 2026'da geçti. Sekiz bozmada önce hata, geri almada başarı görüldü.
Kaynak yoksa açılış `0xe402` ile durur. Çalışırken üretim başarısızsa
`getrandom` tamponu değiştirmez, `execve` eski görüntüyü korur. İkisi de
EAGAIN döner. [Güven sınırı](THREAT_MODEL.md) işlemci ve sanallaştırıcıdır.

**21. İşlem sırasında yetki denetimi** için [açık dosya hakları](ARCHITECTURE.md)
ve [ret yolları](../tests/rights.py) 19 Aralık 2026'da `make rights-test` ve
`make test` ile geçti. Disk, AVFS ve RAM imajında sekiz hak işlem sırasında
denetlenir. Bu kısıt tek bir tanıtıcıya aittir. Bağımsız açılışlar,
mevcut eşlemeler ve soketler ayrı kurallara tabidir.

**22. Kimlik ve izin modeli** için [üç kullanıcı deneyi](../tests/identity.py)
ve `make test` 19 Aralık 2026'da geçti. Önyükleyicinin seçtiği UID ve GID
süreç geçişlerinde korunur. Sahip, grup ve diğer kullanıcıların farklı
erişimleri aynı disk imajında sınandı. Bu profil ek grup, yönetici hesabı
ve oturum açma hizmeti sağlamaz.

**32. Dosya izinleri** için [üç izin sınıfı](../tests/permissions.py) ve
`make test` 19 Aralık 2026'da geçti. 192 kip sorgusu, 72 açma ve 24
çalıştırma girişimi sınandı. Yalnız sahip kip değiştirebilir. AD01, AD02
ve AD03 yeniden açıldığında kipler ve içerikler korundu. Kök sabittir.
Özel kip bitleri, ek erişim listeleri ve sahip değiştirme desteklenmez.

**33. Dosya yolu güvenliği** için [dizin sınırı deneyleri](../tests/paths.py)
ve `make test` 19 Aralık 2026'da geçti. [Konuk program](../tests/progs/paths.c)
aynı adlı iç ve dış dosyaların içeriğini ayırır. `openat2` dizin sınırını
mutlak yol, üst dizin, sembolik bağlantı ve dosya oluşturmada uygular.
Sınır çağrıya özeldir. Normal `openat` süreç kökünü değiştirmez.

**34. Güvenilmeyen dosya sistemleri** için [ortam deneyi](../tests/media.py)
ve `make test` 19 Aralık 2026'da geçti. Önyükleyici [media kipini](ARCHITECTURE.md)
seçtiğinde AVFS ve AD01–03 yalnız veri kaynağı olarak bağlanır. 24 senaryo
ve 16 bozma sınandı. Diskler bayt bayt korundu. Açık dosyayı silme ve AD01
ile kesintiden kurtarma desteklenmez. İmajın kaynağı doğrulanmaz.

**18. NX, SMEP ve SMAP** için `make protection-test` ve `make test`
20 Aralık 2026'da geçti. Üç özellikten biri eksikse açılış durur.
[QEMU deneyleri](../tests/protection.py) ayrıcalıklı kodun kullanıcı
sayfalarını yürütme, okuma ve yazma girişimlerinde işlemcinin koruma
hatasını, izinli sayaç okumasını ve AC temizliğini sınar.

**35. Özel kitaplık eşlemeleri** için `make library-test` ve `make test`
20 Aralık 2026'da geçti. [İki PIE programı](../tests/dynamic.py) ve
[dinamik konuğun](../tests/library.py) her iki imajdaki deneyleri
gerçek kullanıcı kipi yorumlayıcısını, özel RX eşlemelerini ve izin
yükseltme reddini kapsar. Yerel kitaplıkların içeriğine güvenilir.
Bu kitaplık deneyinde imza doğrulaması, sinyal teslimi ve iş parçacığı sınanmaz.

**23. Kaynak sınırları** tek işlemcili QEMU profilinde geçerlidir.
Sırayla iki program çalıştırılabilir. Statik ELF başına 16 MiB, 4096 yük
sayfası, 16 yığın ve en çok 64 heap sayfası, toplam 4190 çerçeve ve 100 zamanlayıcı
kesmesi temel sınırdır. [Ek özel eşleme](../src/vma.goose) statik ve PIE süreçlerinde en çok
4096 sayfadır. Dinamik AVFS en çok 4 MiB olabilir. Süre sınırı bir çağrıyı yarıda kesmez.
Süreçler 32 tanıtıcı ve toplam 8 yerel soket kullanabilir.
[Süreç kotaları](ARCHITECTURE.md#süreç-kotaları) özel sayfaları ve PIT
süresini sınırlar. Sınırlar yalnız düşürülebilir. Boşluklar, yeniden eşleme
ve başarısız yüklemeler [ayrıca sınanır](../tests/quotas.py).
[Aile kotası](ARCHITECTURE.md#aile-kaynak-sınırları) bekleyen süreçlerin
kullanımını ve program değişimi sırasındaki iki görüntüyü birlikte sayar.
Paylaşılan çalışma alanı ve disk tamponları ayrı sınırlara tabidir.
[Aile deneyi](../tests/resources.py) 25 senaryoyu ve 14 bozmayı kapsar.
[Tanıtıcı testi](../tests/rights.py) ayrıca AD01'de gecikmiş yanıtı ve
zaman aşımını sınar. 20 Aralık 2026 tarihli R3 denemesinde gerçek yazma
ve zamanlayıcı deneyi geçti. Kısa sorgu sınırını sınayan `ata-short`
beklenen 91 yerine 0 döndürdüğü için `rights-test` başarısız oldu.
Sektör başına yenilenen sorgu bütçesi artık 4 KiB'a kadar ortak tutulur.
[Duran sayaç deneyi](../tests/ata-window.S) sınırı ayrı denetler.
Bu deney QEMU'daki yazma ve zaman aşımı testlerinin yerini almaz.
Kesintide geri alma ve adil paylaşım bu maddenin kapsamı dışındadır.

### İş parçacıkları ve ortak veriler

**24 ve 25.** [İki sanal işlemci](../arch/x86_64/duo.S) aynı sürecin
kullanıcı kodunu [eşzamanlı yürütür](../tests/cpu_work.py). Sistem çağrısı
işlenmeden önce ikinci işlemci kullanıcı adres alanından çıkar ve kaydettiği
bağlamı ilk işlemciye devreder. Görev tablosu, tanıtıcılar ve sayfa eşlemeleri
yalnız ilk işlemcide değişir. [Geri dönüş testi](../tests/parallel_guards.py)
işlemci, sinyal ve kesinti durumunu sınar. Ayrı çekirdeklerde eşzamanlı
sistem çağrısı çalıştırmak ve genel kilit güvenliği bu deneyin kapsamı
dışındadır. 25. madde açıktır.

- [Yerleşik görev kuyruğunda](../src/scheduler.goose) yalnız `try_pause(s)`
  başarılıysa kuyruk değiştirilebilir. Başarısız çağrı mevcut duraklatmayı
  devralmaz. Başarılı çağrıdan sonra her çıkış yolunda bir kez `resume_queue(s)`
  çağrılır. [Kuyruk deneyi](../tests.goose) iç içe duraklatmanın reddini,
  duraklatılmışken seçimin değişmediğini ve devam edince sıranın ilerlediğini
  sınar. Bu arayüz atomik kilit sağlamaz.
- Kullanıcı iş parçacıkları için [sistem çağrısı](../arch/x86_64/application.S)
  işlenirken [zamanlayıcı kesmesi](../arch/x86_64/interrupts.S) sayacı artırır
  ve bekleyen işi işaretler. Zamanlayıcı bu sırada yeniden Goose koduna girmez.
  `avis_app_event` döndükten sonra bekleyen sıra değişimi değerlendirilir.
  `make boot-test` ve [süreç deneyi](../tests/rotation.py) ertelemeyi sınar.
- [İş parçacığı deneyi](../tests/thread_group.py) ana iş parçacığına bir eş
  ekler. [Hatalı yığın, kimlik adresi ve yerel depolama](../tests/progs/thread-abi.S)
  reddedilir. Aynı yığını tekrar kullanma veya boş görev yuvası kalmaması
  `EAGAIN` döndürür. [Grup deneyi](../tests/multi_lane.py) 15 yardımcıyı,
  [bekleme deneyi](../tests/thread_time.py) zaman aşımını, uyandırmayı ve
  canlı grupla fork, wait4 ve execve çağrılarını sınar. Durum değişiklikleri
  [iki işlemcinin buluşmasından](../arch/x86_64/duo.S) sonra ilk işlemciye aittir. [glibc deneyi](../tests/progs/linux-pthread.c)
  32 kez oluşturma ve katılmayı, ortak veriyi ve ayrı yerel değerleri sınar.
- 22 Aralık 2026'da QEMU'da normal ve adresleri rastgele yerleşen çekirdeklerde
  `thread-abi` için 16, 128, 8192 ve 32768 MiB ile üç zamanlama ayarı
  (`-icount shift=1`, `shift=3` ve `shift=5`) denendi. Her birleşimde ikişer çalıştırma
  ve her çalıştırmada 32 çevrim tamamlandı. [Konuk denetimi](../tests/guest.py)
  çıkışta ayrılmış sayfa veya açık geçici eşleme bulmadı.
- Ek ölçümde `thread-group` için tek görev yuvasında `clone` reddedildi
  (`EAGAIN`), iki yuvada başarılı oldu. Bu iki durum, `thread-abi`,
  [maske devri](../tests/mask_fork.py) ve [başlangıç](../tests/linux_startup.py)
  tek işlemciyle hem normal hem ASLR imajında çalıştırıldı. Her deneyde ikinci program
  kapandıktan sonra QEMU üzerinden incelenen 20 alan sıfırdı. Bunlar arasında
  [iş parçacığı ve bekleme kayıtları](../src/process.goose), sinyal maskeleri,
  bekleyen sinyaller ve [çerçeve sayısı](../src/application.goose) vardı.
  Bu ölçüm tüm çekirdek belleğinin silindiğini göstermez.

### Kısmen uygulanan önlemlerin sınırları

- 5 ve 38. Kısıtlı kapılar, kapalı kesmeler ve sabit PIC/PIT ile COM1
  sınandı. [PS/2 ve VGA](../tests/hardware.py) yalnız QEMU'da sınandı.
- 14 ve 17. Seri çıktı, açılış bilgisi, sayfa aralıkları, boyut ve sayaç
  denetimleri var. Olağan çalıştırmada programın verisi COM1’e ham baytlar
  olarak gider. [Metin konsolunda](CONSOLE.md) yazdırılabilir ASCII ve
  satır sonu dışındaki her çıkış baytı soru işaretine çevrilir.
  Çekirdek hata mesajı olay ve neden kodu içerir. Ham adres ve yazmaçlar test makinesinde kalır.
- 19 ve 20. [Çağrı deneyleri](../tests/progs/libc-contract.S) yanlış adresi, tanıtıcıyı,
  izin genişletmeyi ve sayfa sınırını sınar. İki yönde de sayfa sahipliği ve
  izinler denetlenir. [AVFS](../tests/fileio.py), [VMA](../tests/vm.py),
  [AD01](../tests/disk.py) ve [yerel soketler](../tests/network.py)
  ayrı profillerdir. Çağrı sırasında başka bir süreç çalışmaz.
- 24. Yerleşik görevlerin yanı sıra [uygulama çerçeveleri](../src/application.goose)
  ve dönüş yığınları temizlenir. AVFS tanıtıcıları çıkışta silinir. [Aile temizliği](../tests/processes.py) kaydedilmiş bağlamları da siler.
- 28. Okunabilir ve çakışmayan x86-64 `ET_EXEC` ile sınırlı `ET_DYN` bölümleri.
  TLS şablonu ve RELRO aralığı doğrulanır. [execve](../tests/progs/clone-contract.S) başarısız olursa önceki bağlam korunur.
- 30. [Örnek arşivlerde](../tests/test_package.py) tür, boy, göreli yollar,
  kip ve silme kontrol edilir. Genel SquashFS ve üçüncü taraf dosyalar denenmedi.
- 40 ve 41 için genel ağ güvenliği kanıtı yok. [Sınama profili](../tests/network.py)
  yerel sunucuya iki bağlantı, başlık denetimi ve sınırlı kuyruk kullanır.
  [Giriş profili](LOGIN.md#internet-ve-curl) üç dış bağlantıya izin verir.
  TLS denetimi kullanıcı alanındaki curl programına aittir.
  [Sürücü](../arch/x86_64/virtio.S) kullanıcı sayfasını aygıta vermez.
  DMA için QEMU'ya güvenilir. IOMMU ve imzalı açılış yok.
- 50 ve 51. Aşama 1 için pozitif ve negatif testler var. Örneğin dönüş
  etiketinden sonra bozulan R15 artık gerçek `iretq` noktasında yakalanıyor.
  Her yeni değişiklikte bağımsız inceleme ve tekrar test gerekiyor.

## Uygulama sırası

1. P1. Mevcut [yalıtım ve hata deneylerini](TESTING.md) her derlemede çalıştır.
2. P2 ve P3. Statik uygulamaları `make app-test` ile sınamayı sürdür.
   Her yeni çağrıya hatalı girdi ve kaynak iadesi testi ekle. Çekirdek
   imgesini doğrulayan `make check` ayrı çalışır.
3. P4. Dosya ve ağ erişimiyle birlikte izinleri, kotaları ve girdileri sına.
   AppImage ve PE işlerini kendi aşamalarında, mümkünse kısıtlı kullanıcı
   alanında ayrıştır. Ayrıcalıklı kodun kapsamını büyütme.
4. P5. Donanım, imzalı açılış ve güncelleme, güvenilir rastgelelik ve
   denetim kayıtlarını hedef platformda sınamadan dağıtım güvencesi verme.

19, 20, 23 ve 28 için ek kanıtlar [AVFS](../tests/test_files.py),
[okuma](../tests/fileio.py) ve [eşlemeler](../tests/vm.py) ile sınırlıdır.
35 için ELF ve eşleme sınırları [mimaride](ARCHITECTURE.md) kayıtlıdır.
## Sınırların kapsamı

- **Adres yerleşimi.** [Taban seçimi](../src/application.goose) ana PIE ve
  yorumlayıcı için iki ayrı örnekten 15'er bit kullanır. Sayfa hizası 4 KiB.
  [İki açılış](../tests/dynamic.py) adres değişimini ve eşit çıktıyı ölçer.
  `build/avis-aslr` çekirdeği 64 konumdan birine taşır. Yeni programın
  yığını 256, mmap alanı en çok 128 konumdan birini kullanır. Sabit
  ET_EXEC kodu bağlı olduğu adreste kalır. Tanı imajı `avis-kernel` ve
  tanı ISO’sunda çekirdek, yığın ve statik programların mmap tabanları sabittir.
  PIE kitaplıklarının eşleme alanı iki imajda da değişir.
  Rastgelelik için [işlemciye ve sanallaştırıcıya güvenilir](THREAT_MODEL.md).
- **Fiziksel RAM.** [Ön doğrulama](../src/pages.goose) taşan kayıtları,
  tanımsız fiziksel adres bitlerini ve 1 TiB üstüne taşan kullanılabilir
  alanları reddeder. İlk 2 MiB, modüller, ayrılmış alanlar, çerçeve
  dizisi ve tabloları korunur. Durum dizisi çekirdeğe özel RW/NX
  eşlenir. [Sınamalar](../tests/ram.py) PCI boşluğunu ve 4 GiB üstünü
  de kapsar. Multiboot haritasını üreten yükleyiciye güvenilir.
- **AD03.** [Kurtarma deneyleri](../tests/large.py) üstveri ve
  dosya CRC’lerini, kapasite ve sürüm taşmasını, sektör çakışmasını ve
  yer kalmadığında eski verinin korunduğunu sınar. Yalnız tek çağrının
  yayını korunur. Başlık en son yazılır. Bu güvence sıralı FLUSH’a
  bağlıdır. CRC kötü niyetli değişikliği doğrulayamaz. Diskin önceki
  yarısı silinmiş veri içerebilir. Fiziksel elektrik kesintisi denenmedi.
  Diskten ELF yüklerken içerik tekrar denetlenir ve geçici sayfalar silinir.
- **AD02.** [İmaj deneyi](../tests/wide.py) sürüm, CRC-32 ve blok
  listesini denetler. CRC kasıtlı değişikliklere karşı kimlik doğrulamaz.
  Kalıcılık aygıtın FLUSH sıralamasına bağlıdır. İki kopya birden geçersizse
  okuma EIO döner. [QEMU kesintisi](../tests/powercut.py) tek bir yazma
  noktasını sınar. Fiziksel güç kaybı ölçülmedi.
- **Çevrimdışı dönüşüm.** [Araç](../tools/avis_disk.py) kaynağı salt okunur
  açar. Hedefi oluşturmadan önce iki sürümü de yeniden okur. Var olan hedef
  korunur. [Üç kesinti](../tests/disk_tools.py) dosya adı yayımlanırken
  eksik içeriğe erişilemediğini sınar. AD01 için yalnız yapı denetlenebilir.
  Güvenilir bir hedef dizini ve eşzamanlı yazılmayan imaj gerekir.
- **Paket.** Dış ELF veri kabul edilir. İçerik 2 MiB girdi, 31 kayıt,
  2 MiB dosya ve 4 MiB toplam açılmış veri sınırlarıyla işlenir.
  [Ad ve blok denetimleri](../tests/appimage/large.h), Adler-32 ve
  [XZ CRC-32](../tests/appimage/xz.h) imza doğrulaması sağlamaz.
  Çocuk aynı kullanıcı kimliğiyle çalışır. Yalnız kendi paketlerimiz sınandı.
