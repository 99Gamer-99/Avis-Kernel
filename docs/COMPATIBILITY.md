# Avis uyumluluk defteri

Avis x86-64 QEMU’da `hello-static` ve statik glibc ile bağlanan
`hello-libc` örneklerini çalıştırır. Aşama 3’e giriş yalnız bu ikinci örneği kapsar.
Windows hedefi seçili programlar, tüm Windows değil.
Her sonuç belirtilen sürüm ve argümanlarla sınırlıdır.
Yerleşik Ring 3 görevleri, çekirdek görevleri ve ELF/PE başlık testleri
uygulama uyumluluğu kanıtı sayılmaz.

Her denenen uygulama ve sabit sürüm için bir satır ekleyin. Durum alanı
`çalışıyor`, `kısmen` veya `çalışmıyor` olabilir. Her çekirdek sürümünde
aynı uygulama sürümlerini yeniden sınayın.

| Uygulama | Sürüm | Grup | Durum | Eksik işlev | Kanıt |
| --- | --- | --- | --- | --- | --- |
| linux-pthread | glibc 2.44 | dinamik ELF | çalışıyor | Bu örnek bir ana, bir yardımcı iş parçacığı ve 64 KiB yığınla sınırlı | [32 oluşturma ve bekleme](../tests/progs/linux-pthread.c) |
| seq | GNU coreutils 9.12 | dinamik ELF | kısmen | `3` ile üç satır, `bad` ile hata çıkışı 1 | [İki AVFS yüklemesi](../tests/linux_tools.py) |
| printf | GNU coreutils 9.12 | dinamik ELF | kısmen | `OK` ve geçersiz `%` biçimi, çıkışlar 0 ve 1 | [Linux karşılaştırması](../tests/linux_tools.py) |
| env | GNU coreutils 9.12 | dinamik ELF | kısmen | `--version` ve `--ignore-signal=INVALID`, çıkışlar 0 ve 125 | [Linux karşılaştırması](../tests/linux_tools.py) |
| avis-sh | 1 | konsol | çalışıyor | Sabit kök, satır başına 255 ASCII karakter | [ISO, AVFS ve AD03](CONSOLE.md) |
| echo, uname, pwd, printf, basename, dirname, true, false, id, cat | GNU coreutils 9.12 | dinamik ELF | kısmen | Yalnız listelenen argümanlar ve dosyalar | [Çıktı ve çıkış kodları](../tests/console.mk) |
| whoami, id, uname, wc, cat, head, tail, od, stat, test, sort, readlink, realpath, du, cut, nproc, sleep, echo | GNU coreutils 9.12 | dinamik ELF | kısmen | Salt okunur deneme dosyaları, yapay hesap, CPU 0 ve göreli bekleme | [21 komut](../tests/tools_text.goose) |
| merhaba.exe | 1 | PE32+ | çalışıyor | Sabit taban ve üç içe aktarım | [Program](../tests/progs/console-win.S) · [Sınırlar](CONSOLE.md) |
| hello-static | 1 | konsol | çalışıyor | Bu örnekte yok | [Linux ve Avis karşılaştırması](../tests/apps.py) · [Sürüm ve iki koşu](TESTING.md) |
| hello-libc | 1 | konsol | çalışıyor | `rseq` kaydı başarılı, ham seri uçta ENOTTY ve `/proc/self/exe` karşılığı `/hello-libc` | [İki sistem ve iki yükleme](../tests/libc.py) · [Derleme](TESTING.md) |

[Kaynak](../tests/progs/hello-static.S) doğrudan `write` ve `exit` kullanır.
Her iki sistemde de çıktı `4d657268616261`, çıkış sırasıyla 0 ve 42’dir.
[hello-libc v1](../tests/progs/hello-libc.c) GCC 16.2.1 ve glibc 2.44 ile
`gcc -static` kullanır. İkili 856.664 bayttır. SHA-256 özeti
`dcabb671a764cb59b16b545c35df4068b011de25be30903b02f11b947fab5d9c`.

| Aynı dosya | Linux stdout / stderr / çıkış | Avis stdout / stderr / çıkış, art arda iki kez |
| --- | --- | --- |
| `hello-libc` | `4d6572686162610a` / boş / 0 | `4d6572686162610a` / boş / 0 |
| `hello-libc 42` | `4d6572686162610a` / boş / 42 | `4d6572686162610a` / boş / 42 |

Bu sonuç genel libc, dinamik ELF, AppImage veya PE desteği göstermez.
`getrandom` 0–16 bayt ile 0 ve 1 bayraklarını destekler. Kaynak arızasında
`EAGAIN` döner. [RDRAND destekli CPU](THREAT_MODEL.md) gerekir.

## Dosya örnekleri

| Uygulama | Sürüm | Grup | Durum | Eksik işlev | Kanıt |
| --- | --- | --- | --- | --- | --- |
| hello-read | 1 | konsol | çalışıyor | Salt okunur AVFS, 1024 bayt yol, süreç başına en çok 32 tanıtıcı | [İki yükleme ve hatalar](../tests/fileio.py) |

