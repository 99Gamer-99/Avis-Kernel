# Avis Çekirdeği Test Rehberi

Avis x86-64 QEMU’da `hello-static` ve statik glibc ile bağlanan
`hello-libc` örneklerini çalıştırır. Aşama 3’e giriş yalnız bu ikinci örneği kapsar.
Windows hedefi seçili programlar, tüm Windows değil.

Proje kökünde `make clean && make && make test` çalıştırın. Son komut aşağıdaki
kontrolleri ve Makefile içindeki ek hedefleri yürütür. [Mimari belgesi](ARCHITECTURE.md) yığın yerleşimini
ve hangi çağrıda hangi yazmaçların korunacağını gösterir.

## Yük, işlemci ve Linux çağrıları

[Seri giriş testi](../tests/login_reader.py) ana zincirde `make login-reader-test`
ile çalışır. Hata yazısının sekiz bölünme noktası, tek tek baytlar, yarıda
kapanan kanal ve iki istem arasındaki bölünme denetlenir. Hata kodu okunabildiğinde
rapora eklenir. Benzer fakat farklı bir yazı normal giriş olarak kaldı.

Konsol ve yük testinde varsayılan sanal işlemci sayısı ikidir. Tek işlemci için `AVIS_CPUS=1` kullanın.
`make AVIS_CPUS=2 console-login` ve `make AVIS_CPUS=2 login-load-test` iki
sanal işlemci sunar. Yük testi her açılışta QEMU’daki işlemci sayısını doğrular.
İkinci işlemcinin gerçekten çalıştığı ayrıca ölçülür.

Linux ana makinede aynı testi farklı disk erişimiyle karşılaştırmak için
`make QEMU=tests/qemu_uring.py login-load-test` çalıştırın.
[QEMU başlatıcısı](../tests/qemu_uring.py) tek IDE açılış diskine
`aio=io_uring` ekler. Disk önbelleği, yazma onayı, saat ve süre sınırları değişmez.
Bu kip QEMU ve ana sistemde io_uring desteği gerektirir. Varsayılan kip ayrı
sınanır. Bir kipteki başarı diğerinin sonucunu değiştirmez.

Aşağıdaki kontrollerden her biri beklenti karşılanmazsa hata döndürür. Tam kabul için hepsi geçmelidir.
İlk hatadan sonraki sonuçları da almak için `make -k login-load-test linux-calls-test cpu-work-test cpu-parallel-test` çalıştırın.

* [Yük testi](../tests/login_load.py) sadece geçici giriş diskleri kullanır. Bir
  ana makine işlemcisinde üç kez iki, ardından bir kez üç sanal makine yarışır.
  Kurulum, yanlış parolanın reddi, giriş, gecikmeli yerel HTTP yanıtı, diske yazma
  ve yeniden açılışta okuma sınanır. İstem süresi altı saniyedir. Dış internet
  için ayrıca `make internet-test` gerekir.
* [Çağrı testi](../tests/linux_calls.py) aynı iki ELF dosyasını Linux’ta birer,
  Avis’te ikişer kez çalıştırır. [rseq](../tests/progs/rseq-abi.S) kaydı,
  yinelenen kayıt, hizalama, uzunluk ve kaydı silme ile
  [SIGUSR1](../tests/progs/signal-handler.S) işleyicisi, SIGKILL reddi ve
  işleyiciden iki kez dönüş kontrol edilir.
* [İşlemci testi](../tests/cpu_work.py) tek ve çift işlemcide
  [iki iş parçacığıyla](../tests/progs/cpu-work.S) toplam 1.048.576 atomik
  artış, gerçek işlemci kimlikleri ve kaynak iadesini denetler.
  `cpu-parallel-test` ayrıca iki ayrı duraklatmada iki işlemcinin de kullanıcı
  kodu içinde olduğunu ve her iki sayacın ilerlediğini görmek ister. Sadece
  işlemcilerin açılışta sayılması veya sırayla iş yapması bu koşulu karşılamaz.

## İş parçacığı sınırları

`make multi-lane-test thread-time-test` her iki işlemci düzenini sınar.
[Çoklu görev deneyi](../tests/multi_lane.py) ana görev ve 15 yardımcıyla üç
kez tüm yuvaları kullanır. Aynı adreste tekli ve toplu uyandırmayı, kimlik
temizliğini ve sayfa iadesini denetler. [glibc programı](../tests/progs/multi-pthread.c)
aynı anda dört yardımcı ve ayrı yerel değerler kullanır.

[Süre deneyi](../tests/thread_time.py) aynı [ELF dosyasını](../tests/progs/thread-time.S)
Linux ve Avis'te çalıştırır. Süre dolmadan uyanma, gerçek zaman aşımı,
geçersiz süre, uyuyan iş parçacığı, etkin grupla eşleme değişikliği, hatalı
execve, fork, wait4, başarılı execve ve `/proc/self/exe` kontrol edilir.
Üç hatalı derleme sırasıyla 4, 7 ve 23 numaralı denetimleri tetikler.
Özgün kaynak geri konduğunda çıkış sıfır olmalıdır.

`make parallel-guards-test` [beş iş parçacığında](../tests/progs/multi-signal.c)
işlemci maskesini, `rseq` kaydını ve her bir iş parçacığına on kez sinyal
gönderilip dönüldüğünü sınar. Linux ve Avis aynı dosyayı çalıştırır.
[Ayrı kopyalarda](../tests/parallel_guards.py) ikinci işlemci devre dışı
bırakılır, `rseq` iptal adresi atlanır ve sinyalden dönerken kayan nokta
yazmaçları geri yüklenmez. Sırayla iki sıfır işlemci kimliği, 72 ve 81
numaralı hata adımları görülmelidir. Her geri alışın ardından derlenen
çekirdek özgün dosyayla bayt bayt aynı olmalı ve aynı sınamayı geçmelidir.

`make thread-group-test` ana zincire dahildir. [Aynı program](../tests/progs/thread-group.S)
Linux ve Avis'te eksik bayrakları EINVAL ile reddettikten sonra ayrı, 16 bayt
hizalı yığın ve TLS ile bir iş parçacığı açtı. Süreç kimliği aynı, iş parçacığı
kimlikleri farklıydı. Çocuk ortak belleğe yazdı ve çıkışta TID sıfırlandı.

[Yalnız Avis için sınır testi](../tests/progs/thread-abi.S) her yüklemede 32 çift
çalıştırır. [Denetleyici](../tests/thread_group.py) iki yüklemenin çıktısını,
çıkış kodunu ve geri alınan sayfaları kontrol eder. Üç özel derlemede yığın
hizalama hatası, futex maskesi ve değer karşılaştırması değiştirilince sırasıyla
1, 14 ve 10 numaralı hatalar görüldü. Değişiklikler geri alınınca üçü de geçti.

| Çağrı | Geçen örnek | Reddetme ve sınır |
| --- | --- | --- |
| clone | 0x1390f00, ayrı yığın, TLS ve iki TID çıktısı | Eksik bayrak, hizasız yığın veya TID, yığındaki TLS veya TID için EINVAL. Yazılamaz alan EFAULT. Aynı yığın veya dolu görev tablosu EAGAIN. Kullanılan yığının korumasını değiştirme EBUSY |
| futex | Özel WAIT ve WAKE, WAIT_BITSET ve WAKE_BITSET, eşleşmeyen maske ile sıfır uyanma | Hizasız adres ve boş maske EINVAL, geçersiz adres EFAULT, farklı değer EAGAIN, tek başına bekleme EDEADLK, süre dolunca ETIMEDOUT, REQUEUE ENOSYS |
| mmap | MAP_STACK ile 4096 baytlık anonim özel sayfaya yazma, okuma ve munmap | Aynı bayraklarla çalıştırma isteği EINVAL |

[Dinamik glibc 2.44 örneği](../tests/progs/linux-pthread.c) aynı hedefte Linux'ta
bir, Avis'te iki kez çalıştı. glibc, 1 baytlık yığın isteğini EINVAL ile reddetti.
64 KiB yığınla her yüklemede 32 kez `pthread_create` ve `pthread_join` geçti.
İş parçacığının yerel değişkeni (TLS) her seferinde başlangıç değerini aldı.
Ebeveynin değeri değişmedi. Paylaşılan sonuç, dönen adres, süreç ve iş
parçacığı kimlikleri denetlendi. İki yüklemede de çıktı `JOIN`, çıkış kodu 0 idi.

Bu deney tek sanal işlemcide yürütülür. Aynı anda iki fiziksel çekirdekte
çalıştırmayı veya tüm pthread çağrılarını ölçmez.

## Linux başlangıç çağrıları ve dağıtım araçları

`make linux-startup-test mask-fork-test linux-tools-test` üç hedefi birlikte çalıştırır.
Üçü de `make test` zincirine dahildir. Ölçüm x86-64, tek sanal işlemci ve seri çıkışla yapıldı.

[Başlangıç programı](../tests/progs/linux-startup.S) her adım için ayrı bir hata
numarası kullanır. [Çalıştırıcı](../tests/linux_startup.py) aynı konukta iki yüklemeyi,
çocuk sürecin yazdığı `P` işaretini, çıkış durumunu ve geri alınan sayfaları denetler.

| Çağrı | Geçen örnek | Reddetme ve sınır |
| --- | --- | --- |
| rseq | 32 baytlık kayıt, işlemci kimliği, kesilince iptal adresi ve kaydı kaldırma | Hizasız adres, uzunluk ve bayrak EINVAL. Yinelenen kayıt EBUSY |
| ioctl | UDP soketinde FIONBIO, F_GETFL ile gözlenir. FIONREAD boş kuyruk için 4 bayt sıfır yazar | Sayfayı aşan girdi ve salt okunur çıktı EFAULT, açık seri uçta TIOCGWINSZ ENOTTY, kapalı tanıtıcı EBADF, ham seri TCGETS2 ENOTTY |
| gettid, getresuid, getresgid | Ana süreç 1, çocuk 2. Kimliklerin üçer kopyası 1234 ve 5678 | Kimlik çıktılarında sınır aşımı ve salt okunur adres EFAULT, önceki değerler korunur |
| rt_sigaction | 32 bayt kayıt ve 8 bayt küme ile SIGTERM için yok say ve varsayılana dön | 0, 65, SIGKILL, SIGSTOP ve hatalı boyut EINVAL, dönüş kodu belirtilmemiş işleyici EOPNOTSUPP, eksik sayfa EFAULT |
| rt_sigprocmask, rt_sigpending | 8 bayt maske, engelleme, sorgu ve serbest bırakma | Hatalı işlem veya boyut EINVAL, yazılamaz adres EFAULT |
| kill, tkill, tgkill | Kendine sinyal, sinyal 0 ve bekleyen SIGTERM. Engeli açınca wait4 durumu 15 | Olmayan hedef ESRCH, geçersiz numara EINVAL, kendine SIGSTOP EOPNOTSUPP |

[Maske deneyi](../tests/mask_fork.py) aynı [programı](../tests/progs/mask-fork.S)
Linux ve Avis üzerinde çalıştırır. Çocuk maskeyi devralır. Çocuğun değişikliği
ebeveyni etkilemez. SIGKILL ve SIGSTOP engellenemez. Üç özel kopyada sırayla
maske filtresi, işlem denetimi ve kalıtım değiştirildiğinde 2, 3 ve 7 numaralı
hatalar gözlendi. Geri alınan her değişiklikten sonra ikili dosya eşleşti ve test geçti.

[Dağıtım karşılaştırması](../tests/linux_tools.py) sistemde kurulu dinamik GNU
`seq`, `printf` ve `env` araçlarını kullanır. Linux referansında ortam boştur.
Her programın bir geçerli ve bir hatalı komutunu Avis iki kez çalıştırır.
Çıktı baytları, yazılan kanal ve çıkış kodu eşleşmelidir.

## Metin konsolu ve yeni açılış deneyleri

Beş hedef de [test tariflerini](../tests/console.mk) kullanır. Doğrudan
çalıştırmak için aşağıdaki komutları depo kökünde çalıştırın.

- `make console-test` on üç açılışta [sistem çağrılarını](../tests/progs/console-abi.S),
  [yetki azaltmayı](../tests/progs/console-policy.S), PS/2 ve seri girişi,
  geçersiz metin girişinin reddini, ISO üzerinde izin değişimini, üç AVFS
  oturumunu ve dört AD03 açılışını denetler. [Goose metin testi](../tests/console_text.goose)
  80×25 VGA sayfasının 4.000 baytını seri çıktı ve beklenen karakter
  öznitelikleriyle karşılaştırır. 21 komutun tekil yardım satırlarını,
  hatalı girişten sonraki istemi ve RAM'deki geçersiz dizin taşımasını
  denetler. Assembly deneyi, hedefe sembolik bağlantı veya açık dizin
  üzerinden ulaşıldığında da dizinin kendi içine taşınmasını reddeder.
  `..` ile dizinin dışına çıkan geçerli bir yol kabul edilmelidir.
  AD03'te üç geçersiz taşımadan önce ve sonra disk imajı birebir aynı
  kalmalıdır. Geçerli taşımadan ve yeniden açılıştan sonra dosya yeni
  konumundan okunmalıdır. Karma oturumda iki kez PE
  çalışır. Yanlış biçim, bilinmeyen DLL ve fazladan argüman reddedilir.
  Son Linux komutu da çalışmalıdır. PE deneyi için aşağıdaki araçlar gerekir.
  İki sonsuz döngü sırayla sonlandırılır ve ardından `echo` çalışır.
  `/usr/bin` altında [on yerel Linux komutu](../tests/progs/console-volume.S),
  `/lib64/ld-linux-x86-64.so.2` ve `/usr/lib/libc.so.6` gerekir.
- `make win-test` llvm-mc, llvm-dlltool ve lld-link ile
  [PE örneğini](../tests/progs/console-win.S) üretir. Dört geçersiz yazma
  reddedilmeli, doğru metin yazılmalı ve çıkış 42 olmalıdır. Diğer dört
  açılış biçim, taban, bölüm izni veya kütüphane yüzünden reddedilmelidir.
  [40 ek girdi](../tests/pe_format.goose) her seferinde bir alanı değiştirir.
  Her girdi için 60–67 arasında beklenen ret kodu gelmeli ve program
  başlamamalıdır. Özgün program sonunda tekrar çalıştırılır.
- `make duo-test` 128 MiB, 512 MiB ve 4 GiB için birer tek işlemcili ve
  ikişer çift işlemcili açılış yapar. [Açılış sayımı](../arch/x86_64/duo.S),
  uygulama çıktısı, çıkış kodu ve sayfaların geri alınması denetlenir.

- `make tools-test` normal ve adresleri rastgele yerleştirilen iki çekirdekte
  [18 GNU aracının](../tests/progs/tools-volume.S) 21 komutunu çalıştırır.
  [Çıktı ve dönüş kodları](../tests/tools_text.goose) birlikte denetlenir.
  [Çağrı testi](../tests/progs/tools-abi.S) dosya konumunu, bağlantıları,
  işlemci maskesini ve zamanlayıcıyı sınar. [Bellek örneği](../tests/progs/bss.S)
  255 ve 256 sayfada sıfırları ve uçlardaki yazmayı denetler. 257 sayfa
  reddedilmelidir. 13 kasıtlı değişikliğin her birinde beklenen sapma,
  kaynak geri alındığında doğru davranış aranır.
