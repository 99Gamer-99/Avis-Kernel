# Avis metin konsolu

Proje dizininde `make console` çalıştırın. QEMU aynı terminalde `avis>`
yazınca `help` ile 21 komutu bir ekranda görebilirsiniz. Tek bir komutu
öğrenmek için örneğin `help chmod` yazın. **Bu oturum geçicidir.**
Bellekteki dosyalar oturum kapanınca silinir.

## İlk program

Yalnızca `avis>` işaretinin sağındaki komutları yazın. Her satırın sonunda
Enter'a basın. `demo`, [örnek programı](../tests/progs/hello-static.S)
yeni bir dosyaya yazar. `run` programı çalıştırır.

```text
avis> demo /tmp/selam
avis> run /tmp/selam 42
Merhaba
Cikis 42
```

Program `Merhaba` yazar ve verdiğiniz 42 sayısını döndürür. Kabuk,
`Cikis` veya `Sinyal` bilgisinden önce bir satır sonu ekler. Program zaten
satırı bitirdiyse arada boş satır kalır.

İzinleri denemek için `chmod 600 /tmp/selam` yazıp programı yeniden
çalıştırın. Çalıştırma izni kaldırıldığı için `Hata 13` ve `Cikis 126`
görünür. `audit` ile reddi görebilirsiniz. `chmod 700 /tmp/selam`
ile izni geri verip `run /tmp/selam 42` komutunu yeniden deneyin.

## Dosyayı koruyarak satır ekleme

```text
avis> mkdir /tmp/deneme
avis> write /tmp/deneme/not ilk satir
avis> write /tmp/deneme/not ikinci satir
Hata 17 zaten var
Yeni bir ad secin veya eklemek icin append kullanin.
avis> append /tmp/deneme/not ikinci satir
avis> cat /tmp/deneme/not
ilk satir
ikinci satir
```

`write` aynı dosyayı ikinci kez oluşturmaz. Başarılı yazma işleminden
sonra kabuk doğrudan `avis>` satırına döner. `ls /tmp/deneme` çıktısında
`- not` bir dosyayı gösterir. Dizinler `d`, bağlantılar `l` ile başlar.

## Komut dizini

Köşeli parantez içindeki bölümler isteğe bağlıdır. Büyük harfli alanların
yerine kendi değerlerinizi yazın.

