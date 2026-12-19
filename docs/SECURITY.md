# Avis güvenlik durumu

Avis tek işlemcili x86-64 QEMU’da `hello-static` ve statik glibc ile bağlanan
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
| 13 | Sistem genelinde adres rastgeleleştirme | 3-6 | yok | Çekirdek, yığın ve mmap tabanları sabit. Yalnız [ana PIE ile yorumlayıcıda kısmi ASLR](../tests/dynamic.py) var, bk. 35. |
| 14 | Adres sızıntılarının önlenmesi | 1-2 | kısmen | [COM1 izin listesi](../tests/boot.py) · [Testler](TESTING.md) |
| 15 | Belleğin temizlenmesi | 1 | uygulandı | [Desen, iade ve sıfırlama](../arch/x86_64/spaces.S) · [Testler](TESTING.md) |
| 16 | Güvenli ayırma ve serbest bırakma | 1 | uygulandı | [Hatalı iade, tükenme, yeniden kullanım](../src/pages.goose) · [Testler](TESTING.md) |
| 17 | Taşma kontrolleri | 1-2 | kısmen | [Adres ve çarpım sınırları](../tests.goose) · [Testler](TESTING.md) |
| 18 | NX, SMEP ve SMAP | 1 ve 3 | kısmen | [NX yürütme denemeleri](../tests/boot.py) · [Testler](TESTING.md) |
| 19 | Sistem çağrısı girdi doğrulama | 2 | kısmen | [Çağrı numarası ve argümanlar](../src/syscall.goose) · [QEMU](../tests/apps.py) · [Statik glibc](../tests/libc.py) · [Bozma](../tests/test_apps.py) |
| 20 | Kullanıcı belleğine güvenli erişim | 2 | kısmen | [Sayfa denetimi ve kopya](../src/syscall.goose) · [QEMU](../tests/apps.py) · [Statik glibc](../tests/libc.py) · [Bozma](../tests/test_apps.py) |
| 21 | İşlem sırasında yetki denetimi | 3 | kısmen | [AD01 tek kimlik](../tests/disk.py) · [AVFS](../tests/fileio.py) |
| 22 | Kimlik ve izin modeli | 3 | kısmen | [1000/1000 ve umask](../tests/disk.py) · [AVFS](../tests/fileio.py) |
| 23 | Kaynak sınırları | 2 | kısmen | [Sayfa ve zaman bütçesi](../src/loader.goose) · [QEMU](../tests/apps.py) · [Statik glibc](../tests/libc.py) · [Bozma](../tests/test_apps.py) |
| 24 | Süreç kapanışında temizlik | 1-2 | kısmen | [Görev sonu ve ikinci iade](../src/spaces.goose) · [Testler](TESTING.md) |
| 25 | Güvenli eşzamanlılık | 3 | yok | [Bekleyen aşama](ROADMAP.md) |
| 26 | Hata yalıtımı | 1 | uygulandı | [Sekiz kullanıcı ihlali](../tests/boot.py) · [Testler](TESTING.md) |
| 27 | Saldırı yüzeyini azaltma | 2-3 | yok | [Bekleyen aşama](ROADMAP.md) |
| 28 | ELF doğrulama | 2 | kısmen | [ELF64 kuralları](../src/loader.goose) · [QEMU](../tests/apps.py) · [Statik glibc](../tests/libc.py) · [Bozma](../tests/test_apps.py) |
| 29 | PE ve .exe doğrulama | 5 | yok | [Bekleyen aşama](ROADMAP.md) |
| 30 | AppImage güvenliği | 4 | kısmen | [Dar Type 2 profili](../tests/appimage/avis-appimage.c) ve [paket deneyi](../tests/test_package.py). Tek bloklu XZ/LZMA2 ve zlib alt kümesi var. Genel SquashFS yok. |
| 31 | Yükleyiciyi kısıtlı yetkiyle çalıştırma | 3-5 | yok | [Bekleyen aşama](ROADMAP.md) |
| 32 | Dosya izinleri | 3 | kısmen | [AD01 tek kimlik](../tests/disk.py) · [AVFS](../tests/fileio.py) |
| 33 | Dosya yolu güvenliği | 3-4 | kısmen | [AD01 tek kimlik](../tests/disk.py) · [AVFS](../tests/fileio.py) |
| 34 | Güvenilmeyen dosya sistemleri | 3 | kısmen | [AD01 tek kimlik](../tests/disk.py) · [AVFS](../tests/fileio.py) |
| 35 | Bellek eşlemeleri, dinamik kütüphaneler ve PIE adres rastgeleleştirmesi | 2-3 | kısmen | [PIE](../tests/dynamic.py) · [Yükleme](../src/loader.goose) · [Özel eşlemeler](../src/vma.goose) |
| 36 | Sürücü yetkileri | 3 ve 6 | yok | [Bekleyen aşama](ROADMAP.md) |
| 37 | DMA ve IOMMU koruması | 6 | yok | [Bekleyen aşama](ROADMAP.md) |
| 38 | Kesme ve donanım girişi | 1 ve 3 | kısmen | [PIC, PIT, COM1 ve IDT](../tests/boot.py) · [Testler](TESTING.md) |
| 39 | Modül yükleme | 6 | yok | [Bekleyen aşama](ROADMAP.md) |
| 40 | Ağ yığını güvenliği | 3 | yok | [Bekleyen aşama](ROADMAP.md) |
| 41 | Ağ erişim kontrolü | 3 | yok | [Bekleyen aşama](ROADMAP.md) |
| 42 | İşlemci açıkları | 6 | kapsam dışı | [Kapsam sınırı](THREAT_MODEL.md) |
| 43 | Güvenli açılış | 6 | kapsam dışı | [Kapsam sınırı](THREAT_MODEL.md) |
| 44 | Güncelleme güvenliği | 6 | yok | [Bekleyen aşama](ROADMAP.md) |
| 45 | Rastgele sayı üretimi | 3-6 | kısmen | [RDRAND veya saat örneği](../arch/x86_64/application.S) kriptografik değildir · [Başlangıç ve sınırlar](../tests/libc.py) |
| 46 | Gizli verilerin korunması | 2-3 | yok | [Bekleyen aşama](ROADMAP.md) |
| 47 | Günlük ve denetim | 3 | yok | [Bekleyen aşama](ROADMAP.md) |
| 48 | Hata anında güvenli davranış | 1 | uygulandı | [Çekirdek hataları ve sayaç](../tests/security.py) · [Testler](TESTING.md) |
| 49 | Güvenli derleme | 1 | uygulandı | [GCC seçenekleri, makine kodu ve yığın denemesi](../tests/security.py) · [Testler](TESTING.md) |
| 50 | Güvenlik testleri | Her aşama | kısmen | [Test zinciri](../Makefile) |
| 51 | Kod incelemesi ve açık yönetimi | Sürekli | kısmen | [ABI incelemesi ve gerileme testleri](TESTING.md) |