| Program | Sürüm | Grup | Durum | Sınır | Kanıt |
| --- | --- | --- | --- | --- | --- |
| slides | 1 | bellek | çalışıyor | Taşınan Multiboot imajı, fork ve execve, iki sınır | [Yerleşimler](../tests/slides.py) |
| mmap-test | 1 | bellek | çalışıyor | 4096 sayfa, 16 MiB | [İki koşu](../tests/vm.py) |
| mmap-file | 1 | bellek | çalışıyor | Salt okunur AVFS | [İki koşu](../tests/vm.py) |

## Yeni başvuru programları

| Uygulama | Sürüm | Grup | Durum | Sınır | Kanıt |
| --- | --- | --- | --- | --- | --- |
| fork-tree | 1 | süreç | çalışıyor | Avis iki kez aynı sırada 2, 3, 4 yazar. Linux kendi PID değerlerini verir | [İki koşu](../tests/processes.py) |
| fork-fault | 1 | süreç | çalışıyor | Çocuk hatasından sonra ebeveyn OK yazar. Genel sinyal işleyicisi yok | [İki koşu](../tests/processes.py) |
| exec-test | 1 | süreç | çalışıyor | AVFS üzerinde statik hello-libc, çıkış 42. Dinamik örnek ayrı satırda | [İki koşu](../tests/processes.py) |
| fork-map | 1 | süreç | çalışıyor | Özel eşleme, boş sayfa, PROT_NONE, ortak ofset ve yeniden açma | [İki koşu](../tests/processes.py) |
| rotation | 1 | süreç | çalışıyor | 3 çocuk, 3 sanal saat ayarı. Genel gecikme üst sınırı yok | [Zamanlama](../tests/rotation.py) |
| net-pair | 1 | ağ | çalışıyor | İki yerel akış, 20 tur. İki konuk bağlantısı ayrıca sınanıyor | [Veri ve EOF](../tests/progs/net-pair.c) |
| file-write | 1 | disk | çalışıyor | Yalnız AD01, 448 baytlık dosyalar, güç kesintisi garantisi yok | [İki açılış](../tests/disk.py) |
| net-echo | 1 | ağ | kısmen | 127.0.0.1 üzerinde dört baytlık akış ve datagram. Sekiz uç, tek bekleyen bağlantı | [İki koşu](../tests/network.py) |
| net-http | 1 | ağ | kısmen | 1 MiB GET ve kapalı port 111 eşleşti. Bu büyük aktarım sıralı | [Yerel sunucu](../tests/network.py) |
| net-udp | 1 | ağ | çalışıyor | Bağlı soket, 9 bayt yankı, deneyde QEMU ağ geçidi ve yerel port | [İki koşu](../tests/network.py) |
| dyn-map | 1 | dinamik | çalışıyor | PIE, ld.so ve libm, özel RX sayfalar ve mprotect sınırı | [Kitaplıklar](../tests/library.py) |
| hello-dyn | 1 | dinamik | çalışıyor | Gerçek ld.so ve libc, 8 bayt ve 0/42, değişken PIE tabanı | [İki koşu](../tests/dynamic.py) |
| hello-math | 1 | dinamik | çalışıyor | Aynı profil, ek libm, 7 bayt ve 0/42 | [İki koşu](../tests/dynamic.py) |
| hw-input | 1 | donanım | çalışıyor | QEMU standart VGA ve PS/2, ASCII, tek satır | [QMP ve Linux](../tests/hardware.py) |
| appimage-fixture | v1 | AppImage | kısmen | Kendi Type 2 paketimiz, statik AppRun, PID eşlemesi, en çok 14 ek argüman. Küçük paket bağlantı sınamaları, FUSE ve Type 1 yok | [Çalıştırıcı ve doğrudan AppRun](../tests/test_package.py) |
| adopt | 1 | süreç | çalışıyor | PID 1 çıkar, PID 2 ebeveynsiz çalışır, PID 3 sonucunu bekler | [Çıkış sırası](../tests/processes.py) |
| disk-wide | 2 | disk | çalışıyor | AD02, 32 nesne, 4096 bayt, statik ELF, yarım imaj ve yazma sırasında QEMU kesintisi | [İki sürüm](../tests/wide.py) |
| disk-large | 3 | disk | çalışıyor | AD03, iki sürüm, 32 nesne, LBA28, boş sektörlere kadar veri, 16 MiB statik ELF yükleme sınırı. AD01 ve AD02 otomatik dönüştürülmez | [Kalıcılık, kesinti ve dolu disk](../tests/large.py) |
| Multiboot | 1 | bellek | çalışıyor | QEMU 128 MiB–8 GiB ve ek 16 GiB açılışı. CPUID genişliği ve 1 TiB adres sınırı, bitişik durum alanı gerekli | [RAM ve yüksek adresler](../tests/boot.py) |
| curl | 8.24.0 | ağ | kısmen | Statik musl, Mbed TLS, IPv4, HTTP(S) ve DNS. Giriş diskinde ekrana yanıt, sertifika doğrulaması | [Dış bağlantılar](../tests/internet.py) |
| net-wired | 1 | ağ | çalışıyor | Diskte statik ve AVFS'de dinamik glibc ile aynı karma TCP ve UDP sınaması | [Soket çağrıları](../tests/progs/net-wired.c) |
| net-double | 1 | ağ | çalışıyor | Tanı kipinde aynı yerel porta iki eşzamanlı istek, üçüncü bağlantı EBUSY | [Ters cevap sırası](../tests/network.py) |
| dyn-fork | 1 | süreç | çalışıyor | AVFS ile PIE ebeveyn ve çocuk, geçersiz execve sonrası devam | [Dinamik deney](../tests/dynamic.py) |
| hello-static | ISO | BIOS | çalışıyor | QEMU sanal CD, VGA ve seri kanal. Gerçek aygıt denenmedi | [Açılış](../tests/hardware.py) |
| large-zlib, large-xz | 2 | AppImage | kısmen | Üretilen iki paket, 31 kayıt, tek fragment, statik AppRun. Üçüncü taraf denenmedi | [Üretici](../tests/appimage/large_fixture.py) ve [çalıştırma](../tests/test_package.py) |
| large-elf | 1 | statik ELF | çalışıyor | AD03 üzerinden 16 MiB, 15 MiB sabit veri. Dinamik yorumlayıcı sınırı ayrı | [Diskten yükleme](../tests/large.py) |
| libc AppRun | 2 | AppImage | kısmen | Kendi Type 2 paketimizde 856.664 baytlık çalıştırılabilir dosya. Girdi ve tek dosya 2 MiB, toplam 4 MiB | [İki yürütme](../tests/test_package.py) |
| avis_disk | 1 | ana sistem | çalışıyor | Çevrimdışı AD01 ve AD02 aktarımı, üç biçimde durum ve bütünlük. AD01 içerik CRC'si yok | [Komutlar](DISK_TOOLS.md) · [Kesinti](../tests/disk_tools.py) |
| quota | 1 | süreç | çalışıyor | Avis'e özel 0x4156. Sayfa ve PIT kesmesi cinsinden süreç başına sınır, ayrıca aile başına 100 kesme | [Kota sınamaları](../tests/quotas.py) |
| rights | 1 | dosya | çalışıyor | Avis'e özel 0x4157. Açık dosya ve dizinde sekiz hak | [Yetki kaybı ve retler](../tests/rights.py) |
| identity | 1 | süreç | çalışıyor | Önyükleyici tarafından seçilen kullanıcı ve birincil grup. Ek grup yok | [Kimlik ve disk](../tests/identity.py) |
| permissions | 1 | dosya | çalışıyor | access, faccessat, chmod ve fchmodat. Özel kip bitleri ve kök kipi değişikliği reddedilir | [Erişim ve kalıcılık](../tests/permissions.py) |
| media | 1 | dosya | çalışıyor | Statik okuyucu, RO ve çalıştırma reddi, AVFS ve AD01–03 | [Ortam](../tests/media.py) |
| paths | 1 | dosya | çalışıyor | openat2 v0, BENEATH, IN_ROOT, NO_SYMLINKS ve O_NOFOLLOW | [Dizin sınırları](../tests/paths.py) |