| Komut | Davranış |
| --- | --- |
| `help [KOMUT]`, `exit` | Komutları veya tek bir kullanım satırını gösterir. `exit` oturumu kapatır. |
| `id`, `uname`, `uptime`, `mem` | Kimlik, sistem adı, açılıştan beri geçen saniye, sürecin özel sayfa kullanımı ve sınırı |
| `pwd`, `ls [YOL]`, `cat YOL` | Kök dizin, dizin kayıtları ve dosya önizlemesi. Önizleme en çok 16 KiB gösterir. |
| `echo [METIN]`, `write YOL METIN`, `append YOL METIN` | Ekrana metin yazar, yeni dosya oluşturur veya var olan dosyaya satır ekler. |
| `mkdir YOL`, `rm YOL`, `rmdir YOL` | Dizin oluşturur, dosyayı siler veya boş dizini kaldırır. |
| `mv ESKI YENI` | Taşır veya yeniden adlandırır. Var olan hedef dosyanın üzerine yazabilir. Dizin kendi içine taşınamaz. |
| `chmod MOD YOL`, `demo YOL` | İzin kodu 0–7 arasında üç rakamdan oluşur. `demo` dosyayı 600 ile oluşturur, yazma ve kapatma başarılıysa 700 yapar. |
| `run YOL [ARG...]`, `win YOL` | `run` ELF programını yol dahil en çok 16 sözcükle başlatır. `win` yalnızca desteklenen PE32+ örneğinin yolunu alır. |
| `curl URL`, `net /program [ARG...]` | [Giriş diskindeki curl](LOGIN.md#internet-ve-curl) ile HTTP veya HTTPS isteği yapar. `net` belirtilen programa ağ izni verir. |
| `audit` | Oturumdaki ret sayısını ve en yeni kayıttan başlayarak son 16 reddi gösterir. |

## Bir komut çalışmadığında

| Ekranda | Ne yapılabilir? |
| --- | --- |
| `Hata 2` | `ls` ile üst dizindeki adları kontrol edin. |
| `Hata 7` | `run` için programın yolundan sonra en çok 15 sözcük kullanın. |
| `Hata 22` | Komutun altındaki kullanım satırını okuyun. `mv` için taşınan dizinin dışında bir hedef seçin. |
| `Hata 30` | Bu ortam salt okunur. Yazmak için geçici oturumu veya deneme diskini açın. |
| `Hata 36` | RAM ve AD03'te yeni dosya veya dizin adını en çok 48 ASCII karakterle sınırlayın. |
| `Hata 39` | Dizinin içeriğini `ls` ile inceleyin. `rmdir` yalnızca boş dizinleri kaldırır. |
| `Hata 84`, `Hata 90` | Satır iptal edildi. Desteklenmeyen karakterleri kaldırın veya satırı kısaltın. |

## Giriş ve çıkış

Giriş yazılabilir ASCII kullanır. Komutları boşlukla ayırın. Tırnak,
boru, joker, arka plan işi veya dizin değiştirme yoktur. Bir satırda en çok
255 karakter kabul edilir. Uzun satırın tamamı atılır. Seri hatta `Ctrl+C`
satırı iptal eder, boş satırdaki `Ctrl+D` çıkış yapar. Geri silme hem seri
hatta hem PS/2 klavyede desteklenir. PS/2 dizilimi ABD İngilizcesidir.

Seri girişte yazdırılabilir ASCII dışındaki metin, sekme veya Escape
komutun tamamını iptal eder. Dolu satırda `Ctrl+D` de aynı sonucu verir.
`Hata 84` görürseniz komut çalışmamıştır. Örneğin `/tmp/adı` yerine
kısalmış `/tmp/ad` yoluna yazılmaz. Dosya adında yalnızca desteklenen
karakterleri kullanın.

Etkileşimli oturum, program çıktısında yazdırılabilir ASCII ile satır
sonunu gösterir. Diğer baytların her biri `?` olarak görünür. Dosyanın
içeriği değişmez. Olağan `avis-run` çıktısı bu filtreden geçmez.

`exit` ile konuk programı kapatın. Seri uçbirimden çalışan QEMU'yu
kapatmak için `Ctrl+A` tuşlarını bırakıp `X` tuşuna basın.

## Hangi oturum?

```mermaid
flowchart TD
    A{Dosya yazacak mısınız?} -->|Evet| B{Yeniden açınca kalsın mı?}
    B -->|Hayır| C["make console · geçici bellek"]
    B -->|Evet| D["make console-disk · AD03"]
    A -->|Hayır| E{PE örneği de gerekiyor mu?}
    E -->|Hayır| F["make console-linux · Linux araçları"]
    E -->|Evet| G["make console-mixed · Linux araçları ve PE örneği"]
```

`make console-iso` yalnızca `build/avis-console.iso` kalıbını üretir.
`make iso` tek programlı tanı kalıbını üretir.

- `make console-disk` ayrı bir 8 MiB AD03 imajı kullanır. `write /not avis`
  ve `demo /selam` ardından çıkıp aynı komutla yeniden açın. `cat /not`
  ve `run /selam 42` önceki veriyi kullanır. `build/console-disk/build/ad03.img`
  yalnız deneme verisi içindir. `make clean` bu dosyayı da kaldırır.
  Gerçek disk bağlamayın. Aynı imajı iki QEMU sürecinde açmayın.
- `make console-system` BIOS ile açılır. Kalıbı korumak için QEMU değişiklikleri
  geçici bir katmana yazar. `cat /oku` ile örnekleri görebilirsiniz.
- `make console-tools` salt okunur AVFS üzerinde [18 GNU aracı](../tests/progs/tools-volume.S)
  sunar. `run /whoami`, `run /wc -c /etc/passwd`, `run /du /etc`,
  `run /cut -d: -f1 /etc/passwd` ve `run /sleep 0.01` komutlarını deneyin.
  Hesap ve grup kayıtları deneme verisidir. Konak sistemin kullanıcı
  bilgileri kopyalanmaz. Bu araçlar yalnız yerel derlemede kullanılır.
- `make console-linux` salt okunur AVFS kullanır. Örnekler
  `run /echo Merhaba`, `run /uname -a`, `run /pwd`, `run /printf 82`,
  `run /basename /root/avis`, `run /dirname /ornek/kar`, `run /id`,
  `run /true`, `run /false` ve `run /cat /ornek.txt`. `false` 1 döndürür.
  Linux programları, dinamik yükleyici ve libc yalnız yerel denemede
  [imaja alınır](../tests/progs/console-volume.S). Canlı CD bunları içermez.
  Ana sistem dizinleri konuğa bağlanmaz.
- `make console-mixed` aynı salt okunur imaja iki yerel PE örneği ekler.
  Önce `run /echo ilk`, sonra `win /merhaba.exe`, ardından `run /echo son`
  komutlarını deneyin. PE örneği `Merhaba PE32+` yazıp 42 döndürür.
  `win /unknown.exe` desteklenmeyen kütüphane nedeniyle reddedilir.
  `win` tek yol alır. `run` yalnız ELF yükler. Bu örnekler CD'de yoktur.
- `make win-test` [Assembly örneğini](../tests/progs/console-win.S)
  llvm-mc, llvm-dlltool ve lld-link ile PE32+ olarak derleyip ayrı açılışta
  çalıştırır. `make duo-test` ikinci işlemciyi
  ayrı bir çekirdek imajında dener.

## Kalıcı oturum

`make system-image` BIOS açılış kodunu, çekirdeği, kabuğu ve iki örnek
programı tek dosyada toplar. QEMU'yu kapattıktan sonra da kullanmak için
kalıbı bir kez proje kökünde yeni bir dosyaya kopyalayın.

```sh
make system-image &&
test ! -e avis-calisma.img && test ! -L avis-calisma.img &&
cp -n build/avis-system.img avis-calisma.img
```

Aşağıdaki komutu her açılışta aynı dizinde çalıştırın. Bağımsız bir QEMU
kurulumunda `QEMU` değişkenini çalıştırılabilir dosyanın yoluna ayarlayın.

```sh
"${QEMU:-../avis-tools/qemu-system-x86_64}" \
  -machine pc-i440fx-11.1,accel=tcg -cpu qemu64,+rdrand,+smep,+smap \
  -m 128M -smp 2 -nodefaults -display none -no-reboot -nic none \
  -vga std -serial mon:stdio -boot c \
  -drive if=ide,index=0,format=raw,file=avis-calisma.img
```

1. `cat /oku` yazın. `run /selam 42` ve `win /merhaba.exe` programları
   örnek olarak 42 döndürür.
2. `write /not ilk`, sonra `append /not son` yazın. `exit` ile bitirin.
   `APP EXIT` ve `OK` satırını bekleyin. `Ctrl+A` ardından `X` ile kapatın.
3. Aynı komutla tekrar açıp `cat /not` yazın. İki satırı da görmelisiniz.

Yalnız QEMU ve bu biçimdeki bir imaj dosyası için tasarlandı. Gerçek disk
bağlamayın. İmajı eşzamanlı iki kez açmayın. Kalıbın ilk 1 MiB'ı açılışa
ayrılmıştır. Kalan alan aynı dosya sisteminin iki kopyasıdır. En çok 32
dosya veya dizin kaydı vardır. [Kurtarma](DISK_TOOLS.md#sistem-imajını-kurtarma)
için açık oturumu kapatın.
[Dosya aktarımı](DISK_TOOLS.md#dosya-aktarımı) ile imaja kendi programınızı
ekleyebilir ve oturum sonrasında oluşturduğunuz dosyaları geri alabilirsiniz.

## Yetkiler ve zaman hesabı

Kabuk [Goose](../user/shell.goose) ve [Assembly](../user/start.S) ile
kullanıcı kipinde çalışır. `avis-run console` yalnız giriş ve dosya işlemlerini
açar. `console live` geçici alan ve ELF çalıştırma ekler.
`console disk` ve `console fs .` sırasıyla disk ve AVFS seçer.
Bu seçimler açılış yükleyicisine aittir.

`0x4158` ile bir süreç giriş (1), yazma (2), çocuk oluşturma (4), program
değiştirme (8) ve ağ (16) izinlerini sorgular veya azaltır. Tanıtıcı hakları
ayrıca uygulanır. Normal `run` çocuğuna 8, `tty` ile 9, `net` veya `/curl` için 24 bırakılır.
Ağ izni taşıyan komutları yalnızca güvendiğiniz programlarla kullanın. Çocuğun
dosya okuma ve ekrana yazma imkânı vardır. `0x415a` yalnız giriş izni olan
ilk konsol sürecine son retleri verir. Kayıtlar PID, çağrı numarası ve
hatadan oluşur. Günlük kalıcı değildir. [Hesapla giriş](LOGIN.md) ayrı bir profildir.

`0x415b` ile PE yüklemek için çağıran süreç bir konsol çocuğu olmalı,
izin maskesi yalnız 8 olmalı ve yoldan sonraki üç parametre sıfır
olmalıdır. Aynı dosya yürütme izni ve sayfa sınırları korunur. PE
çalışırken yalnız çıkış ve standart çıktı ya da hata kanalına yazma
açıktır. Süreç değişiminde ve yükleme hatasında önceki çağrı kuralları
geri gelir.

Olağan program ailesi için toplam 100 zamanlayıcı kesmesi sınırı geçerlidir.
Kalıcı diskle ilk açılışta ve parola işleminde bu sınır 400 kesmedir.
Bir komutun fiziksel disk aktarımları için ayrıca en çok 400 kesme ayrılır.
Her yeni disk çağrısı aynı payı tüketir. Bu süre diğer programların kotasını artırmaz.
Konsolun varsayılan bütçesi her yeni komutta başlar. Giriş beklerken işlemcinin
uyuduğu süre sayılmaz. Yeni süre için ilk süreç tek başına olmalı ve boş olmayan
bir satırı başarıyla okumalıdır. Düşürülmüş süre kotaları yenilenmez.
`run` çocuğu en çok 75 kesme alır. İki `run /spin` komutunun her biri
`Sinyal 24` ile biter, ardından `run /echo devam` çalışır.

[Sistem çağrıları](../src/syscall.goose) ve [giriş](../src/terminal.goose)
standart tanıtıcıların kapanışını, `uname`, kökle sınırlı `getcwd`,
`sched_yield`, 10 ms çözünürlüklü `CLOCK_MONOTONIC` ve
[getdents64 dizin kayıtlarını](https://man7.org/linux/man-pages/man2/getdents.2.html)
destekler. Dizin okuması tamamlanan kayıttan devam eder. `run /nproc` kullanılabilir işlemci
sayısını gösterir. Varsayılan iki işlemcidir. `AVIS_CPUS=1` ile sayı bire iner. Göreli bekleme istekleri
10 ms'ye yukarı yuvarlanır. İlk kısmi zaman dilimi için bir dilim daha
ayrılır. Bir konsol komutu ve çocukları toplam 6.001 dilim kullanabilir.
Olağan program ailesinde bu sınır 101 dilimdir. `clock_gettime(CLOCK_REALTIME)` UTC saniyelerini verir.

## İki sınırlı deney

[PE yükleyicisi](../src/windows.goose) tek modül, x86-64 konsol alt sistemi,
`0x400000` sabit taban, en çok 1 MiB imaj ve 1–16 bölüm kabul eder.
Başlık, bölüm, izin, giriş adresi ve içe aktarım tablosu denetlenir.
Yerel DLL açılmaz. Yalnız `KERNEL32.dll` içindeki `GetStdHandle`,
`WriteFile` ve `ExitProcess` için [kullanıcı kipi geçişleri](../arch/x86_64/application.S)
vardır. Yer değiştirme, başka DLL'ler ve genel Win32 desteği yoktur.
Biçim ve çağrı düzeni için [Microsoft PE](https://learn.microsoft.com/en-us/windows/win32/debug/pe-format)
ve [x64 çağrı kuralı](https://learn.microsoft.com/en-us/cpp/build/x64-calling-convention?view=msvc-170)
esas alındı.

[İkinci işlemci](../arch/x86_64/duo.S) normal çekirdeğe de bağlıdır.
QEMU PC üzerinde iki işlemci boş sayfaları birlikte sayar.
İlk işlemci sonucu kendi sayımıyla karşılaştırır. Ardından ikinci işlemci
hazır kullanıcı iş parçacıklarını alır. Sistem çağrıları ve sayfa ayırma
ilk işlemciye aittir. [Intel sistem programlama kılavuzu](https://www.intel.com/content/www/us/en/developer/articles/technical/intel-sdm.html)
başlatma ve kesme denetleyicisi için başvuru kaynağıdır.

Testler [tests/console.mk](../tests/console.mk) içindedir. Doğrulama yalnız
QEMU içindir. Fiziksel makinede kurulum ve aygıt desteği kanıtlanmadı.