## Durumlar nasıl okunur?

**Uygulandı** yalnız Aşama 1'in yerleşik deneylerini kapsar. İki görev aynı
sanal adresi farklı fiziksel sayfalarda kullanır. Buradaki süreç yalıtımı,
bellek ve hata yalıtımıyla sınırlıdır. Yeni [süreç profili](../tests/processes.py) ayrı kökler, 16 yuva ve tek kimlikle sınırlıdır. **Yok** satırlarının bağlantısı planı gösterir.
**Kapsam dışı** satırları bugünkü tehdit modelinin dışındadır.

**Kısmen** satırlarının sınırları aşağıdadır.

- 5 ve 38. Kısıtlı kapılar, kapalı kesmeler ve sabit PIC/PIT ile COM1
  sınandı. [PS/2 ve VGA](../tests/hardware.py) yalnız QEMU'da sınandı.
- 14 ve 17. Seri çıktı, açılış bilgisi, sayfa aralıkları, boyut ve sayaç
  denetimleri var. Programın kendi verisi COM1’e ham baytlar olarak gider.
  Çekirdek hata mesajı olay ve neden kodu içerir. Ham adres ve yazmaçlar test makinesinde kalır.
- 18. NX kullanılıyor. SMEP ve SMAP henüz yok.
- 19 ve 20. [Çağrı deneyleri](../tests/progs/libc-contract.S) yanlış adresi, tanıtıcıyı,
  izin genişletmeyi ve sayfa sınırını sınar. İki yönde de sayfa sahipliği ve
  izinler denetlenir. [AVFS](../tests/fileio.py), [VMA](../tests/vm.py),
  [AD01](../tests/disk.py) ve [yerel soketler](../tests/network.py)
  ayrı profillerdir. Çağrı sırasında başka bir süreç çalışmaz.