Tüm satırların kapsamı [çalışma durumunda](IMPLEMENTATION_STATUS.md)
belirtilen bir veya iki sanal işlemcili QEMU profilidir. Konuk doğrudan ana sistemin dosya
sistemine veya ağ kartına erişmez.

Paylaşılan yazılabilir eşleme, MAP_HUGETLB ve MAP_LOCKED desteklenmez.
[İş parçacığı deneyi](../tests/thread_group.py) tek işlemcide ana görev ve bir
çalışanı kapsar. CLONE_VM ve CLONE_THREAD ile birlikte FS, FILES, SIGHAND,
SETTLS ve ebeveyn ile çocuk TID bayrakları kullanıldı. [Grup deneyi](../tests/multi_lane.py) aynı süreçte dört glibc yardımcısını
ve ayrı bir Assembly programıyla 15 yardımcıyı sınar. [Çağrı sınırları](TESTING.md#iş-parçacığı-sınırları)
her iki işlemci düzeninde de geçerlidir. Dinamik profil gerçek ld.so ile hem açılışta hem
AVFS üzerinden execve sırasında kurulur. Adres çeşitlendirmesi ana PIE ve
yorumlayıcıyla sınırlıdır. [Sinyal deneyi](../tests/progs/linux-startup.S)
kendi sürecine gönderilen SIGTERM için yok saymayı, bekletmeyi ve varsayılan
sonlandırmayı kapsar. [SIGUSR1 işleyicisi](../tests/progs/signal-handler.S) kullanıcı kipinde
çalışır ve `rt_sigreturn` ile döner. Genel FUSE desteği yoktur.
`rseq` iş parçacığına özeldir. Ham seri çıkışta `TCGETS2` ENOTTY verir.
[Çağrı karşılaştırması](TESTING.md) geri dönüşleri ve kullanılan programları verir.