- `make system-test` geçici 16 MiB imajlarda toplam 13 BIOS açılışı yapar.
  [Sistem imajı](../tools/system.goose) üzerindeki dosyalar ve izinler
  yeniden açılışta korunmalıdır. Eksik sektör veya yanlış etiket diski
  değiştirmeden hata vermelidir. Açılış bölümü silinince
  [kurtarma](../tools/rescue.goose) yeni bir dosyaya yapılır. Tek bir
  sağlam kopyadan dönüş, ikisi de bozukken ret ve mevcut hedefin
  korunması ayrıca denetlenir.
  Bu açılışların beşi `make system-transfer-test` ile ayrı da çalışır.
  [Dosya aktarımı](DISK_TOOLS.md#dosya-aktarımı) boş dosyayı, 65.537 baytı,
  son sektörü ve 32. kaydı korur. Silinen kaydın yeri kullanıldığında
  diğer dosyaların içeriği korunur. İzin verilmeden çalıştırma reddedilir.
  ELF ve PE örnekleri izinden sonra çalışır. 21 geçersiz aktarım isteği
  çıktı vermeden reddedilmelidir. Buna 1.024 baytlık bağlantı hedefi
  içeren geçerli kopyanın diğer kopyayla çelişmesi de dahildir.
  Çelişen imajla açılan konuk hem okuma hem yazmada `EIO` döndürmeli
  ve imajın 16 MiB’ı da aynı kalmalıdır.

[Kullanım ve sınırlar](CONSOLE.md) metin konsolunu ve özel imajları açıklar.

## Kısa özet

| Komut | Neyi doğrular | Geçme ölçütü |
| --- | --- | --- |
| `make` | Goose kaynağının C'ye çevrilip bağlanması | `avis-kernel` ve `build/avis-aslr` üretilir |
| `make check` | Goose birim testleri + ELF/Multiboot yerleşimi | Çıkış kodu `0` |
| `make boot-test` | 128 MiB, modülsüz çekirdek | Gönüllü ve zorunlu geçişler, sayfalar, Ring 3, seri günlük ve son işlemci durumu |
| `make abi-test` | Aynı assembly nesneleriyle ayrı test ikilisi | Yazmaçlar, yığın hizası ve COM1 sözleşmesi geçer |
| `make memory-test` | 128 ve 512 MiB, 1, 4 ve 8 GiB, ayrıca 128 MiB + 2 MiB modül | Her açılışta tüm çerçeve kayıtları doğrulanır. 12 bozma geri alınınca geçer |
| `make fault-test` | 39 geçici kopyada birer kasıtlı hata | Her kopyayı açılış denetimi beklenen nedenle reddeder |
| `make security-test` | 31 ek bozma, çekirdek duruşları, derleyici ve belge kontrolleri | Her doğru örnek beklenen sonucu verir ve hatalı eşinin denetimi başarısız olur |
| `make app-test` | Linux ve Avis karşılaştırması, 67 bozuk ELF, sayfa ve çağrı denetimleri | Baytlar ve çıkış kodları eşit, 187 bozma beklenen nedenle yakalanır ve geri alınınca geçer |

İlk iki kontrol aynı `avis-kernel` dosyasını kullanır. `make check` dosyanın *yapısını* denetler,
`make boot-test` ise işlemcinin gerçekten 64 bit modda açılıp beklemeye geçtiğini
görür. Her derlemede ikisi birlikte çalıştırılmalıdır.

## Ortam ve süre sınırları

Sınanan araçlar QEMU 11.1.4, GDB 18.1, GCC 16.2.1, glibc 2.44, GNU ld 2.47, GNU Make 4.4.1,
Python 3.14.10 ve Goose `a8de9df` (çalışma zamanı `07e5b04d5a0e`).
`tests/boot.py`, `tests/security.py` ve `tests/apps.py` için temel profil aşağıdadır.
Statik libc ve heap küçültme ölçümlerinde işlemci ayrıca aşağıda açıklanan
SSE2 profiliyle sınırlandırılır.

`-machine pc-i440fx-11.1,accel=tcg -cpu qemu64,+rdrand,+smep,+smap -smp 1 -icount shift=5 -nodefaults -display none -no-reboot`

`-icount shift=5` yürütülen konuk komutlarına göre sanal saati ilerletir.
GDB duruşunda konuk çalışmaz. Bir zamanlayıcı kesmesinin her açılışta
aynı komuta denk gelmesi gerekmez. `-kernel` ile Multiboot yüklenir. COM1 bir dosyaya yazılır. `-qmp stdio`
üzerinden işlemci ve fiziksel bellek okunur. Varsayılan `-m 128M` olur.
`--ram 512` RAM’i değiştirir. `--module` ayrı bir açılışta 2 MiB boyunda
`0x5a` dolgulu bir `-initrd` ekler. `make fault-test` özel kesme koşullarını
geçici kopyalarda kurar. `tests/boot.py` bu kopyaları `--stalled-irq`,
`--pending-irq` veya `--pending-all` ile denetler. QEMU için 6 saniyelik açılış süresi,
3 saniyelik kapanış beklemesi ve betik başına toplam 10 saniyelik alarm
vardır. Bozma koşucusu her açılış betiğini ayrıca 12 saniyeyle sınırlar.

Asıl çekirdek `-S` ile duraklatılmış başlar. GDB testin geçici dizinindeki
özel Unix soketinden QEMU’ya bağlanır. TCP portu açılmaz. `objdump` o an
sınanan ikilideki komut adreslerini verir. GDB donanım kesme noktalarıyla
aynı açılışı gözler, `idle` girişinde ayrılır. QMP son duruşu okur.
512 MiB üstünde GDB süresi 30 saniye, betik alarmı 40 saniyedir.
GDB yoksa, süresinde bitmezse veya beklenen gözlemler eksikse test başarısız
olur. Ayrı ABI ikilisi kesme deneyi içermediğinden GDB kullanmaz.

### Sürelerin ayrılması

18 Aralık ölçümünde 128 MiB ile altı olağan açılışta GDB 1,273–1,488
saniye sürdü. Önceki zaman aşımına konu olan ilk çiftteki B üst koruması
ve temizlenmemiş veri deneyleri üçer kez tekrarlandı. Altı deneme
1,345–1,488 saniyede beklenen hatayı yakaladı. GDB başlatma yaklaşık
0,12 saniye, bağlantı ve kesme noktaları toplamı 0,008 saniyenin altında,
TCG yürütmesi ve gözlem 1,199–1,346 saniyeydi. Bunlarda disk veya
uygulama modülü yoktur. Önceki iki olayın kesin nedeni bilinmiyor.

GDB kapalıyken 50 ms arayla QMP üzerinden yürütme adresi örneklendi.
8.371.200 baytlık AD03 yazma ve yeniden okuma deneyinde en sık görülen
işlev `ata_io` idi. Aynı konukla yazma 6,331’den 5,301 saniyeye, yeniden
okuma ve alanı kullanma 6,902’den 4,200 saniyeye indi. Tam 16 MiB dosyadan
çalıştırma ve sonraki küçük modülün bitişi, sayfa işlemleri iyileştirilince
6,765’ten 4,760 saniyeye indi. Bunlar tek makinede ölçülen duvar süreleridir.
Ek örnekleyici seri çıkıştan sonra olağan duruş denetimini çağırır.

Açılış GDB sınırı ile QMP duruş beklemesi ayrı ayrı 6 saniyedir.
[Konuk akış gözlemcisi](../tests/guest.py) büyük diskten yürütmenin
çıkış kodunu ve yazılan bayt sayısını GDB ile izler. Burada önceden
tanımlı 27 saniyelik akış sınırı geçerlidir. Ek dört izleme noktasıyla
sayfa iyileştirmesi öncesinde bu sınır bir denemede doldu. Sonrasında
aynı ölçüm 20,818 saniyede bitti. TCG altında izleme ek yük getirir.
Bu ölçümler bekleme sınırlarını değiştirmez.

### Çıktı karşılaştırması

İki temiz derlemeyi karşılaştırmak için proje kökünde çalıştırın.

```sh
set -e
work=$(mktemp -d)
make clean && make && make test
cp -a avis-kernel build "$work/"
make clean && make && make test
for f in avis-kernel $(find build -maxdepth 1 -type f -executable | sort)
do
    cmp "$work/$f" "$f"
    wc -c "$f"
    sha256sum "$work/$f" "$f"
done
file avis-kernel
readelf -d avis-kernel
nm -u avis-kernel
```

`cmp` çıkışı 0 olmalı, dinamik bölüm ve tanımsız simge bulunmamalıdır.

## `make check` neyi korur

1. **Goose birim testleri** (`tests.goose`): 24 KiB alandan iki ayrı 8 KiB yığın
   ayrılması, bir bayt eksik havuzun reddi ve korumanın her baytına duyarlılık.
   Dört yuvalı sıra ayrıca 56 KiB test alanıyla sınanır. Beşinci görev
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
- Normal dönüşte `RSP`, o ikilinin `stack_top` simgesine eşit olmalıdır.

İkinci açılış için yalnızca geçici test imajına
`tests/pending-wakeup.S` eklenir. Altıncı IRQ0 sırasında kesme denetleyicisine
bir sonraki zamanlayıcı isteği gelene dek beklenir. İstek gelmezse deney
`0xe204` ile durur. Bekleyen kesme `hold_ticks` içinde fazladan sayılmamalıdır.
`--pending-irq` denetimi yedinci kesmenin A görevinin ilk komutunda geldiğini,
aynı işlemci durumuna dönüldüğünü ve toplam 13 kesmeyi doğrular. Normal
çekirdek ve süre sınırları değişmez.

Çalışan bir işlemciden alınan tek bir `info registers` yanıtının satırları
farklı anları gösterebilir. Bu yüzden her okumadan önce QMP ile `stop`
gönderilir ve `query-status` içinde `paused` ile `running=false` aranır.
Yalnız son duruşa ulaşılmadıysa `cont` gönderilir. İlk 64 bit `idle + 1`
duruşunda işlemci bellek kopyası alınana kadar bekler. `RAX` ve `RSP`
ayrı sayılar olarak denetlenir. Hata halinde ilk ham yazmaç yanıtı
ve bozma ya da geri alma evresi kaydedilir. `return-rax` imzanın bir bitini
değiştirir. `return-rsp` doğru imzayı tutup yığını 8 bayt kaydırır.
Bozma komutu kod bölümünü bir sayfa sınırının ötesine taşıyabilir.
[Karşılaştırıcı](../tests/variants.py), QEMU başlamadan önce beklenen
iki adresi [bozuk ikilinin kendi simgesinden](../tests/disk.py) hesaplar.
Hata metni ve 8 bayt fark birebir eşleşmelidir. Geri almada ikilinin tamamı
yeniden ilk derlemeyle karşılaştırılır.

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
| 3. Tükenmeye dek sayfa ayırma ve iade | Uygun sayfalar benzersiz, 4 KiB hizalı, geri alınabilir. İkinci iade reddedilir | 128, 512, 1024, 4096 ve 8192 MiB için sırayla 32.215, 130.495, 261.535, 1.047.711 ve 2.096.030 boş çerçeve. Modüllü 128 MiB’de bu yerleşimle 31.811 çerçeve. `EXHAUST REUSE OK` |
| 4. Ring 3’te A’nın koduna yazması | A durur, B devam eder, çekirdek kontrolü geri alır | `USER A 42`, `USER B 1`, `PF A WRITE RX STOP`, `USER B 2 EXIT`, `RECLAIM 14 ISOLATION OK` ve `RAX=0x41564953` |

- Her iki PIT yenilenmesinde GDB ile `RFLAGS.IF=1`, sayaç 4, ana PIC
  maskesi `imr=ff` ve döngü sayacı sırasıyla 2 ve 1 olmalıdır.
  Böylece işlemcinin tüm kesmeleri kapattığı bir açılış reddedilir.
- Olağan kesme günlüğünde 12 donanım kesmesi vardır. Yalnız ilk A girişinde
  bekleyen kesmeyle 13, altı dilimin her birinde bekleyen kesmeyle 18 olur.
  İlk dördü dönüş testi,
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
  iki bayrak da 0 olmalıdır. Test olağan açılışta 78, `--pending-irq` ile 79,
  `--pending-all` ile 84 dönüşü yığın adresi ve kesme sayacıyla
  eşleştirir. Aynı komutta ilerlemeden yinelenen özdeş kayıt bir kez sayılır.
- Testçi `pmemsave` ile ilk 2 MiB’yi okur. Kullanılabilir çerçeveleri
  Multiboot kayıtlarından bağımsız hesaplar, çakışan rezervasyonları ve
  modül sayfalarını çıkarır. Durum dizisinin ve tablo sayfalarının
  aralığını, eşleme adreslerini ve izinlerini de denetler. Her fiziksel
  çerçevenin durumu ve seri toplam eşleşmelidir. Modüllü toplam imgenin
  yerleşimine göre değişebilir.
- `EXHAUST` tüm kayıtları ayırıp iade eder. Her fiziksel sayfaya veri
  yazmaz. 4 ve 8 GiB’da 14 çerçeve `0x100000000` adresinden itibaren
  seçilir. Sekiz deneyde desen, sıfırlama, kullanıcı verisi, kökler ve
  bırakılan sayfalar fiziksel bellekten sınanır. Ek 16 GiB koşusu için
  aynı açılış komutuna `--ram 16384` verilir.
- [Bellek bozmaları](../tests/ram.py) modül, ayrılmış kayıt ve ilk 2 MiB
  çakışmasını, kayıt taşmasını, tablo alanını, durum dizisinin sahipliğini, işlemci
  genişliğini, pencereyi ve tek baytlık RAM
  rezervasyonunu ayrı ayrı sınar. Son üç deney QEMU’da yüksek çerçeve
  yerine düşük çerçeve seçer, PCI boşluğunda bir sayfayı serbest gösterir
  veya NX iznini kaldırır. Her birinde özgün sürüm geri yüklenince
  aynı denetim geçmelidir.
- Sekiz kullanıcı deneyinin her birinde iki INT 128, bir ihlal ve son
  INT 128 beklenir. Aralarında çekirdekten INT 49 ile geçiş yapılır.
  QEMU izinden farklı CR3 kökleri, dönüş yığınları, CR0.WP, EFER.NXE,
  CPL, IOPL, hata komutu, vektör, kod ve sayfa hatalarında CR2 denetlenir.
  GDB gerçek `iretq` noktasında 15 genel yazmaç ve beş dönüş alanını
  okur. Dönüş etiketinden sonra R15’in bozulması da reddedilir.
- Her çiftte A ve B için ayrı ayrı, `vm_pages` kuruluş dönüşünde işlemci
  dururken GDB üzerinden QEMU `pmemsave` ile yedi fiziksel sayfa okunur.
  Adresler Multiboot haritasından hesaplanan ilk 14 çerçeveyle eşleşmelidir.
  Her adres alanının dört tablosundaki 2.048 girdi, çekirdek dalı, kod,
  veri ve yığın izinleri dahil birebir denetlenir. Alt ve üst koruma
  girdileri ile diğer kullanılmayan girdiler, veri ve yığın sıfır olmalıdır.
- `avis_reap` içindeki `give_page_g` çağrılarında gerçek adres ve ayırıcı
  durumu girişte, sonuç ve yeni durum dönüşte okunur. Başarılı iadeden
  sonraki ilk komut çalışmadan önce 4.096 baytın tamamı fiziksel bellekten
  tekrar okunur. Sekiz çiftte 112 iadenin her birinde sayfa sıfır olmalı,
  112 ikinci iade de durumu değiştirmeden reddedilmelidir. Aynı fiziksel
  çerçeveler yeniden kullanılabilir. Eksik gözlem veya dosya testi durdurur.
- Son duruşta çekirdek eşlemeleri ve son çiftin arşivlenmiş tabloları ayrıca
  incelenir. Bu kullanılmış tablolarda erişildi ve değişti bitleri göz ardı
  edilir. Geçici eşleme yoktur. Dönüş yığınları ve son 14 fiziksel çerçeve
  bayt bayt sıfır olmalıdır.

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
  Seri port testi sıfır uzunluk, bitiş adresi taşması ve metin içi sıfır baytını da sınar.
- İki ikilide de test, işlemci durduğunda `pmemsave` ile yığınları kaydeder.
  Her görevin son kayıt adresini `context_init` girişindeki RCX’ten bulur.
  Kayıtlı RSP son geçişin giriş RSP’sinden 48 bayt aşağıda olmalıdır.
  Bu adresten başlayarak R15, R14, R13, R12, RBP ve RBX değerleri aynı
  geçişin işlemci kaydıyla karşılaştırılır. Ardındaki dönüş adresi de o
  yığının önceki dönüşüyle eşleşmelidir.

`make fault-test` her deneme için geçici bir kaynak kopyası oluşturur.
Her bozuk kopyada `tests/boot.py` çıkışı `1` olmalı ve beklenen tanı görünmelidir.
Derleme hatası veya zaman aşımı bozma testini geçirmez.

Yeniden deneme kuralını sınarken aynı kesme koşulu korunur. Koşucu yalnız
zamanlayıcıdaki bozmayı geri alır, yeniden derler ve alt testin `0` dönmesini ister.

- `--stalled-irq` için A'nın iki artırım komutu geçici olarak kaldırılır.
  QEMU izinde 7. ve 8. kesmeler aynı A yığınında, R12 ve R13 sıfırken gelmelidir.
  İlkinde aynı çerçeveye dönülür. İkincisinde `0xe120` beklenir.
  Fiziksel bellekteki `irq_ticks` ve izdeki IRQ0 sayısı tam 8 olmalıdır.
  Dilim kaydı oluşmamalıdır. Yalnız bu özel koşuda böyle bir duruş başarıdır.
- `--pending-irq` için `INT 48` öncesinde, `--pending-all` için ayrıca ilk
  beş `record_frame` girişinde kesmeler kapalıyken PIC'in bekleyen IRQ0 biti
  beklenir. Altı dilimli koşuda 7, 9, 11, 13, 15 ve 17. kesmeler seçilen görevin
  ilk komutundan önce gelir. Her seferinde 15 yazmaç ve dönüş çerçevesi korunur.
  Aradaki çift sayılı kesmelerde ve 18. kesmede ilerleme sırası
  `A1 B1 A2 B2 A3 B3` olmalıdır. Açılışın kalan denetimleri de çalışır.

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
| Kesilebilir döngüde R12 ve R13 hiç ilerlemiyor | Olağan açılış denetimi tek yeniden denemeden sonra 8. kesmedeki `0xe120` duruşunu reddeder |
| İlk `iretq` yeniden denemesi kaldırılıyor | `--pending-irq` ile 7. kesmede `0xe120`, düzeltince 13 kesmeyle `0x41564953` |
| `retrying = early_ticks > 0;` kilitlenmeyi geç bildiriyor | `--stalled-irq` ile 9 kesme reddedilir, düzeltince tam 8 kesme doğrulanır |
| İlerleme sonrası `retrying = false;` kaldırılıyor | `--pending-all` ile A1 sonrası B girişinde 9. kesmede `0xe120`, düzeltince 18 kesmeyle `0x41564953` |
| Harita bayrağı yok, adres eşlemenin dışına taşıyor veya kayıt kısa | Üç ayrı kopyada `INVALID MAP` ve `RAX=0xe301` |
| Çekirdeğin 256 numaralı çerçevesi boş sayılıyor | `INVALID PAGE` ve `RAX=0xe302` |
| Kullanıcı kodu RWX veya başlangıç verisi kirli | İki ayrı kopyada `USER STATE FAIL` ve `RAX=0xe407` |
| Çekirdek dalında kullanıcı biti açılıyor veya verinin ya da yığının NX biti siliniyor | İlkinde `Page entry`, diğer ikisinde gerçek yürütme sonrası `USER STATE FAIL` ve `0xe407` |

Temiz ikilileri yeniden denemek için `make boot-test abi-test` çalıştırın.

## Aşama 1 güvenlik deneyleri

[Tehdit modeli](THREAT_MODEL.md) ve [madde tablosu](SECURITY.md) bu sonuçların
sınırını belirtir. `tests/boot.py` gerçek işlemci durumunu inceler.
`tests/test_boot.py` ve `tests/security.py` kaynak dosyalarını geçici
dizinlere kopyalar. Her değişiklik tek bir yerde uygulanmalıdır. Yalnız
beklenen hata ve denetleyicinin `1` çıkışı bozma kanıtı sayılır. Asıl
kaynaklara dokunulmaz. Kopya atılır ve temiz derleme ile tekrar sınanır.
Derleme için 30 saniye, çekirdek duruşlarını gözleyen alt süreç için 13
saniye üst sınırı vardır. Bu alt süreçte de QEMU alarmı 10 saniyedir.

### Yerleşik görevler

Her satırda A ve B ayrı adres alanlarında çalışır. A durduktan sonra B
özel sayacını 1’den 2’ye yükseltip çıkar. `RECLAIM 14 ISOLATION OK` sekiz kez
görülür. Her hatanın hem türü hem de oluştuğu komut denetlenir. PF sayfa
hatasını, GP ayrıcalık ihlalini gösterir.

| Denenen | Beklenen | Gözlenen | Bozma ve yakalama |
| --- | --- | --- | --- |
| Kullanıcı koduna yazma | Salt okunur kod | PF 7, WRITE RX | RWX kodda `0xe407` |
| Ayırıcı kayıtlarına yazma | Çekirdek belleği değişmez | PF 7, KERNEL WRITE | Kullanıcı izni verilince `0xe407` |
| Ayırıcı kayıtlarını okuma | Erişim reddi | PF 5, KERNEL READ | Kullanıcı izni verilince `0xe407` |
| Veri sayfasını çalıştırma | NX hatası | PF 21, NX DATA | NX silinince `0xe407` |
| Alt sınırdan yığına itme | Eşlenmeyen alt sayfa | PF 6, GUARD LOW | Alt komşu eşlenince `0xe407` |
| Üst sınırın ilk baytına yazma | Eşlenmeyen üst sayfa | PF 6, GUARD HIGH | Üst komşu eşlenince `0xe407` |
| Yığını çalıştırma | NX hatası | PF 21, NX STACK | NX silinince `0xe407` |
| Kullanıcıdan CLI | Kesmeleri kapatma yetkisi yok | GP 0, CLI | IOPL 3 verilince `0xe407` |
| İlk giriş ve ayrıcalık dönüşü | Başlangıç yazmaçları temiz, dönüşler aynı | 15 yazmaç ve beş alan eşleşti | Son anda değişen R15, `changed R15` |
| Aynı sanal veri adresi | Farklı fiziksel sayfalar | A=42 ve B=1, sonra B=2 | Ortak sayfa `0xe407` |
| Kirli çerçeve iadesi ve yeniden ayırma | Eski desen okunur, ardından sıfır | Her çiftte 14 çerçeve denetlendi | Deseni veya silmeyi kaldırmak `0xe405` |
| İlk çiftte yalnız B’nin üst yığın sınırı | Her kuruluşta iki koruma kapalı | 16 adres alanı doğru | Geçici eşleme `Pair 1 B: bad high guard at creation` ile reddedildi |
| İlk çiftin iki veri çerçevesi | İade anında sıfır | İki çerçeve de temiz | İkisinde de `0x5a` bırakılınca `Nonzero at release` A ve B’yi bildirdi |
| Görevden geri alma | Bir iade geçer, ikincisi reddedilir | 112 iade ve 112 ret doğrulandı | Eksik iade `0xe406`, ikinci iadeye izin `0xe302` |

### Çekirdek ve derleme

Aşağıdaki duruş deneyleri geçici ikilide, IDT kurulduktan sonra çalışır.
İşlemci `idle` konumunda, IF ve DF temiz, HLT etkin olmalıdır. Hatalı
işlemin başarıyla devam etmesi için ayrı bir başarısızlık kodu ayrıldı.
Duruşlar GDB gerektirmez. QMP, kesme izi ve COM1 ayrı ayrı doğrulanır.

| Denenen | Beklenen | Gözlenen | Bozma ve yakalama |
| --- | --- | --- | --- |
| Çekirdekten `.text` ve `.rodata` yazma | İki yazma da reddedilir | PF 3, `0xe10e` | Kod veya sabit veri yazılabilir olunca ya da WP kapanınca `0xe5ff` |
| Çekirdek yığınının iki sınırı | İki komşu da kapalı | PF 2, `0xe10e` | İlgili koruma kaldırılınca `0xe5ff` |
| Yığın taşmasıyla ikinci hata | Acil IST1 yığınında duruş | Vektör 8, `0xe108` ve beklenen RSP | Alt koruma kaldırılınca `0xe5ff` |
| Geçersiz çekirdek komutu | Bozuk bağlama dönülmez | Vektör 6, `0xe106` | Zorla devam edilince `0xe5ff` |
| Geçersiz, hizasız, ayrılmış, çift iade | Tümü reddedilir | Tükenme ve yeniden kullanım geçti | Denetim kaldırılınca `0xe302` veya `test_pages` hatası |
| Adres sonu, kayıt çarpımı, sıra indisi | Sınırda kabul, taşmada ret | `test_limits` geçti, taşan Multiboot kaydı `0xe301` | Üç sınır denetimi tek tek kaldırılınca doğrulama hatası |
| IRQ sayacı en yüksek değerde | Artmadan durur | `0xe120` ve sayaç değişmedi | Aynı duruş koduna rağmen sıfıra sarma yakalandı |
| COM1 çıktı sınırı | Yalnız tanımlı satırlar | Normalde 840 veya 841 bayt, adres yok | Ek adres satırı `non-public output withheld` |
| GCC yığın denetimi | Bozuk koruma değeriyle durur | `0xe501`, yalnız AVIS | Korumasız sürümün normal bitişi reddedildi |
| GCC seçeneklerinin sırası | İki nesnede de yığın çatışma koruması etkin | İkisi de `[enabled]` | Sona `-fno-stack-clash-protection` eklenince ikisi de `[disabled]` ve test başarısız |

`make security-test` önce `make -Bn` ile iki derleme komutunu alır.
Her komutta seçeneklerin sırası korunur ve çıktı `/dev/null` konumuna
yönlendirilir. GCC’nin `-Q --help=common --help=target` yanıtında
`-fstack-protector-all`, `-fstack-clash-protection`, `-mgeneral-regs-only`
etkin, `-mred-zone` kapalı ve yığın koruma türü `global` olmalıdır.
`-fno-strict-overflow` etkisi hem `-fwrapv` hem `-fwrapv-pointer` ile
denetlenir. Eksik yanıt reddedilir. C ve Goose işlevlerindeki koruma
kodu son ikilide `objdump` ile ayrıca incelenir.

Seri kanalda yalnız sabit olaylar
ve sınanmış sayaçlar vardır. Denetleyici 1.024 baytı aşan veya izin listesi
dışındaki günlüğü ekrana basmaz. QMP/GDB ve ayrıntılı test tanıları güvenilen
ana makineye aittir. Son olarak 51 satırın sırası, durumları, bağlantıları
ve aşama sınırları kontrol edilir. Bir madde kaldırıldığında liste reddedilir.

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
  görevinde ayrı ayrı sınanır. Harici programlar `app-test` ile tek tek çalıştırılır.
- `make boot-test` QEMU/TCG üzerinde çalışır. Gerçek donanım, hız ve kaynak
  karşılaştırması bu testin kapsamı dışındadır.
- Üçüncü bir segment (örneğin salt-okunur veri) eklenirse `count == 2` kontrolü
  bilinçli olarak kırılır; testin ve bağlayıcı betiğinin birlikte güncellenmesi
  gerekir.

## `make app-test` · Aşama 2 ve Aşama 3’e giriş

`make test` içindeki yedinci hedef, [örnek programı](../tests/progs/hello-static.S)
ve yardımcı sınama programlarını yeniden üretir. İkililer `build/` altındadır.
Linux üzerinde güvenilen yerel `hello-static`, aynı kaynaktan üretilen
`hello-exit170` ve statik glibc ile bağlanan `hello-libc` çalıştırılır. Her denemede Linux’ta kullanılan dosya
değiştirilmeden QEMU’ya iletilir.

```sh
make build/hello-static build/hello-exit170
# Makefile içinde v1 için kullanılan komut
gcc -nostdlib -static -s -no-pie -Wl,--build-id=none,-z,noexecstack tests/progs/hello-static.S -o build/hello-static
sha256sum build/hello-static build/hello-exit170
make app-test
```

Sınanan araçlarla iki dosya da 8.616 bayttır. v1’in SHA-256 özeti
`17e93fd9f3f0b0626bc76b22555b9deee0abc06ad6d182af58ff33d4643c4bbb`.
`-DEXIT170` ile üretilen ayrı sınama ikilisinin SHA-256 özeti
`096a27a9bcb26664c1c23048f90ea72727c3819561eed7e8d8e507d9af23a969`.
`-s` geçici nesne adlarının simge tablosuyla ikiliye girmesini önler.

| Denenen | Linux | Avis |
| --- | --- | --- |
| `hello-static` v1 | `4d657268616261`, çıkış 0 | Aynı 7 bayt, çıkış 0, iki ardışık yükleme |
| `hello-static 42` | `4d657268616261`, çıkış 42 | Aynı 7 bayt, çıkış 42, iki ardışık yükleme |
| `hello-exit170` | `4d657268616261`, çıkış 170 | Aynı 7 bayt, çıkış 170, iki ardışık yükleme |

[Karşılaştırıcı](../tests/apps.py) 128 MiB ve yukarıdaki sabit profilde
`-initrd build/hello-static,build/hello-static -append avis-run` kullanır.
İkinci koşuda `-append 'avis-run 42'` seçilir. Üçüncü koşuda iki modül de
`build/hello-exit170` olur ve ek argüman verilmez. GDB, uygulama kesme
noktalarını ancak ilk `avis_load` girişinden itibaren kurar; böylece Aşama 1 açılış
testinin kendi zamanlayıcı denetimleri değişmez. Çekirdek günlüğündeki
`APP BEGIN` ve `APP EXIT` satırları uygulama baytlarından ayrı denetlenir.
`Merhaba` sonunda satır sonu yoktur. Linux'ta standart hata boş olmalıdır.
Avis’te 1 ve 2 aynı seri porta gider. Çıkış kodu QEMU sürecinden alınmaz.
Her iki yüklemede de Linux çıkışı, GDB’nin `exit` girişinde okuduğu RDI’nin
düşük sekiz biti ve seri kayıttaki `APP EXIT` değeri aynı olmalıdır.

GDB her `app_run` girişinde denetimi sıfırlar. Her `wrmsr` komutunda
ECX’ten hedefi, EDX:EAX’tan işlemciye verilen 64 biti okur. STAR’ın tamamı
`0x0010000800000000`, LSTAR sınanan ikilideki `app_syscall` adresi,
FMASK `0x47700` ve EFER.SCE biti 1 olmalıdır. Yanlış değerde GDB konuğu
duraklatılmış halde bırakır. `app_resume` girişinde dört yazmadan biri
eksikse kullanıcıya geçiş de reddedilir. Her süreç bitiminde (`avis_release`
girişi) GDB ve son `idle` duruşunda QMP üzerinden `EFER.SCE = 0` olduğu ayrıca
doğrulanır; `avis_release` gözlem sayısı `APP BEGIN` sayısıyla eşleşmelidir. Bu ölçüm her uygulama açılışında
yapılır. Sistem çağrısı girişindeki bayraklar ve CR3 ayrıca denetlenir.

Uygulamalarda QEMU alarmı 20 saniye, GDB sınırı 15 saniyedir. Statik libc
ve heap küçültme ölçümlerinde bunlar 36 ve 30 saniyedir. Son duruşu bekleme
6 saniye, kapanış 3 saniyedir. Linux’ta libc’siz süreç 3, libc’li süreç 5,
ayrı GDB çağrı izi 15 saniyeyle sınırlıdır.
Başarı için ana yığına dönüş, CS64, HLT, RAX imzası, kapanmış geçici pencere,
temiz yığınlar, boş bekleme biti ve eksiksiz çıktı gerekir. Ayrıntılı sayfa
denetiminde her kurulu adres alanı, sayfa izinleri, dosya baytları, BSS,
hizalama boşlukları, iki yığın sınırı ve ilk yığın bağımsız modelle eşleşir.
Her çerçeve ilk iadede 4.096 sıfır bayt içermeli ve ikinci iade reddedilmelidir.
Ayrıca sistem çağrısı girişindeki 14 genel yazmaç, CR3 ve beklenen beş
dönüş alanı doğrudan `iretq` öncesindeki durumla karşılaştırılır.

| Denenen | Beklenen | Gözlem kaynağı |
| --- | --- | --- |
| [Çağrı sınırları](../tests/progs/contract.S) | −14, −22, −9, −38 ve sıfır, geçerli yazmada tam uzunluk | Gerçek RAX, COM1, bayraklar ve programın çıkış kodu |
| İki sayfada tampon, eksik ikinci sayfa, NUL, 257 bayt | Sıralı tam çıktı, hatalı tamponda hiç çıktı yok | Ham bayt eşliği |
| [Çekirdek okuma ve yazma](../tests/progs/fault.S) | Sayfa hatası 14/5 ve 14/7, sonraki program çıkışı 0 | QEMU işlemci izi, CR2 ve seri kayıt |
| Tek başına `SPIN` | 0 sistem çağrısı ve tam 100 kullanıcı zamanlayıcı kesmesi, ardından `FAULT 32 0` | GDB çağrı kaydı ve QEMU izinde yalnız uygulama aralığındaki Ring 3 kesmeleri, vektör 32 ve hata 0 |
| `SPIN` ve ardından `hello-static` | Aynı açılışta ilk görev durur, ikinci görev `Merhaba` yazar ve 0 döner | İki modüllü açılışın seri kaydı ve çekirdeğin başarı imzası |
| Yığın başlığı yok, hizasız başlangıç, başlık kopyası, 64, 256 ve 4096 sayfa, tam 16 MiB dosya | NX, doğru izinler ve içerik, çıkış 0 | Fiziksel sayfa dökümü |

`malformed` sabit `0x41564953` tohumu ve v1 dosyasından 67 örnek üretir.
Önceki 42 durumun dosya ve sayfa eşikleri yeni üst sınırlara uyarlandı.
Ret kodları 1–12 kimlik ve başlık, 13–15 tablo sınırları, 16–18 desteklenmeyen
yükleme istekleri, 19 boş veya tekrarlı TLS, 20–26 boyut, adres ve hizalama, 27–30 izin, çakışma ve
sayfa bütçesi, 31–32 çalıştırılabilir yük ve giriş, 33 dosya ve 34 kuruluş çerçevesi
sınırıdır. 36–40 TLS boyu, dosya, adres, hiza ve kapsayan yükü sınar.
41–43 RELRO aralığı, tekrarı ve yazılabilir bir yükte olma koşuludur.
Ayrıca dört ayrı modül tanımlayıcısı (pencere, RAM, aşırı son, ters aralık)
44 ve 64 baytlık dosya adı 45 ile reddedilir. Bunlar 67 dosyaya dahil değildir.
63 önceki örneğe büyük W+X, taşan sanal son adres, fazla BSS ve taşan
dosya aralığı eklenir. 16 MiB + 1 bayt ayrıca dosya sınırını sınar.
Her satır dosya adını, beklenen ve ölçülen hatayı yazar. Aynı açılıştaki
ikinci modülün çalışması zorunludur.

[Bozma sınaması](../tests/test_apps.py) 182 geçici kopyada birer kontrolü
değiştirir. [Tam boy görüntü](../tests/size_limits.py) 4096 yük sayfasını,
9'ar modül ve kuruluş tablosunu ve 208 çalışma sayfasını GDB ile okur.
Son yaprak ve pencere izinleri, NX, fiziksel ayrıklık ve iade denetlenir.
İlk yedi hedef 269 ayrı bozma içerir (39 açılış, 12 bellek, 31 güvenlik,
182 uygulama ve 5 pencere ve sayfa izni). Tekrarlar ve 67 bozuk ELF bu
toplama eklenmez.

| Bozma | Beklenen tanı |
| --- | --- |
| STAR üst alanı `0x0018`, ikinci yüklemede STAR yazımının atlanması | Sırasıyla yanlış STAR ve eksik MSR yazımı |
| LSTAR hedefi bir bayt ileride, girişte EFER.SCE kapalı, çıkışta EFER.SCE temizliğinin atlanması | Girişte ilgili MSR yazımında, çıkışta `avis_release` girişinde (`EFER.SCE not cleared at avis_release: 0xd01`) reddedilir |
| FMASK `0x47500` | Aynı bozuk ikili 20 kez başlatılır. Her seferinde `expected 0x47700 got 0x47500 WRMSR FMASK` ve çıkış 1 gerekir. Genel duruş kabul edilmez. |
| `exit7` | Linux ve RDI 170 iken seri kayıtta 42 |
| `SPIN` bütçesi 9, 99 veya 101; döngüden önce tek `write(1, 0, 0)` çağrısı | Bütçe bozmalarında beklenen 100 ve ölçülen kesme sayısı; çağrı eklemesinde `SPIN expected 0 syscalls got 1` |

Uygulama bozmalarında her derlemenin sınırı 30, alt test sınırı 25 saniyedir.
`reference` ve `shrink` alt testlerinin sınırı 45 saniyedir. Yalnız beklenen neden ve
çıkış 1 kabul edilir. Zaman aşımı ya da derleme hatası başarı sayılmaz.
Değişiklik geri alındıktan sonra aynı sınama 0 vermelidir. Olağan kopyalarda
geri kurulan çıktı (`avis-kernel`, `spin-syscall` denemesinde `build/SPIN`) asıl ikiliyle de karşılaştırılır. Dört özel kopyada
karşılaştırmanın her iki yanında da aynı ek uyaran tutulur. İkisinde
`write` sırasında iki ek PIT kesmesi beklenir. Kalan ikisinde yükleme öncesi
yığının son baytı veya büyüme öncesi yeni heap sayfasının ilk baytı kirletilir. Bu eklemeler teslim ikilisinde yoktur.

### Aşama 3’e giriş · Statik glibc 2.44

[Kaynak](../tests/progs/hello-libc.c) doğrudan `puts` ve `strcmp` kullanır.
Aşağıdaki komutlar `make app-test` içinde üretilen programı ve izlerini
ayrıca incelemek içindir. Günlükte adresler yalnız ölçüm araçlarınca yazılır.

```sh
make build/hello-libc
gcc -static -O1 -no-pie -fno-pie -Wl,--build-id=none tests/progs/hello-libc.c -o build/hello-libc
readelf -hW -lW build/hello-libc
sha256sum build/hello-libc
LC_ALL=C DEBUGINFOD_URLS= gdb -nx -q -batch -x tests/linux.gdb --args build/hello-libc
LC_ALL=C DEBUGINFOD_URLS= gdb -nx -q -batch -x tests/linux.gdb --args build/hello-libc 42
```

[Karşılaştırıcı](../tests/libc.py) her senaryoda aynı dosyayı Linux’ta
çalıştırır ve ardından iki kez `-initrd build/hello-libc,build/hello-libc`
ile aynı açılışta yükler. [Uyumluluk defteri](COMPATIBILITY.md) ikili
boyutunu ve özetini kaydeder. Linux’ta stdout ve stderr ayrı yakalanır.
Avis’te seri veri ve `write` tanıtıcısı birlikte denetlenir. Çağrı izinde
yalnız 1’e sekiz bayt yazılır ve 2’ye yazma yoktur.

| Denenen | Beklenen | Gözlenen |
| --- | --- | --- |
| `hello-libc` | Linux ve Avis aynı, boş stderr | `4d6572686162610a`, boş stderr, çıkış 0 |
| `hello-libc 42` | Linux ve Avis aynı, boş stderr | `4d6572686162610a`, boş stderr, çıkış 42 |
| Modül | RAM, çekirdek sonrasında, son ≤ 36 MiB, geçici RO/NX | İlk dosya `0x1ac000..0x27d258`, ikincisi `0x27e000..0x34f258`. Sonlar hariç |
| Başlangıç | 16 bayt hizalı RSP, iki koruma sayfası, okunabilir auxv işaretçileri | 193 yük ve 16 yığın sayfası, beş tablo, başlangıçta 214 çerçeve |
| TLS ve RELRO | Başlangıç verisi doğru, `.tbss` sıfır, daralan izinler | FS kurulurken 24 sıfır bayt, `readlinkat` girişinde 56 şablon baytı, çıkışta dört RO/NX sayfa |
| `brk` | İlk boş sayfa kapalı, heap RW/NX, çıkışta tam iade | 34 ek sayfa, toplam 248 çerçeve her yüklemede silinir ve ikinci iade reddedilir |
| [Çağrı deneyi](../tests/progs/libc-contract.S) | Tampon, izin, FS, kimlik, liste, yol, kısa/sınırlı rastgele veri ve sınır hataları doğru | İki küçültmede 64’er sayfa sıfırlandı, son bayta 1 baytlık `getrandom` `1` döndü. `exit_group(426)` ile 170, ardından sağlam program 0 |
| [`brk` üst sınırı](../tests/progs/brk-limit.S) | `LOAD_END` sınırında 1 baytlık büyüme reddedilir | Eski son korunur, 25 çerçeve iade edilir, sonraki program 0 |
| [Yalıtım](../tests/progs/fault.S) | CR2 ve hata kodu eşleşir, sonraki program sürer | Heap üstü, küçültme ve iki yığın sınırı 14/6, RO yazımı 14/7, heap ve daraltılmış kod yürütme 14/21. Sonraki süreç 0 |
| [FP deneyi](../tests/progs/fp.S) | Temiz başlangıç, çağrı ve PIT boyunca aynı desen, çıkışta çekirdek `MXCSR` dönüşü | İki yüklemede sekiz x87 değeri, XMM0..15, CW ve MXCSR dahil 416 bayt eşit, `avis_release` girişinde çekirdek `MXCSR=0x3f80` korunur |

[Linux izi](../tests/linux.gdb) `execve` sonrasını kaydeder. Giriş ve çıkış
çiftleriyle birlikte 17 çağrı beklenir. Son `exit_group` dönmez.
Avis’te karakter aygıtı nedeniyle ek `ioctl` görülür. Ham seri çıkıştaki `ioctl` ENOTTY verir.
`rseq` kaydedilir ve `readlinkat` 11 baytlık `/hello-libc` yolunu döndürür. `getrandom` ENOSYS denemesinde
glibc `clock_gettime` çağrısını yineleyip süre sınırına ulaştı. Bu yüzden
0..16 baytlık istekler desteklenir. RDRAND arızasında EAGAIN döner.

Statik glibc arşivi AVX dahil farklı işlemciler için alternatifler taşır.
Bu nedenle ikilinin tümü için SSE2 sınırı ileri sürülmez. Gerçek konuk
koşusunda `-cpu qemu64,+rdrand,+smep,+smap,-sse3,-ssse3,-sse4.1,-sse4.2,-avx,-avx2,-xsave`
seçilir. QEMU `-d int,in_asm` izindeki kullanıcı bloklarında XMM komutları
izin listesiyle karşılaştırılır, AVX ve YMM/ZMM reddedilir. Çekirdek,
`fp` ve `libc-contract` ayrıca `objdump` ile sınanır. Çekirdek kaydı
512 bayttır. FP deneyi ilk 416 baytı hem `write` sonrasında hem kesme
alan döngü sonrasında karşılaştırır. `fp.S` içindeki `.file` bildirimi
sabit kaynak adını kaydeder. Böylece `wait_start` ve `wait_end` simgeleri
ölçüm için korunurken GCC’nin geçici dosya adı ikiliye girmez.

108 yeni uygulama bozması yük ve çerçeve sınırlarını, TLS ve RELRO’yu,
pencereleri, yığın ve auxv’yi, çağrı sonuçlarını, FS ve FP saklamayı,
heap temizliğini ve erişim izinlerini kapsar. Her satırda beklenen ve
gözlenen alt test sonuçları `1 -> 0` olmalıdır. FMASK tekrarları bir
bozma sayılır. Referans libc, derleyici veya makine profili değiştiğinde
iz ve bütçe tekrar ölçülmelidir.

## Paket 1 · AVFS

`make read-test` derlemede `gcc -static -O1 -no-pie -fno-pie -Wl,--build-id=none`
ve ham istemci için Makefile PROGFLAGS kullanır. [Koşucu](../tests/fileio.py)
aynı veriyi build/reference ve build/root.avfs içine yazar. GDB, konukta
her write girişinin fd ve uzunluğunu yakalar. COM1 baytları bu kayıtlara göre
ayrılır. REAP ve çıkıştan sonra fazladan bayta izin verilmez.
Linux için build/reference içinde `gdb -nx -q -batch -x ../../tests/linux.gdb --args ../hello-read line`
çalıştırılır. Ham istemcide Linux NOFILE sınırı 32 yapılır.
Statik başlangıç yukarıdaki 14 çağrıyla aynıdır.

| Numara | Çağrı ve argüman | Linux dönüşü | Test |
| --- | --- | --- | --- |
| 257 | openat(-100,line,0) / unknown | 3 / -2 | hello-read |
| 0 | read(3,buf,4096) | 8 ardından 0 | hello-read |
| 1 | write(1,buf,8) / write(2,hata,7) | 8 / 7 | hello-read |
| 3 | close(3) ardından tekrar | 0 / -9 | read-contract |
| 5 | fstat(3,alan) / salt okunur hedef | 0 / -14 | read-contract |
| 8 | lseek(3,-2,END) / (-1,SET) | 6 / -22 | read-contract |
| 60 / 231 | exit(0) / exit_group(0 veya 1) | dönmez | ham / C |

| Denenen | Beklenen | Gözlenen |
| --- | --- | --- |
| empty, line, plain, binary | 0, 8, 10, 65.536 bayt, stderr boş ve kod 0 | İki yüklemede de eşit, tohum 0x41564953 |
| alias, dir/../line | Merhaba ve LF | İki kez 8 bayt |
| unknown, dir, line/x, loop, 256 bayt | stderr hata=2/21/20/40/36 ve LF, kod 1 | Her biri iki kez eşit, unknown ardından hello-static 0 |
| read-contract | çıkış 0 | Linux ortak alt küme, Avis ayrıca mutlak yol, bayrak, ofset üst sınırı ve sayfa sonu |
| 13 senaryonun uzun yol tekrarı | 1024 baytlık yolu aynı dosyaya çözer | Aynı stdout, stderr ve dönüş kodları. 1025 baytta Avis ENAMETOOLONG verir. |
| [12 bozma](../tests/test_files.py) | Bozuk kopyada ilgili adım başarısız, özgün ikilide başarı | 12 kez 1 → 0 |

67 bozuk ELF ve 269 önceki bozma ayrı çalışır. Linux bazı bilinmeyen
bayrakları yok sayabildiği için bu vaka Avis'e özgüdür.

19 bozuk AVFS imajının 18 tanesinde AVFS REJECT, aşırı büyük modülde ELF REJECT 33 beklenir. İmza,
sürüm, tür, üst dizin, eğik çizgi, NUL, dizin boyu, bağlantı NUL,
tekrar ve sonda artık bayt için ayrı ayrı 10 bozma eklenmiştir.

[Dosya koşucusu](../tests/fileio.py) adların önüne `./` ve gerekirse
bir eğik çizgi ekleyerek yolları 1024 bayta tamamlar. İkinci ham
istemci aynı komut dizisinde `line` için 510 kez `./` kullanır.
[Ham istemci](../tests/progs/read-contract.S) 3–31 arasındaki her tanıtıcıyı
sırayla alır. Konsolla birlikte 32 yuva dolunca sonraki openat çağrısı
EMFILE döner. `table` son geçerli yuvayı, `EMFILE` taşma sonucunu ve
`path` yol uzunluğu hatasını sınar. [Büyük AVFS](../tests/volumes.py)
32 kayıt ve 4 MiB ile açılır. 33 kayıt, 4 MiB + 1 bayt ve fiziksel sonu
40 MiB üstündeki modül için üç ayrı bozma bulunur.

## Paket 2 · Linux izleri

17 Aralık'ta `gdb -nx -q -batch -x tests/linux.gdb --args build/mmap-test`
ile ölçülen ilk eşleme 16 MiB. Önceki sürümün ayrı tablosu aşağıdadır.

| Numara | Argüman | Linux sonucu | Program |
| --- | --- | --- | --- |
| 9 mmap | 0, 16 MiB, 3, 0x22, -1, 0 | 0x7fb5a1a00000 | mmap-test |
| 10 mprotect | adres, 16 MiB, 1 | 0 | mmap-test |
| 11 munmap | adres, 16 MiB | 0 | mmap-test |
| 9 ve 11 | 4096, ardından malloc için 0x101000 | 1000 çift ve son çift başarılı | mmap-test |
| 257,5,9,3,1,11 | line, fd=3, 8 bayt, PROT_READ, MAP_PRIVATE | 3, 0, adres, 0, 8, 0 | mmap-file |
| 9,10,11,1 | 0x20000000, üç sayfa ve orta sayfayı değiştirme | NOREPLACE −17, PROT_NONE write −14 | mmap-contract |

`mremap` gözlenmedi. Ham istemcinin ek argümanı yalnız Avis sınırlarını dener.

[Bellek koşucusu](../tests/vm.py) için `make mmap-test` kullanılır.
Denenen 16 MiB, 1000 döngü, 257 sayfalık malloc ve dosya eşleme
beklendiği gibi iki kez çalıştı. Çıkışta kullanılan çerçeve 0 oldu.
PROT_NONE okuması 14/4 hatasıyla yalnız o işi durdurdu. Sonraki iş 0 döndü.
16 ayrı bozmanın biri CR3 yazımını makine kodundan denetler.
`budget` 16.777.217 baytın ENOMEM ile reddini, `first-fit` ilk uygun
aralığın seçilmesini denetler. Her veri baytı yazılıp koruma değişiminden
sonra okunur. Çıkışta 4096 yaprakla birlikte geçici tablolar da bırakılır.
Diğerleri ham programın numaralı çıkış adımını denetler.

## Paket 3 · Linux süreç izleri

| Numara ve ad | Argüman | Dönüş | Program |
| --- | --- | --- | --- |
| 39 getpid | yok | ebeveyn PID | fork-tree |
| 14 rt_sigprocmask | BLOCK ve SETMASK, 8 bayt | 0 | fork-tree, fork-fault |
| 56 clone | 0x1200011, çocuk TID işaretçisi | çocuk PID | üçü |
| 59 execve | absent | −2 | exec-test |
| 61 wait4 | çocuk PID, durum, 0, NULL | çocuk PID | üçü |

GDB başlangıçtan sonra ana süreci izledi. Bu glibc çalışmasında clone3
görülmedi. İlk çocuk için ek izler alttaki yazmaç tablosuna ve kanıt arşivine eklendi.

### Süreç kimliği ve aile ömrü

[Koşucu](../tests/processes.py) Linux PID'lerini ayrı doğrular. Avis'in
iki çıktısı da aynı beklenen bayt dizisine eşit olmalıdır. Konuk PID'leri
sıralanmaz, jokerle değiştirilmez. [fork-tree](../tests/progs/fork-tree.c)
her çocuğu belirli sırada bekler ve fork sonucunu basar.

```text
child 0 pid 2
child 1 pid 3
child 2 pid 4
10 11 12
```

[adopt](../tests/progs/adopt.c) ebeveyn çıkana dek bekler. PPID 0
gördükten sonra PID 3'ü başlatır ve 17 ile çıktığını doğrular.
GDB sırasıyla 23, 17, 0 çıkışlarını iki kez okumalıdır. Sonuç
`pid 2 alive` ve kök kodu 23'tür. `reparent` ve `ordered-pid` denetimleri
yanlış ebeveyn ve yanlış PID değerini ayrı ayrı yakalar.

## Paket 4 · Linux disk izi

| Program | Çağrı, argüman | Linux dönüşü |
| --- | --- | --- |
| file-write | openat 257 O_DIRECTORY, mkdirat 258 sub 0755 | 3, 0 |
| file-write | openat 257 0xc1/0x201/0x401, write 1, ftruncate 77 uzunluk 1 | 4, 3/3/5, 0 |
| file-write | fsync 74, close 3, renameat 264, symlinkat 266 | 0 |
| file-write | readlinkat 267 link, unlinkat 263 link ve sub | 4, 0, 0 |
| file-write | openat 257 data, read 0, write 1, close 3 | 4, 8, 8, 0 |

## Paket 5 · Linux ağ izi

| Program | Çağrı, argüman | Linux dönüşü |
| --- | --- | --- |
| net-echo | 41 socket AF_INET 1/2, 49 bind 127.0.0.1 port 0, 51 getsockname | 3, 0, 0 |
| net-contract | 41 socket, 3 close ve yeniden close, 100 tur | fd 3, 0, −9 |
| net-contract | 49 bind 127.0.0.1 port 0, 51 getsockname, 50 listen 1 | 0, 0, 0 |
| net-contract | 50 tur, 41 socket, 42 connect, 43 accept, 1 write, 0 read, 3 close, 0 read, 3 close | 4, 0, 5, 1, 1, 0, 0, 0 |
| net-echo | 50 listen 2, 43 accept NULL | 0, 4 |
| net-echo | 45 recvfrom, 44 sendto, 4 bayt, 3 close | 4, 4, 0 |
| net-http | 41 socket AF_INET 1, 42 connect 127.0.0.1 | 3, 0 veya −111 |
| net-http | 1 write GET, 0 read başlık, 0 read gövde, 1 write stdout | 35, 1, en çok 4096, okunan sayı |
| net-udp | 41 socket AF_INET 2, 42 connect, 1 write, 0 read, 1 write, 3 close | 3, 0, 9, 9, 9, 0 |

## Paket 6 · Dinamik ELF

| Program | Linux numarası ve argüman | Sonuç |
| --- | --- | --- |
| hello-dyn, hello-math | 262 newfstatat AT_FDCWD, 257 openat O_CLOEXEC, 5 fstat, 3 close | Yol aramasında −2 veya 0, fd 3, 0, 0 |
| ikisi | 9 mmap 0x27d8f, 21 access R_OK, 0 read 1024 | Adres, −2, 1024 |
| ikisi | 9 mmap libc 0x222b50, 0x802 ve sabit parçalar 0x812 | Adresler |
| hello-math | 9 mmap libm 0x136148, 0x802 | Adres |
| ikisi | 10 mprotect, 158 arch_prctl, 218 set_tid_address, 273 set_robust_list, 334 rseq | 0, 0, TID, 0, 0 |
| ikisi | 318 getrandom, 302 prlimit64, 12 brk, 1 write, 231 exit_group | 16 ve 8, 0, adres, sırasıyla 8 ve 7, dönmez |

Ek konuk izinde GDB ile sistem çağrısı girişindeki yazmaçlar ve
dönüşteki RAX okundu. Arşivdeki `avis-iz.tsv` iki yüklemede de hello-dyn
için 30, hello-math için 41, eksik kitaplık için 8 çağrı içerir. İlk
newfstatat konukta −2, Linux'ta 0 döndü. Konuğun access denemesi −2,
Bu eski izde rseq ve ioctl çağrıları −38 verdi. Bu örneklerde yükleyici veya libc
diğer yoldan devam etti. Çağrı dizilerinin eşitliği iddia edilmiyor.

İlk Linux çağrısı 262. `make dynamic-probe`, `avis-run dyn` kipinde
ilk yorumlayıcı komutunda yığını okur, çıkışları ve iki yüklemeyi
karşılaştırır. Yalnız statik kipte ET_DYN için ret 7 korunur. Eksik
libX.zz.6 için Linux ve Avis stderr üzerindeki writev metniyle 127 döner.
Yorumlayıcıda bulunamayan yol 46, izin 47, şema 48, uzun yol 49 ve
bütçe 50 kodu üretir. [On iki girdi](../tests/dynamic.py) sonrasında
aynı açılışta iyi program aranır. İç içe PT_INTERP için GNU_STACK alanı
değiştirilir, böylece DYNAMIC kaybı aynı sonucu gizleyemez.

Arch Linux x86-64 glibc `2.44+r95+ga19add984c22-1` paketinin yerel
dosyaları yalnız deneme için `build/dyn.avfs` içine alınır. `pacman -Qi glibc`
paket lisanslarını GPL-2.0-or-later ve LGPL-2.1-or-later olarak bildirir.
Sürüm veya özet değişirse aynı sonuç varsayılmaz. İkililer kaynak
teslimine eklenmez.

| Dosya | Bayt | SHA-256 |
| --- | ---: | --- |
| `/lib64/ld-linux-x86-64.so.2` | 263152 | `2dcb0d5e2c3809af1b4dc9ed311d67d6d6541ace2519b36434797d2f20c14cb5` |
| `/usr/lib/libc.so.6` | 2215072 | `79e49ff45c40ad03f95b220a70eb80acf61f04b230711f8a94cec2db0dfe7b13` |
| `/usr/lib/libm.so.6` | 1268336 | `c4ffbff821afaa0fdf871390db8b4e7dfed32a3f35b4fb5f66855009476971e8` |

### Taban değişimi ve dinamik yürütme

`make dynamic-probe` QEMU'da `-cpu qemu64,+rdrand,+smep,+smap` ile aynı PIE'yi
ayrı açılışlarda çalıştırır. GDB ilk kullanıcı dönüşünde AT_PHDR, AT_BASE,
AT_ENTRY ve AT_RANDOM dahil yardımcı vektörü okur. En çok dört açılış
içinde hem program hem yorumlayıcı için iki farklı taban ve aynı çıktı
gerekir. Sabit tabanlı kopya geçemez. Saat kaynaklı geri dönüş yolu
için farklılık garantisi yoktur. [dyn-fork](../tests/progs/dyn-fork.c)
normal `avis-run fs arg` ile önce ENOEXEC bekler. Çocuk hello-dyn
programına geçip 42 ile çıkar. Ebeveyn sonucu doğrulayıp `parent` yazar.
Bağımsız iki yüklemede de `Merhaba`, ardından `parent` ve son kod 0 aranır.

## Paket 7 · Linux giriş izi

| Program | Çağrı ve argüman | Sonuç |
| --- | --- | --- |
| hw-input | 0 read fd 0, 80 bayt | 8 |
| hw-input | 1 write fd 1, merhaba ve LF | 8 |
| hw-input | 231 exit_group 0 | dönmez |

[BIOS sınaması](../tests/hardware.py) `make iso` ile üretilen sanal CD'yi
`-cdrom build/avis.iso -boot d` ile açar. QEMU'ya doğrudan çekirdek verilmez.
COM1 başlangıcı AVIS, uygulama çıktısı Merhaba, VGA karakter ve renkleri,
boşta işlemci durumu ve RAX 0x41564953 kontrol edilir. Kalıp yeniden
üretilerek baytları karşılaştırılır. Çekirdek ve modülün toplamı 193 sektör
olduğunda yazıcının 192 sınırı sınanır. ATA aktarımı için [ayrı denetim](../tests/hardware.py)
IDENTIFY yanıtındaki LBA desteğini, sektör uzunluğunu, alt ve üst kapasite sınırlarını ve gerçek aktarım aralığını sınar. Fiziksel aygıt denenmedi.

### Paket 8 Linux başlangıç izi

| İkili | İlk çalıştırmanın dosya ve süreç çağrıları | Gözlem |
| --- | --- | --- |
| `avis-appimage image` | 257 0 3 39 258 257 258 257 (257 1 3)×3 266 14 56 14 61 263×4 3 263 3 263 | İlk sürümde 4795 bayt, 322 + 5 + 129 yazma, çocuk 0, 6 silme |
| `AppRun 42` | 1×6 60 | Merhaba, APPDIR, 42 ve çıkış 42 |

`tests/linux.gdb` ana süreci izler. Başlangıçtaki execve hariç ham bağımsız değişkenler ve dönüşler kanıt arşivindedir.

### Ek süreç ve disk izleri

| Program | Çağrı ve argüman | Linux sonucu |
| --- | --- | --- |
| clone-contract | openat 257 note 0x80000 ve 0, execve 59 geçersiz argv, fork 57, wait4 61, close 3 | 3 ve 4, −14, çocuk PID, aynı PID, 0 |
| disk-contract | umask 95 0077 ve 0022, fstat 5, getuid 102, geteuid 107, getgid 104, getegid 108 | önceki 0022 ve 0077, 0, dört kimlik 1000 |
| disk-contract | openat 257 O_TRUNC, fstat 5, ftruncate 77 (4,1) ve (4,3), lseek 8 (4,0,0), read 0 (4,buf,3) | 4, 0, 0, 0, 0, üç bayt 58 00 00 |
| disk-contract | openat 257, write 1, ftruncate 77 −1, symlinkat 266, unlinkat 263 | −17/−20/−2/−21/−40/−36, −9/−14, −22, 0, 0 |

Dizin `build/disk-ref` olur. Linux ek argümanla konuk kota sınamalarını atlar.
`clone-contract` için boş `build/clone-ref` içinde note içeriği text, bad içeriği no ve modu 0755 olur.

## Ek hedefleri tekrarlama

[Makefile](../Makefile) aynı ikiliyi Linux’ta ve QEMU’da kullanır. Yeni C
referansları için `gcc -static -O1 -no-pie -fno-pie -Wl,--build-id=none`,
ham Assembly için `gcc -nostdlib -static -s -no-pie -Wl,--build-id=none,-z,noexecstack`
kullanılır. Girdi `tests/progs/<ad>.c` veya `tests/progs/<ad>.S`, çıktı
`-o build/<ad>` olur. Dinamik örnekler `gcc -O1` ve matematik için ek
`-lm` kullanır. [Çalıştırıcı](../tests/appimage/avis-appimage.c) statik C
bayraklarına `-Werror -Wall -Wextra` ekler. AppRun için `gcc -c tests/appimage/AppRun.S -o build/AppRun.o`,
`objcopy -j .text -O binary build/AppRun.o build/app-code` ve
`python3 -B tests/appimage/make_fixture.py` çalışır. [Üretici](../tests/appimage/make_fixture.py)
kendi sınama dosyasını ve 376 baytlık ELF’i oluşturur.

[QMP koşucusu](../tests/guest.py) için ortak seçenekler
`-machine pc-i440fx-11.1,accel=tcg -cpu qemu64,+rdrand,+smep,+smap -smp 1 -m 128M -nodefaults -display none -no-reboot -icount shift=5`
ve `-kernel avis-kernel -append avis-run -initrd build/program,build/program`.
Test moduna göre modüller, argümanlar ve `-icount` değeri değişir.

| Sanal saat | Kullanıldığı deneyler |
| --- | --- |
| `shift=0` | AD02 (`wide.img`), AD03, yazma kesintisi ve yeniden açılış (`private.img`), normal `avis-run fs arg` kipindeki dinamik çocuk (`dyn-fork`), `mmap-test`, `proc-contract` ve virtio-net |
| `shift=1` | Ayrı `avis-run dyn` kipindeki PIE (`-cpu qemu64,+rdrand,+smep,+smap`), `adopt`, `net-contract` ve `net-pair` |
| `shift=2` | AD01, `fork-map`, geniş AppImage örnekleri ve çıkarılan dosyaların karşılaştırılması |
| `shift=3` | `net-echo`, kapalı yerel port 42, klavye ve `rotation` zamanlama deneyi |
| `shift=4` | `rotation` zamanlama deneyi |
| `shift=5` | Varsayılan değer. `rotation` deneyinde de sınanır. |

AD01 kalıcılık deneyi `-drive file=build/disk.img,format=raw,if=ide`
kullanır. Diğer disk deneyleri aynı seçenekle `build/` altındaki geçici
imajı bağlar. AD02 için `-initrd build/disk-wide` ve yazarken
`-append "avis-run disk"`, okurken `-append "avis-run disk read"` kullanılır.
Ekran deneyleri `-vga std` ekler. Çıkışta QMP ile boşta duruş, yığın,
çerçeve tablosu, süreç deposu ve geçici eşlemeler denetlenir.
Konsol referanslarında COM1 verisinin yanında GDB ile fd ve bayt sayısı
ölçülür. [Dosya testi](../tests/fileio.py) yazma çağrılarını tek tek ayırır.
Seri başlıklar ve çekirdek çıkış kayıtları program çıktısına dahil edilmez.

| Hedef | Doğrulanan davranış | Bozma |
| --- | --- | ---: |
| [read-test](../tests/test_files.py) | 13 senaryo hem özgün hem de 1024 bayt yollarla, 19 eski ret ve üç ek AVFS sınırı | 25 |
| [mmap-test](../tests/vm.py) | 128 MiB ve 8 GiB RAM ile 16 MiB, 2×1000 döngü, koruma, ilk boşluk, 0 canlı çerçeve | 16 |
| [process-test](../tests/processes.py) | PID 2/3/4, erken çıkış, 17. süreç EAGAIN, CLOEXEC, 2×100 yürütme, doğrudan ve ertelenen kesmede sıra değişimi | 24 |
| [disk-test](../tests/disk.py) | AD01 kalıcılığı ve [AD02](../tests/wide.py), 32 nesne, 4096 bayt, diskten execve, iki geçersiz kopyada EIO ve iki dönüş yazmacı. [AD03](../tests/large.py) ile dinamik kapasite, çelişen kopyalar, geri alma ve 16 MiB ELF | 59 |
| [net-test](../tests/network.py) | 100 soket, 50 bağlantı, UDP, 2×1 MiB GET, iki eşzamanlı istek, üçüncü bağlantı reddi | 25 |
| [dynamic-probe](../tests/dynamic.py) | İki PIE 0/42 eşit, 12 ret, kitaplık hatası 127, taban değişimi ve dinamik çocuk | 17 |
| [hardware-test](../tests/hardware.py) | 4000 bayt VGA, 2×32 satır, PS/2, taşma ve El Torito açılışı, ATA sınırları | 16 |
| [appimage-test](../tests/test_package.py) | 0/42/7/132, 27+12 ret, geniş zlib ve XZ paketleri, RAM temizliği | 24 |
| [disk-tools-test](../tests/disk_tools.py) | Çevrimdışı aktarım ve durum, var olan hedef, CRC, çelişen kopyalar, bağlantı sınırı ve üç kesinti | 15 |
| [quota-test](../tests/quotas.py) | Kabul, mmap, brk, fork, execve, süre, yetim ve yeniden kullanım | 15 |
| [entropy-test](../tests/entropy.py) | RDRAND, açılış, PIE, AT_RANDOM, getrandom ve execve | 8 |
| [rights-test](../tests/rights.py) | Açık dosya ve dizin hakları, düşürme, ret, süreç geçişi ve iki ATA bekleme deneyi | 18 |
| [identity-test](../tests/identity.py) | Kullanıcı ve grup seçimi, miras, kimlik değişimi reddi ve disk sahipliği | 14 |
| [permissions-test](../tests/permissions.py) | Üç izin sınıfı, kip sorgusu ve değişikliği, kalıcılık | 13 |
| [paths-test](../tests/paths.py) | openat2 dizin sınırı, bağlantı izleme, yapı boyutu ve izin kontrolü | 15 |
| [media-test](../tests/media.py) | Salt okuma, yürütme reddi, imaj boyu, üstveri ve kurtarma | 16 |
| [aslr-test](../tests/slides.py) | Altı açılışta üç adres, sayfa izinleri, PIE ve erken retler | 3 |
| [protection-test](../tests/protection.py) | NX, SMEP ve SMAP olmadan erken ret, üç koruma hatası ve AC denetimi | 6 |
| [library-test](../tests/library.py) | Gerçek libm, ELF sınırları, koruma ve yeni taban seçimi | 16 |
| [resources-test](../tests/resources.py) | Ortak bellek, süreç sayısı, dosya ve soket yuvaları | 14 |

`make resources-test` [konuk programını](../tests/progs/resources.c) aynı ailede
350 + 350 sayfada çalıştırır. 351 + 351 için çocuk açılmaz. Üst süreç
beklerken çocuk bir sayfa daha alamaz. Çıkıştan sonra üst süreç 700 sayfayı
kullanır. 376 sayfalık çalışan bir programın 24 sayfalık başka bir programa
geçişi 399 sayfada reddedilir, 400’de kabul edilir. İki süreç yuvası ve
dört tanıtıcı sınırları `fork` ve `execve` sonrasında da sınanır. Dolu
masada başarısız oluşturma ve kısaltma sonrası AD01, AD02 ve AD03 baytları karşılaştırılır.
Her başarılı aile denemesinin ardından ikinci programın çıktısı, canlı
çerçeveler ve geçici eşlemeler denetlenir.

`make library-test` iki imajda beşer kez [dinamik konuğu](../tests/progs/dyn-map.c)
açar. Ana PIE, ld.so ve libm konumları değişmelidir. Konuk 14 geçersiz
dosyada önceki iki sayfanın içeriğini, izni düşürüp yeniden yükseltme
reddini, çocuğu ve özel RX eşlemesini sınar. Ardından hello-static çalışır.

`make protection-test` normal kullanıcı programını iki kez çalıştırır.
NX, SMEP ve SMAP eksikliği sırasıyla 0xe401, 0xe418 ve 0xe419 koduyla
sayfalama öncesi durmalıdır. CPL0 kullanıcı kodu yürütürken, veri okurken
ve yazarken 14 numaralı hata, sırasıyla 17, 1 ve 3 hata kodları, doğru
CR2 ve kapalı AC gerekir. Ayrı kopyalarda kesme girişinde ve sayaç okuması
bittiğinde AC temizliği ile normal sayaç erişimi sınanır.

`make aslr-test` [konuk programında](../tests/progs/slides.c) alt ve üst
koruma sayfalarını, sabit eşleme sınırlarını, fork ve iki execve sonucunu
sınar. QMP durdurulan işlemcinin gerçek adresini ve 512 sayfanın izinlerini
okur. Kaynak eksikse veya beş geçersiz tablo denemesinde tam hata adresi ve
kodu gerekir. Zaman aşımı başarısızlıktır. Üç taban tek tek sabitlenir.

`make media-test` [statik okuyucuyu](../tests/progs/media.c) AVFS, AD01,
AD02 ve AD03 ile sınar. Konukta hem ebeveyn hem çocuk okur. Yazma, kip,
yol, yürütme ve bellek izinlerinin ret kodları, ikinci programın çıktısı ve
diskin tüm baytları kontrol edilir. İmaj QEMU'da yazılabilir bırakılır.
Bozuk kayıt, döngü, yüksek tahsis biti, çakışan sektör, hatalı CRC,
kurtarma ve 65.602 sektör sınırının iki tarafı ayrı ayrı sınanır.

`make paths-test` [konukta](../tests/progs/paths.c) aynı adlı iki farklı
dosyanın baytlarını ayırt eder. Üst dizin adımları, mutlak ve göreli
bağlantılar, iki sayfaya yayılan açma seçenekleri ve tanıtıcı hakları
AVFS ve AD01 üzerinde sınanır. Oluşturma ve kesme istekleri sonrasında
AD01 imajı bağımsız üretilen 4096 baytla karşılaştırılır.

`make permissions-test` [konukta](../tests/progs/permissions.c) üç erişim
sınıfını sekizer kip ve sekizer istekle sınar. 192 sorgu, 72 açma ve 24
yürütme denemesinde beklenen izinler ayrı ayrı aranır. Yürütme izni olan
sekiz baytlık örneklerde ENOEXEC, izinsizlerde EACCES gerekir. AD01, AD02
ve AD03 için 0644, 0000 ve 0641 geçişinden sonra yeniden açılış ve ham
imaj karşılaştırması yapılır. AVFS, RAM dizini ve paket imajı ayrıca sınanır.

`make identity-test` [konukta](../tests/progs/identity.c) uç değerleri, gerçek
ve etkin kimlikleri, ELF başlangıç değerlerini, `fork`, başarısız ve başarılı
`execve` ile dosya oluşturma maskesini sınar. Geçersiz açılış girdilerinde
`0xe605` beklenir. Aynı AD01 imajında birinci kullanıcı 0640 ile dosya
oluşturur. İkincisi yalnız okur. Başka bir gruptaki üçüncü kullanıcı yeniden
açılışta okuyamaz. Konuk sonrasında tüm 4096 bayt karşılaştırılır.

`make rights-test` [konukta](../tests/progs/rights.c) sekiz hakkın verilmesini,
bırakılmasını, yeniden istenmesini ve hak kaybı sonrasındaki ret yollarını
sınar. Disk baytları, kullanıcı tamponu, dosya konumu ve boyutu karşılaştırılır.
AVFS üzerinde çocuğun hakları, başarısız ve başarılı `execve` ile CLOEXEC,
RAM imajında salt okuma hakkının düşürülmesi denenir. Her konuktan sonra
sağlam bir program çalışmalı, bütün çerçeve ve eşlemeler bırakılmalıdır.

[AD01 yazma deneyi](../tests/rights.py) `-icount shift=1` ile yalnız geçici
imajın yazmasını yavaşlatır (`bps_wr=4096`). Konuk `Xerhaba` içindeki ilk
baytı değiştirir. 4096 baytın tamamı beklenen imajla eşleşmelidir.
`ata-short` ortak sorgu tavanını 500.000’e indirir. `ata-timeout` ise
FLUSH sonrası hiçbir durumun hazır sayılmamasını sağlar. İkisinde de
konuk tek baytlık yazmada EIO ile 91 döndürmeli, değişiklik geri
alındığında 0 ile çıkmalıdır. İkinci deneyde GDB, son sektörün
aktarıldığını ve [PIT sınırının](ARCHITECTURE.md#ad01-ve-ide) bağımsız
sorgu sınırından önce dolduğunu da doğrular. Geçmişteki tekil AD01
ve AD02 hatalarında bu ölçümler kaydedilmedi. Ortak nedenleri kesinleşmedi.

`make rights-test` ayrıca [Assembly sınır testini](../tests/ata-window.S)
çalıştırır. `make ata-window-test` bu 24 durumu tek başına çalıştırır.
Sınama kopyasında işlemci portları yerine sabit bir zamanlayıcı ve sayılı
meşgul yanıtları kullanılır. Gerçek diske erişilmez. Okuma ve yazmada
7, 8, 9, 15, 16, 17, 32 ve 128 sektörde komut seçimi, aktarım boyutu,
işaretçi ilerlemesi ve bütçenin
yenilendiği nokta denetlenir. Aynı grupta 8.388.607 sonuçsuz sorgudan
sonra işlem tamamlanır, 8.388.608'de EIO beklenir. QEMU'daki yavaş yazma
ve zaman aşımı deneyleri ayrıca zorunludur.

**Sorgu sayısını ayrı sınamak için** depo kökünde
`make -f Makefile -f tests/ata-check.mk ata-check` çalıştırılabilir.
Yazma hızını sınırlamak, konuk işlemcinin aygıt hazır olmadan önce
kaç kez durum okuyacağını sabitlemez. [Ek deney](../tests/ata-check.mk)
önce olağan sürücüyle gecikmeli AD01 yazmasını doğrular. Sonra iki özel
imajda [Assembly kodu](../tests/ata-busy.S) son veri sektörünün hazır
yanıtını 500.000 sorgu erteler. Kısa tavanla 91, asıl tavanla 0, aynı
disk içeriği ve sonraki programın başarıyla tamamlanması beklenir.
Sınama kodu normal çekirdeğe bağlanmaz. Bu deney geçse bile
`rights-test` içindeki bir başarısızlık açık kalır.

`make entropy-test` özelliği kapalı işlemcide tam olarak `0xe402` bekler.
[Konuk](../tests/progs/entropy.S) gerçek veriyi yazdırmadan yeni örnekleri,
sayfa sınırını, eksik ikinci sayfayı, arızada tamponun korunmasını ve eski
programın çalışmaya devam ettiğini denetler. Geçici kopyalar taşıma bayrağı
kapalıyken dolu yazmaç, son denemede iyileşme, takılı üreteç, yükleme,
PIE seçimi, iki ayrı sözcükte çağrı hatası ve execve dönüşünü sınar.

Klavye deneyinde GDB her stdin okuması için bir işaret bırakır.
Bu anda sanal işlemci hâlâ durmuş olabilir. Sınayıcı tuş göndermeden
önce QMP üzerinden `query-status` yanıtında `running` değerinin doğru
olmasını da bekler. Böylece gecikmiş bir devam komutu ilk tuşun
kaybolmasına yol açmaz. Beklenen COM1 ve VGA metinleri aynen aranır.

İlk yedi hedefteki 269 deneye 353 deney eklenir. Tanımlı 622 bozmanın
555’inde geri dönüş de sınanır. Önceki 606 deneye aile kotaları için
14 ve ATA beklemesi için 2 deney eklendi. [Ayrı derleme](../tests/variants.py)
değiştirilen kopyada hedeflenen hata ile 1, geri alınca 0 ister. Disk komut
uzunluğu, nIEN, i8042 zaman aşımı ve CR3 için bağlanmış makine kodu da
okunur. AppImage denemelerinde geçici kullanıcı programı derlenir.
Bu sayı her dalın denendiği anlamına gelmez.

Ek ölçümde açık anonim sayfayla fork ve kalıcı AD01 ile fork iki
yüklemede 0 ile bitti. Kart olmadan 10.0.2.2 port 42 için connect
−101 döndü. Ek komut arşivdeki `python3 -B sinir.py` betiğidir.
`make process-test` [fork-map](../tests/progs/fork-map.c) ile yazılabilir
sayfaları, boşluğu, erişimsiz sayfayı, ortak konumu, yeniden açmayı ve
execve yolunu sınar. `make disk-test` aynı programla açık dosyanın
silinmesine karşı EBUSY sonucunu da arar.

[Zamanlama deneyi](../tests/rotation.py) [üç çocuk](../tests/progs/rotation.S)
için ayrı eşlemedeki TID'yi ve her birinin ürettiği on işareti denetler.
Her çıktı öneki için en ileri ve en geri sayacın farkı en çok 4 olmalıdır.
GDB ile `app_run`, her sistem çağrısı ve `idle` izlenirken `-icount`
için sırasıyla `shift=5`, `shift=4` ve `shift=3` denenir. `pit-turn` zaman
kesmesindeki sıra değişimini kaldırır. `deferred-turn` ayrı bir kopyada
her yazma çağrısının içinde `hold_ticks` ile iki gerçek PIT kesmesi bekler
ve yalnız ertelenen sıra değişimini kaldırır. Her iki bozmada da fark
10 olmalıdır. İkinci deneyin geri alma koşusunda aynı iki kesme korunur.
`hold_ticks` burada sistem çağrısının RCX içindeki bellek penceresi
uzunluğunu da korur. Aksi halde deney yer değiştirmeyi ölçemeden durur.
TID değişince çocuk hatası görülür. Linux'ta çıktı sırasına sınır konmaz. Bu kısa koşu,
her iş yükü için adalet kanıtı sağlamaz. İki exec-test ile tam hello-libc
imajı yan yana sığmadığında ikinci modül 44 ile reddedildi. Yalnız
exec-test çağırıcısı `-s` ile bağlandı. Güncel fs profilinde modüllerin
fiziksel sonu 40 MiB, her programın boyu en çok 16 MiB olabilir.

AD01 sahibi/grubu ve oktal izin değerleri ayrı imajlarda değiştirildi.
1000/1000 için 0400, 1001/1000 için 0040, 1001/1001 için 0004 okundu.
Aynı kimliklerle sırasıyla 0044, 0004 ve 0440 için EACCES alındı. Her
örnek iki yükleme boyunca aynı imaj baytlarını korudu. Bu matris, yalnız
konuk kimliği 1000/1000 için okuma bitlerini sınar.

[İki yerel bağlantı](../tests/progs/net-pair.c) aynı anda açık tutulur.
20 turda iki tarafa farklı veri gönderilir ve cevaplar ters sırada
işlenir. İlk çift kapandıktan sonra ikinci çiftin veri taşıdığı ve
sonunda EOF verdiği doğrulanır. Bu deneyde dış ağ kullanılmaz.

[Konsol ağ deneyleri](../tests/internet.py) `make test` dışında çalışır.
`make wired-test` ilk derlemeden sonra dış hizmet gerektirmez.
[Aynı istemci](../tests/progs/net-wired.c) giriş diskinde statik, AVFS'de
dinamik bağlı çalışır. Sunucu iki TCP ve bir UDP isteğini birlikte alana dek
yanıt vermez. Ters yanıt sırası, farklı portlar, dördüncü bağlantının reddi,
iki UDP soketi, boş ve kırpılan datagramlar, ağ izni, poll, select ve kapalı
port denetlenir. Konuktaki curl yalnızca yerel sınama sunucusuna geçici
diskteki örnek dosyayı POST ile iletir. Yanıtın ekrana ve `/dev/null`
hedefine yönlendirildiği ayrı ayrı doğrulanır.
`make internet-test` gerçek DNS ile `example.com` için HTTP
ve HTTPS üzerinden 200 ve sayfa başlığını, `expired.badssl.com` için süre
hatasını ve 60 çıkışını bekler. Dış erişim, sunucu ve güvenilir saat gerekir.
İki hedef de geçici hesapla çalışır ve ağ öncesi ile sonrası yazılan veriyi
yeniden başlatıp okur.

[Sunucu](../tests/network.py) yalnız 127.0.0.1 üzerinde geçici port
ayırır. Konuk için `-netdev user,id=lab` ve
`-device virtio-net-pci,disable-modern=on,addr=0x5,mac=52:54:00:12:34:56,romfile=,netdev=lab,rx_queue_size=256,tx_queue_size=256`
eklenir. `avis-run net PORT` ile konuk aynı yerel sunucuya 10.0.2.2
üzerinden gider. Girdi 0–255 dizisinin 4096 tekrarıdır. SHA-256
`fbbab289f7f94b25736c58be46a994c441fd02552cc6022352e3d86d2fab7c83`.
İki Linux istemcisi birlikte başlatılır. Bu büyük aktarımda Avis'in
iki yüklemesi ardışıktır. Ayrı [net-double](../tests/progs/net-double.c)
deneyinde iki konuk soketi aynı anda açıktır. Yerel sunucu iki farklı
GET isteğini de okumadan yanıt vermez. Önce ikinci, sonra ilk bağlantıyı
yanıtlar. İstemci her iki yanıtın başlığını ve gövdesini ayrı karşılaştırır.
Üçüncü bağlantı EBUSY almalıdır. `peer-queue` testinde on çerçeve
sırayla saklanır ve on birinci düşürülür.
Kapalı portta iki kez stderr `hata=111` ve LF ile çıkış 1 aranır.
UDP için tek sayıda bayt gönderilir. Çıkışta DMA bölgesi de okunur.

[Yalnız deneme kopyası](../tests/frames.goose) QEMU içinde ilk bağlantı
öncesi gerçek ARP, IP, taşıma ve sıra denetimlerini çağırır. Sabit tohum
0x41564953'tür. Üç ARP, 110 kırpma, 128 içerik, 12 başlık veya port ve
iki sıra denetimi ile aynı açılışta başarılı GET aranır. Bu sınama PCI
alma halkasına yapay veri yazmaz. Denetimi eksiltilmiş her kopyada
EBADMSG 74, geri alındığında kapalı port için ECONNREFUSED 111 beklenir.
Yük kaybı ve kötü niyetli DMA benzetilmez.

AD01 için sihir, sürüm, blok sayısı, kök, harita, boy, kip, blok kimliği,
bağlantı sayısı, döngü, tür, ad genişliği, ebeveyn ve eğik çizgi hataları
EIO verir. İzin örneği EACCES verir. Testler imajın değişmediğini doğrular.
Ek `disk-hata.py` ölçümünde QEMU'nun blkdebug katmanı geçici
`build/` imajında yalnız okuma veya yalnız yazma isteğine EIO döndürdü.
Her iki durumda ikişer kez stderr üzerinde `hata=5` ve LF, çıkış 1
görüldü. Başlangıçtaki imaj değişmedi. Aynı imaj hata kuralı olmadan
yeniden başlatıldığında ikişer kez `Merhaba` ve LF, çıkış 0 alındı.
Bu AD01 deneyinde aktarımın ortasında güç kesilmedi.

[AD02](../tests/wide.py) iki kopyayı bağımsız CRC-32 ile kontrol eder.
Konuğun 32. nesneye yazdığı örüntünün 4096 baytı da karşılaştırılır.
Sonraki bayt EFBIG, 33. nesne ENOSPC vermelidir. Diskteki `tiny` dosyası
execve ile çalışır ve Linux'taki aynı ikilinin çıktısı Merhaba aranır.
Aynı sürümde özdeş kopyalar açılır. İki geçerli kopya farklıysa
`openat` çağrısı `EIO` döndürür ve imaj değişmez.
Yarım yazma için sürüm 3'ün son 2048 baytı sürüm 2'den alınır.
Yeniden açılışta eski boş dosya okunur. Ayrıca bozuk ilk başlık ve
CRC'si doğru fakat blok adresi yanlış bir kopya sınanır. İki kopya da
sıfırlandığında ilk `openat` çağrısı (`f00`) başarısız olmalıdır.
Konuk bu çağrının `errno` değerini hemen kaydedip bildirir. Sınayıcı
`EIO=5`, program çıkışı 1 ve imajın değişmeden kalmasını birlikte arar.
`both-invalid` deneyi `ENOENT=2` döndüren kopyada sınayıcının 1,
değişiklik geri alındığında 0 döndüğünü denetler.
Ardından [kesinti deneyi](../tests/powercut.py) için boş bir test
dizininde yeni bir disk imajı oluşturulur. GDB son 128 sektörlük
aktarımın dört sektörü kaldığında durur. Yalnız bu deneye ait QEMU
sonlandırılır. İlk kopyada yeni dosyanın ilk 2048 baytı ve 2048 sıfır,
geçersiz CRC ve eski başlık aranır. Diğer kopya sürüm 2 olarak kalır.
Tekrar başlatılan konuk o sürümdeki boş dosyayı okuyup `old` yazar.
Test, kalıbın okuma sırasında değişmediğini de doğrular.

`make disk-test` ayrıca [AD03 üreticisi](../tests/ad03.py) ile geçici
imajlar kurar. `make` sonrasında `python3 -B tests/ad03.py` boş 8 MiB’lık
`build/ad03.img` oluşturur. Var olan dosyanın üstüne yazmaz. Gerçek disk
bağlanmaz. [Konuk programı](../tests/progs/disk-large.c) ve
[bağımsız okuma](../tests/large.py) şu sonuçları arar.

- 8 MiB imajda 32 nesne, 16, 64 ve 256 KiB dosyalar ile 1 MiB + 17
  baytlık dosya. `lseek` ardından 65.533 konumunda yedi bayt değişir.
  Yeniden açılışta tüm baytlar, dosya boyları ve sektör sayıları
  karşılaştırılır. Diskteki 856.664 baytlık `hello-libc`, `execve` ile
  çalışıp `Merhaba` yazar.
- 6.145 sektörlük imajda kip kaydından sonra kalan 1.555.456 bayt
  kullanılır. `O_APPEND`, `ENOSPC`, tekrar okuma, `O_TRUNC`, `ftruncate`,
  sıfırla genişletme, yerin yeniden kullanımı ve `unlink` sınanır.
- QEMU tek bir 1 MiB yazmanın 524.288. baytından sonra, sıradaki ATA
  çağrısında durdurulup sonlandırılır. Eski yarı değişmemeli, öteki
  yarıda yalnız ilk 512 KiB yazılmış olmalıdır. Yeniden açılış eski
  verinin tümünü, başarılı tekrar yeni verinin tümünü doğrular.
  Ayrıca başlık ve veri bozulması ayrı sınanır. İki geçersiz sürüm
  `EIO` verir.
- Sürümleri eşit iki geçerli kopyanın içerikleri farklıysa `EIO` beklenir.
  Yalnız boş alanda fark varsa disk açılır. 128 KiB + 1 baytlık verinin
  son sektöründe tek kopya bozulduğunda sağlam kopya kullanılmalıdır.
  Hem sağ hem sol kopya ayrı ayrı sınanır.
- 23 AD03 bozması geometri, sürüm seçimi ve taşması, iki CRC, çakışma, son
  sektör, bağlantı boyu, büyüme, kesme, bağlantı için kalan alan,
  konum taşması, dolgu, ELF boyu ve CRC’si ile ATA adres bitlerini ve
  kapasite uyumunu değiştirir. Son iki deney yalnız kullanılan bölümleri
  yer kaplayan 16 GiB + 1 KiB ve 128 GiB sanal imajlar kullanır.
  Donanım hedefindeki beş ek deney aktarım başlangıcını, sektör boyunu,
  alt ve üst sınırları ve LBA desteğini makine kodunda sınar.

AppImage kümesi ELF, tür, imza, kesik veri, metadata, sıkıştırma, üst
dizin, mutlak yol, bağlantı hedefi, sabit bağlantı, kotalar, derinlik,
eksik veya bozuk AppRun, izin ve codec durumlarını içerir. Bozuk girdide
çıkış 1 ve stderr karşılaştırılır. İyi paket yeniden çalıştırılır. Çıkış 132,
AppRun içindeki tanımsız komutun üst işte 128+4 olarak aktarımıdır.
Üç ve on dört ek argümanla karşılaştırma da yapılır. Açılış komut
satırında boşluk ayraçtır. Tek argüman içinde boşluk sınanmadı.
mksquashfs, unsquashfs ve appimagetool bulunmadığı için bağımsız
paket üretimi ve ikinci çıkarıcıyla kontrol atlandı.
APPDIR karşılaştırmasında yalnız Linux PID’si eşlenir.

[Üretici](../tests/appimage/large_fixture.py) zlib ile 1.063.543 bayt,
XZ ile 1.069.834 bayt boyutunda iki ayrı Type 2 örneği oluşturur.
31 kayıt, zincirlenmiş üstveri, 4 KiB veri blokları ve AppRun fragment'i
kullanılır. Üretilen her büyük örnekte düğüm tablosu 5, dizin tablosu
2 üstveri bloğuna yayılır. İki örnekte de 255 ham veri bloğu vardır.
zlib örneğinde 120 dinamik Huffman bloğu ve sabit Huffman ile sıkıştırılmış
bir fragment, XZ örneğinde fragment dahil 121 XZ akışı vardır.
Python standart kitaplığı fragment'i açar. Linux'ta içerideki
ELF'in doğrudan çalışması ve aynı paket başlatıcısının sonucu Avis ile
karşılaştırılır. Üçüncü taraf uygulama uyumluluğu ölçülmez.

[Modül ve RAM](../tests/tmp_limits.py) hem girişte hem tek dosyada
2 MiB sınırını ve bir bayt fazlasının reddini sınar. 4 MiB doluyken
yazma, büyütme ve bağlantı için ENOSPC ve eski verinin korunduğu aranır.
Ayrı paketler 32 kayıt, 2 MiB + 4096 bayt dosya ve 4 MiB
üzerinde toplam açılmış veriyle sınırları tek tek aşar. 32 kayıtlı örnek
toplam kota içinde kalır. Üstveri uzunluğu 8193, hatalı blok ve fragment
başvurusu, geçersiz DEFLATE türü, Adler-32 ve XZ CRC-32 bozmaları da
denenir. Çalıştırıcı ters sırada siler. Bilerek atlanan dizin silme
işleminde 125 beklenir. Son durumda QMP çerçeveleri, işlem deposunu ve
geçici sayfa tablolarını denetler.

[Bellekte içerik deneyi](../tests/extracted.py) her iki büyük paketi
ikişer kez izler. Çocuk execve çağrısında 30 dosyanın 1.536.376 baytını
özgün verilerle karşılaştırır. Dosya adları, izinler ve kullanılmayan
alanlar da sınanır. Ebeveyn exit_group çağrısında 4.214.784 baytlık
geçici birimin tamamı mkdirat öncesi ile aynı olmalıdır. Bu gözlem
çekirdeğin son silme adımından önce yapılır.

[Üçüncü geçerli büyük örnekte](../tests/test_package.py) 856.664 baytlık
statik libc AppRun, `42` argümanıyla iki defa `Merhaba` yazar ve 42 döner.

### Disk araçları ve süreç kotaları

[AD03 testi](../tests/large.py) gerçek 15 MiB salt okunur veriyi taşıyan
[programı](../tests/progs/large-elf.c) 16 MiB dosya boyutuna tamamlar.
Diskten yürütülürken her 4 KiB'da bir ve son baytta veri kontrol edilir.
Bir bayt fazlasında ENOEXEC beklenir. CRC ve önceki 1 MiB eşiği ayrıca
sınanır. [Disk aracı](DISK_TOOLS.md) için `make disk-tools-test`, AD01
ve AD02'den aktarılan içeriği QEMU'da açar. Geçici dosya oluşturulurken,
bağlantı kurulmadan önce ve kurulduktan sonra süreç öldürülür. Kaynak ve
önceden var olan hedef değişemez. Yeni ad altında yalnız tam imaj kabul edilir.

`make quota-test` [konuk programını](../tests/progs/quota.c) 600 özel
sayfa ve 80 kesmeyle başlatır. Başka bir açılışta `hello-static` için
23 sayfa reddedilir, 24 yeterlidir. Geçersiz üst sınır, sıfır, eksi ve
uzun sayı biçimleri reddedilir. Seyrek mmap, PROT_NONE ve MAP_FIXED,
heap büyütme ve küçültme, başarısız execve ve tavanı artırma sınanır.
Bir çocuk 8 kesmede dururken kardeşi 42 ile çıkar. Ebeveyn her ikisini
bekler ve boşalan PID ile başarılı execve yapar. Kök süreyi aşınca yetim
çocuk `peer` yazar. Bağımsız SPIN deneyi GDB'de tam 7 kesme sayar.
Her başarılı açılışta QMP üzerinden canlı çerçeve ve açık geçici eşleme
kalmadığı denetlenir. Ayrı bir süreç deneyi silinmeyen çalışma alanını
son toplu sıfırlama öncesinde `0xe609` ile yakalar.

Ek ölçümlerde tam 4096 yük sayfalı örnek için 4124 çerçeve kotası
reddedildi ve 4125 yeterli oldu. 32 MiB makinede fiziksel bellek azlığında
`ELF REJECT 35` gözlendi. Tümünde sonraki küçük program çalıştı.
1, 2, 9, 50, 99 ve 100 kesme sınırlarında ardışık iki SPIN programının
her biri tam kendi sınırında durdu. Bu ek ölçümler 499 deneye dahil değildir.

### Önceki sürümün ayrı gözlem deneyleri

Bu alt bölüm 16 Aralık 2026'daki ilk teslimi kaydeder. Aşağıdaki erken
aile kapanışı ve 4096 baytlık RAM imajı o sürüme aittir. Betikler o
teslimin arşivindeki `deneyler.md` içindedir. Güncel sayıya dahil değildir.

`aile.py` ile aynı rotation.S örneği önce çocuk başına 60 işaret
üretecek şekilde geçici bir kopyada derlendi. Linux'ta iki,
Avis'te shift 3 ve 2 ile ikişer kez 180 işaret + boşluk + done + LF
alındı. Her çocuk 60 işaret yazdı, ebeveyn 0 ile döndü. Okunan her
ön ekte çocukların işaret sayılarının en büyük farkı shift 3'te 3
ve 3, shift 2'de 8 ve 6 oldu. Bu deney sürekli adalet garantisi vermez.
İkinci örnekte ebeveyn üç çocuğu başlattıktan sonra beklemeden 27
ile çıktı. `avis_release` girişinde her iki yüklemede 2, 3 ve 4
numaralı kayıtlar RUN durumundaydı. Ardından her yüklemede REAP 25 OK,
son duruşta boş süreç alanı ve başlangıç çerçeve sayısı doğrulandı.
Bu aile kapanışı Avis'e özgüdür. İlk gözlem `avis_finish` içinde
temizlikten sonraya denk geldi ve canlı çocukları ölçemedi.

`yazma.py` ile AD01'de sahip, grup ve diğer izin sınıfları için
iki erişim türü ve iki sonuç denendi. Her birinde aynı açılışta iki
yükleme yapıldı. 12 örneğin altısı izin verdi, altısı 13 ile reddetti.
İzin verilen durumda sekiz bayt yerine 4f 6b yazıldı ve kalan altı bayt
sıfırlandı. Rette imaj değişmedi. Her seferinde 4096 bayt karşılaştırıldı.
Linux'ta yalnız 1000/1000 sahip profili karşılaştırıldı. Diğer kimlikler
yalnız sanal imajın kayıtlarında farklıdır. Bu betiğin dört ek GDB izi
`gunluk/yazma.log` içinde olup ana iz sayısına dahil değildir.

| Test | Linux x86-64 çağrısı ve argümanlar | Dönüş ve sonuç |
| --- | --- | --- |
| yazma, 0200 ve 0600 | 257 openat(-100, data, 513 veya 514, 0), 1 write(3, Ok, 2), 3 close(3), 60 exit(0) | 3, 2, 0, sonlanma. Avis iki kez aynı içerik ve kod |
| yazma, 0466 ve 0266 | 257 openat(-100, data, 513 veya 514, 0), 60 exit(13) | -13, sonlanma. Avis iki kez 13, iki akış da boş |

`seri-yok.py` için QEMU'da `-serial none -vga std` kullanıldı.
QMP aygıt ağacında isa-serial görülmedi. İki açılışın her birinde
iki hw-scroll yüklemesi sonrasında 0xb8000'den okunan 4000 baytın
SHA-256 özeti `531c20ef478f538f6239abf27e73be6555c931c457ed411c0757c58d3f3b81f8`
oldu. İlk 21 satırda rakamlar, sonra Merhaba ve bütün hücrelerde 07
renk değeri görüldü.

Arşivdeki `tekrar.py`, mmap-fault programını aynı açılışta iki defa
çalıştırdı. İki sayfa hatası da 14/4, iade 24 idi. İkinci açılışta
aynı hatanın ardından sağlam program çalıştı. Linux'ta iki kez SIGSEGV
görüldü. İki eksik kitaplık yüklemesinde 116 bayt stderr ve çıkış 127
gözlendi. Ardından 12 yapı reddi birer kez daha sınandı.

`temizlik.py` ile her çalıştırmada geçici AD01 birimi doğrudan okundu.
Çocuk execve girişinde altı kaydın içeriği, üst dizinleri, bağlantısı ve
izinleri karşılaştırıldı. Ebeveyn exit_group girişinde, çekirdeğin son
sıfırlamasından önce, 4096 baytın tümü başlangıç imajıyla eşleşti.
Bu gözlem 0/42/7/132, mutlak bağlantı reddi ve toplam kota reddi ile
ardından tekrar geçerli paket için ikişer kez yapıldı. Ek ölçümler
kalıcı bozma sayısına katılmaz.

## Ek Linux izleri · 17 Aralık 2026

[İzleme betiğini](../tests/linux.gdb) salt deney dosyalarının bulunduğu bir
dizinde çalıştırın. `dyn-fork` için aynı dizinde `hello-dyn` ve çalıştırma
izni bulunan, içeriği `invalid` olan bir `invalid` dosyası gerekir.
`tmp-limit` için boş bir `tmp` dizini gerekir. İzleyici ebeveyni takip eder.
PID değeri örnek çalıştırmaya aittir.

| İkili | Çağrı | Linux'ta ölçülen sonuç |
| --- | --- | --- |
| dyn-fork | 59 execve(invalid) | −8 ENOEXEC |
| dyn-fork | 56 clone(0x1200011) ve 61 wait4 | İkisi de 683730, çocuk durumu 42×256, ebeveyn dönüşü 0 |
| dyn-fork | 1 write | 7 bayt |
| tiny | 1 write ve 60 exit | 7 bayt ve çıkış 0 |
| tmp-limit | 77 ftruncate(fd=3,61440), ardından 61441 | Linux ikisini de kabul etti, Avis kotasını arayan program Linux'ta 1 döndü. Avis ikinci çağrıda EFBIG verir ve program 0 döner. |

## Önceki sürümün Linux x86-64 izlerinin birleşimi

[İzleme betiği](../tests/linux.gdb) ile `gdb -nx -q -batch -x tests/linux.gdb --args build/hello-read line`
komutu için çalışma dizininde line dosyası olmalıdır. GDB ilk komutta
durduktan sonra izlemeye başlar. İlk execve kapsam dışıdır. Sonraki execve
çağrıları tabloda kalır. İlk çocuklar ayrıca `set follow-fork-mode child` ve
`catch fork` ile izlenmiştir. Bu tablo 37 izdeki 4284 çağrıdan her numaraya
bir örnek verir. Yazmaçlar RDI, RSI, RDX, R10, R8, R9 sırasındadır.
Çağrının kullanmadığı son yazmaçların anlamı yoktur. Linux adres ve PID
değerleri tek koşuya özgüdür. Girişte görülen −38 sonuç sayılmaz. Her
dönüş bir önceki girişle eşlenir. İzlerin tamamı teslimdeki `iz.tsv` içindedir.

| No | Ad | Argüman yazmaçları (ilk örnek) | Dönüş | İz |
|---|---|---|---|---|
| 0 | read | `0x3 0x7fffb9d9d280 0x1000 0 0 0` | 8 | hello-read |
| 1 | write | `0x1 0x7fffb9d9d280 0x8 0 0 0` | 8 | hello-read |
| 3 | close | `0x3 0 0 0 0 0` | 0 | hello-read |
| 5 | fstat | `0x3 0x404000 0 0 0 0` | 0 | read-contract-16 |
| 8 | lseek | `0x3 0 0x1 0 0 0` | 3 | read-contract-16 |
| 9 | mmap | `0 0x100000 0x3 0x22 0xffffffff 0` | 139989214683136 | mmap-test |
| 10 | mprotect | `0x4b5000 0x4000 0x1 0x4 0x4b5000 0x5` | 0 | hello-read |
| 11 | munmap | `0x7f51c769e000 0x100000 0x100010 0x22 0xffffffff 0` | 0 | mmap-test |
| 12 | brk | `0 0xd80 0x1f 0 0xee0 0x7fffb9d9e31c` | 929501184 | hello-read |
| 14 | rt_sigprocmask | `0 0x489b60 0x7ffc2c8907f0 0x8 0x4bd1c0 0x110` | 0 | fork-tree |
| 20 | writev | `0x2 0x7ffd5bd07f20 0xa 0x7ffd5bd08cd0 0xffffffff 0x20` | 217 | dyn-missing |
| 21 | access | `0x7f21a6c45760 0x4 0 0x3d000 0xfffffffffffff000 0x1000` | -2 | hello-dyn |
| 39 | getpid | `0x1 0x7ffc2c890b08 0x7ffc2c890b18 0x100 0x4bd1c0 0x110` | 40741 | fork-tree |
| 41 | socket | `0x2 0x1 0 0x100 0x4be1c0 0x110` | 3 | net-echo |
| 42 | connect | `0x3 0x7ffe31eba7a0 0x10 0 0 0` | 0 | net-echo-follow |
| 43 | accept | `0x3 0 0 0 0 0` | 4 | net-echo |
| 44 | sendto | `0x4 0x7ffd41c81624 0x4 0 0 0` | 4 | net-echo |
| 45 | recvfrom | `0x4 0x7ffd41c81624 0x4 0x100 0 0` | 4 | net-echo |
| 49 | bind | `0x3 0x7ffd41c81610 0x10 0x100 0x4be1c0 0x110` | 0 | net-echo |
| 50 | listen | `0x3 0x2 0x7ffd41c81608 0x100 0x4be1c0 0x110` | 0 | net-echo |
| 51 | getsockname | `0x3 0x7ffd41c81610 0x7ffd41c81608 0x100 0x4be1c0 0x110` | 0 | net-echo |
| 56 | clone | `0x1200011 0 0 0x1ce396d0 0 0x110` | 40744 | fork-tree |
| 57 | fork | `0x402000 0x1 0 0 0 0` | 170006 | clone-contract |
| 59 | execve | `0x48301e 0x7ffc5ef39200 0x7ffc5ef391f8 0x100 0x4bd1c0 0x110` | -2 | exec-test-son |
| 60 | exit | `0 0x402000 0 0 0 0` | dönmez | read-contract-16 |
| 61 | wait4 | `0x9f28 0x7ffc2c890970 0 0 0 0` | 40744 | fork-tree |
| 74 | fsync | `0x4 0 0 0 0 0` | 0 | file-write-rw |
| 77 | ftruncate | `0x4 0x1 0x3 0 0 0` | 0 | file-write-rw |
| 95 | umask | `0x3f 0x7fffe861cee1 0 0 0 0` | 18 | disk-expanded |
| 102 | getuid | `0x4 0x7fffe861c4d0 0 0x1b6 0 0` | 1000 | disk-expanded |
| 104 | getgid | `0x4 0x7fffe861c4d0 0 0x1b6 0 0` | 1000 | disk-expanded |
| 107 | geteuid | `0x4 0x7fffe861c4d0 0 0x1b6 0 0` | 1000 | disk-expanded |
| 108 | getegid | `0x4 0x7fffe861c4d0 0 0x1b6 0 0` | 1000 | disk-expanded |
| 110 | getppid | `0 0 0 0x8 0x4c44a0 0` | 153015 | fork-tree-follow |
| 158 | arch_prctl | `0x1002 0x37671400 0x37671d00 0 0x37671000 0x7fffb9d9e31c` | 0 | hello-read |
| 218 | set_tid_address | `0x37671a28 0x4bf980 0x37671400 0 0x37671000 0x7fffb9d9e31c` | 312562 | hello-read |
| 231 | exit_group | `0 0xfffffffffffffff0 0x37671708 0x110 0 0x37672420` | dönmez | hello-read |
| 257 | openat | `0xffffffffffffff9c 0x7fffb9d9eeee 0 0 0 0` | 3 | hello-read |
| 258 | mkdirat | `0x3 0x48001e 0x1ed 0 0 0` | 0 | file-write-rw |
| 262 | newfstatat | `0xffffff9c 0x7f21a6c4447e 0x7ffd55f4c500 0 0x55e1cd331040 0x7ffd55f4ee89` | 0 | hello-dyn |
| 263 | unlinkat | `0x3 0x481392 0 0x20 0 0` | 0 | file-write-rw |
| 264 | renameat | `0x3 0x480022 0x3 0x480419 0 0` | 0 | file-write-rw |
| 266 | symlinkat | `0x480419 0x3 0x481392 0x480419 0 0` | 0 | file-write-rw |
| 267 | readlinkat | `0xffffff9c 0x480651 0x7fffb9d9d2c0 0x1000 0x908 0x7fffb9d9e330` | 107 | hello-read |
| 273 | set_robust_list | `0x376716e0 0x18 0x37671400 0 0x37671000 0x7fffb9d9e31c` | 0 | hello-read |
| 302 | prlimit64 | `0 0x3 0 0x7fffb9d9e330 0x5d8 0x7fffb9d9e38c` | 0 | hello-read |
| 318 | getrandom | `0x7fffb9d9e7a9 0x10 0x1 0x53053053 0 0x1` | 16 | hello-read |
| 334 | rseq | `0x37671340 0x21 0 0x53053053 0xffffffffffffff40 0x7fffb9d9e33c` | 0 | hello-read |