- 23. İki sıralı çalıştırma, statik ELF başına 16 MiB, 4096 yük
  sayfası, 16 yığın ve en çok 64 heap sayfası, toplam 4190 çerçeve ve 100 zamanlayıcı
  kesmesi temel sınırdır. [Ek özel eşleme](../src/vma.goose) statik ve PIE süreçlerinde en çok
  4096 sayfadır. Dinamik AVFS en çok 4 MiB olabilir. Süre sınırı bir çağrıyı yarıda kesmez.
  Süreçler 32 tanıtıcı ve toplam 8 yerel soket kullanabilir.
  [Süreç kotaları](ARCHITECTURE.md#süreç-kotaları) özel sayfaları ve PIT
  süresini sınırlar. Sınırlar yalnız düşürülebilir. Boşluklar, yeniden eşleme
  ve başarısız yüklemeler [ayrıca sınanır](../tests/quotas.py).
  Çalışan görüntü ile yeni görüntünün geçici toplamı, aileye ortak
  çalışma alanı ve disk tamponları bu sayfa kotasına dahil değildir.
- 24. Yerleşik görevlerin yanı sıra [uygulama çerçeveleri](../src/application.goose)
  ve dönüş yığınları temizlenir. AVFS tanıtıcıları çıkışta silinir. [Aile temizliği](../tests/processes.py) kaydedilmiş bağlamları da siler.
- 28. Okunabilir ve çakışmayan x86-64 `ET_EXEC` ile sınırlı `ET_DYN` bölümleri.
  TLS şablonu ve RELRO aralığı doğrulanır. [execve](../tests/progs/clone-contract.S) başarısız olursa önceki bağlam korunur.
- 35. [İki PIE programı](../tests/dynamic.py) için gerçek yorumlayıcı ve özel eşlemeler
  doğrulandı. Kütüphaneler güvenilen yerel test dosyalarıdır.
  Sinyal teslimi ve iş parçacığı yok. Yükleyici kullanıcı kipinde çalışır.
- 30. [Örnek arşivlerde](../tests/test_package.py) tür, boy, göreli yollar,
  kip ve silme kontrol edilir. Genel SquashFS ve üçüncü taraf dosyalar denenmedi.
- 21, 22 ve 32–34. [AD01](../tests/disk.py) tek kimliğin 1000/1000 izinleri,
  kök ve kayıtlar ile sınırlıdır. Çoklu kullanıcı, açık dosyayı silme ve
  güç kesilmesinde tutarlılık desteklenmez.
- 40 ve 41 için genel ağ güvenliği kanıtı yok. [Sınama profili](../tests/network.py)
  yalnız yerel sunucuya iki bağlantı, başlık denetimi ve kısıtlı kuyruk sağlar.
  [Sürücü](../arch/x86_64/virtio.S) kullanıcı sayfasını aygıta vermez.
  DMA için QEMU'ya güvenilir. IOMMU ve imzalı açılış yok.
- 45. `AT_RANDOM` ve en çok 16 baytlık `getrandom` için önce RDRAND denenir.
  Özellik yoksa veya işlem başarısızsa TSC kullanılır. Bu yol kriptografik değildir. Güvenli üretici henüz yok.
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

- **ASLR kısmi.** [Taban seçimi](../src/application.goose) ana PIE ve
  yorumlayıcı için iki ayrı örnekten 15'er bit kullanır. Sayfa hizası 4 KiB.
  [İki açılış](../tests/dynamic.py) adres değişimini ve eşit çıktıyı ölçer.
  Yığın, sabit ELF ve mmap bölgesinin başlangıcı değişmez. TSC özellikle
  sanal saatte tekrarlanabilir. Entropi güvencesi ve kriptografik üreteç yoktur.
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
