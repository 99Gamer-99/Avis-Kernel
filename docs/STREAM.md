# Büyük AppImage ve komut satırı programları

Bu deneysel açılış seçeneği bir x86-64 programını veya Type 2 AppImage paketini Avis metin konsoluna bağlar. Tek girdi salt okunur görünür. Linux'ta kurulu araçlar ve kütüphaneler geçici imaja kopyalanır. Program Avis içinde çalışır. Kalıcı AD03 imajına ve fiziksel diske yazılmaz.

## Kullanım

Mevcut Goose ve QEMU ayarlarıyla proje kökünde çalıştırın.

```sh
make console-stream INPUT=/usr/bin/seq
```

Avis içinde aşağıdaki örnek `1,2,3` yazar.

```text
run /paket -s , 3
exit
```

Otomatik deneme için aşağıdaki komutlardan birini kullanın.

```sh
make stream-probe INPUT=/usr/bin/bash ARGS='-c pwd'
make stream-probe INPUT=/dosyalar/ornek.AppImage ARGS=--version
make stream-test
make stream-mutations
```

`stream-probe` konuk günlüğünü `build/stream-probe.log` dosyasına yazar. Programın sonucu `run /paket` satırından sonraki `Cikis` değeridir. `APP EXIT 0` yalnızca kabuğun temiz kapandığını gösterir. `ARGS` alanı Avis kabuğunun boşlukla ayırdığı sözcüklerden oluşur. Parola girmeyin.

## Kapsam

- Ana makinede normal dosyadan geçici bir kopya üretilir. Kopyalama için yeterli disk alanı gerekir. Konuk dosyanın tam uzunluğunu görür ve ihtiyaç duyduğu sektörleri en çok 64 KiB'lık okumalarla alır. Son sektördeki dolgu görünmez. 28 bit ATA sürücüsünün kabul ettiği en yüksek değer 268.435.455 sektördür. Bu sınır 128 GiB'ın bir sektör altındadır.
- Gelen dosyanın bütünü için eski 2 MiB paket ve 16 MiB program kontrolleri bu modda uygulanmaz. Yüklenmesi gereken ELF başlangıç bölümü ve ayrı çalışma ortamı imajı hâlâ en fazla 16 MiB'tır. İşlem sayfaları, kütüphaneler, bellek eşlemeleri ve süre kotaları ayrıca geçerlidir. Büyük bir dosyanın sonuna erişebilmek büyük bir programın tümünü çalıştırmayı garanti etmez.
- AppImage içindeki SquashFS 4 arşivinden `AppRun` okunur. zstd, zlib, XZ, 4 KiB ile 1 MiB arasındaki bloklar, parçalı son bloklar ve paket içinde kalan tek bir göreli başlangıç bağlantısı desteklenir. Başlangıç programı ELF olabilir. Tanınan kısa Bash ve sh betikleri için konuk Bash çağrılır. Betik ile argümanlar ve ortam değişkenleri birlikte en çok 6 KiB yer kaplayabilir. Bu mod tam paket dosya sistemini bağlamaz. Ek dosyalar, FUSE, grafik servisleri ve tüm Linux sistem çağrıları sağlanmaz.
- Yeni açılışta kabuk ve kütüphaneler tek bir salt okunur modüldedir. `0x4170` yalnızca bu moddaki yetkili alt sürece ELF yükleme hakkı verir. Paket alt süreç başlatabilir. Terminalden giriş, disk yazma ve ağ erişimi verilmez. `stty` boyut ve seri hız bilgilerini okuyabilir. Tam ekran etkileşimli TUI desteği yoktur.
- Standart `make console-system`, eski `avis-appimage` ve AD03 aktarım sınırları aynı kalır. Bu denemede QEMU ağ bağdaştırıcısı kapalıdır.

## Gereksinimler ve doğrulama

Deneme Arch Linux x86-64 üzerinde sistemin GNU seq, Bash, stty, tail, wc, glibc, readline, ncursesw, zstd, zlib ve liblzma dosyalarını kullanır. Örnek paket üretimi Python 3.14 içindeki `compression.zstd` modülünü kullanır. Kütüphanelerin yolları `tests/stream.py` içinde listelenir.

`stream-test` 17 sanal açılış yapar. Seyrek pakette gerçek SquashFS verisi 4 GiB'ın ötesindedir. Ayrı bir pakette başlangıç programının önünde 20 MiB dolu veri vardır. Bu yapay örneklerin içindeki GNU seq değiştirilmemiştir. `stream-mutations` ayrı kopyada altı davranışı tek tek değiştirip her değişiklikten sonra özgün sonucu tekrar sınar.
